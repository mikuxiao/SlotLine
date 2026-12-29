import 'dart:async';

import 'package:calendar_view/calendar_view.dart' as cv;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/fragment_utils.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/horizontal_slide_switcher.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/drag_provider.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/file_shelf_provider.dart';
import '../../../providers/inline_input_provider.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import '../../settings/pages/settings_page.dart';
import '../widgets/back_to_now.dart';
import '../widgets/batch_bottom_bar.dart';
import '../widgets/bottom_nav_bar.dart';
import '../widgets/calendar_body.dart';
import '../widgets/cross_day_zones.dart';
import '../widgets/drag_overlay.dart';
import '../widgets/event_action_bar.dart';
import '../widgets/event_edit_sheet.dart';
import '../widgets/file_shelf_view.dart';
import '../widgets/inline_input_bar.dart';
import '../widgets/more_menu_panel.dart';
import '../widgets/node_category_deck.dart';
import '../widgets/period_timeline_view.dart';
import '../widgets/progress_overview_card.dart';
import '../widgets/right_drawer.dart';
import '../widgets/side_drawer.dart';
import '../widgets/week_strip.dart';

/// 操作条占独立布局行，浮层坐标仍以 Scaffold body 为原点。
class DayViewPage extends ConsumerStatefulWidget {
  const DayViewPage({super.key});

  @override
  ConsumerState<DayViewPage> createState() => _DayViewPageState();
}

class _DayViewPageState extends ConsumerState<DayViewPage>
    with SingleTickerProviderStateMixin {
  final _controller = cv.EventController<Event>();
  final _bodyKey = GlobalKey<CalendarBodyState>();
  final _actionBarKey = GlobalKey();
  final _deckController = SwipeNodeDeckController();
  late final Ticker _autoScrollTicker = createTicker(_onAutoScrollTick);
  Duration _lastAutoScrollElapsed = Duration.zero;
  double _autoScrollVelocity = 0;
  EdgeScrollSide? _autoScrollSide;
  Event? _selectedEvent;
  final ValueNotifier<Event?> _selectedEventNotifier = ValueNotifier<Event?>(
    null,
  );
  String? _selectedTitleDraft;
  bool _editorOpen = false;
  final ValueNotifier<bool> _moreMenuOpenNotifier = ValueNotifier<bool>(false);
  int? _tabSlideDirection;
  int _tabSlideDirectionSerial = 0;

  void _setSelectedEvent(Event? event, {String? draft}) {
    _selectedEvent = event;
    _selectedTitleDraft = draft;
    _selectedEventNotifier.value = event;
  }

  Future<Event?> _commitSelectedTitle({bool clearSelection = false}) async {
    final current = _selectedEvent == null
        ? null
        : (ref
                  .read(eventsProvider(ref.read(currentDateProvider)))
                  .value
                  ?.where((e) => e.id == _selectedEvent!.id)
                  .firstOrNull ??
              _selectedEvent);
    final draft = _selectedTitleDraft;
    if (clearSelection && mounted) {
      _setSelectedEvent(null);
    }
    if (current == null || draft == null) return current;
    final nextTitle = draft.trim();
    if (nextTitle.isEmpty || nextTitle == current.title) {
      return current;
    }
    final repository = ref.read(eventRepositoryProvider);
    final undo = ref.read(undoStackProvider.notifier);
    final bus = ref.read(uiEventBusProvider);
    final updated = current.copyWith(
      title: nextTitle,
      updatedAt: DateTime.now(),
    );
    await repository.updateEvent(updated);
    undo.push(UndoAction(before: current, after: updated));
    bus.emit(const ShowSnackEvent(message: '已更新记录', canUndo: true));
    if (mounted && !clearSelection && _selectedEvent?.id == updated.id) {
      _setSelectedEvent(updated, draft: updated.title);
    }
    return updated;
  }

  Future<void> _editEvent(Event event) async {
    if (_editorOpen || ref.read(dragStateProvider).isActive) return;
    _editorOpen = true;
    await submitInlineInput(ref);
    final latest = (_selectedEvent?.id == event.id)
        ? (await _commitSelectedTitle() ?? event)
        : event;
    if (!mounted) return;
    await showEventEditSheet(context, latest);
    if (mounted) _editorOpen = false;
  }

  Future<void> _onTapEvent(Event event) async {
    await submitInlineInput(ref);
    if (!mounted) return;
    if (_selectedEvent != null) {
      await _commitSelectedTitle(clearSelection: true);
      if (!mounted) return;
    }
    await _editEvent(event);
  }

  Future<void> _deleteEvent(Event event) async {
    if (ref.read(dragStateProvider).isActive) return;
    _setSelectedEvent(null);
    final repository = ref.read(eventRepositoryProvider);
    final undo = ref.read(undoStackProvider.notifier);
    final bus = ref.read(uiEventBusProvider);
    await repository.deleteEvent(event.id);
    undo.push(UndoAction(before: event));
    bus.emit(ShowSnackEvent(message: '已删除「${event.title}」', canUndo: true));
  }

  Future<void> _selectEvent(Event event) async {
    await submitInlineInput(ref);
    if (!mounted) return;
    if (_selectedEvent != null && _selectedEvent!.id != event.id) {
      await _commitSelectedTitle();
      if (!mounted) return;
    }
    final day = ref.read(currentDateProvider);
    final events = ref.read(eventsProvider(day)).value ?? const <Event>[];
    for (final band in buildFragmentBands(events)) {
      if (band.events.any((member) => member.id == event.id)) {
        final provider = expandedBandsProvider(day);
        ref.read(provider.notifier).state = {...ref.read(provider), band.id};
      }
    }
    _setSelectedEvent(event, draft: event.title);
  }

  void _startAction(Event event, DragMode mode, Offset position) {
    var activeEvent = event;
    if (_selectedEvent?.id == event.id && _selectedTitleDraft != null) {
      final nextTitle = _selectedTitleDraft!.trim();
      if (nextTitle.isNotEmpty && nextTitle != event.title) {
        activeEvent = event.copyWith(title: nextTitle);
        _selectedTitleDraft = nextTitle;
      }
    }
    final rect = _bodyKey.currentState?.rectForEvent(event);
    if (rect == null || ref.read(dragStateProvider).isDragging) return;
    final notifier = ref.read(dragStateProvider.notifier);
    final pointer = UiScale.screenToLocal(context, position);
    if (mode == DragMode.moving) {
      notifier.start(
        event: activeEvent,
        blockRect: rect,
        pointerY: pointer.dy,
        hourHeight: ref.read(hourHeightProvider),
        snapMinutes: ref.read(snapMinutesProvider),
        day: ref.read(currentDateProvider),
        grip: true,
        disableAnimations: MediaQuery.disableAnimationsOf(context),
      );
    } else {
      notifier.startResize(
        event: activeEvent,
        blockRect: rect,
        pointerY: pointer.dy,
        hourHeight: ref.read(hourHeightProvider),
        snapMinutes: ref.read(snapMinutesProvider),
        day: ref.read(currentDateProvider),
        topEdge: mode == DragMode.resizingTop,
        disableAnimations: MediaQuery.disableAnimationsOf(context),
      );
    }
  }

  /// 滚动停下 150ms 的广播（D40 判定入口）
  final _scrollSettled = ValueNotifier<int>(0);

  @override
  void dispose() {
    _stopAutoScroll(clearState: false);
    _autoScrollTicker.dispose();
    _controller.dispose();
    _scrollSettled.dispose();
    _selectedEventNotifier.dispose();
    _moreMenuOpenNotifier.dispose();
    super.dispose();
  }

  /// 60dp 基准下，heightPerMinute 与 zoomLevel 数值相等。
  void _onZoomChanged(double heightPerMinute) {
    ref.read(zoomLevelProvider.notifier).state = heightPerMinute
        .clamp(AppConstants.minHeightPerMinute, AppConstants.maxZoom)
        .toDouble();
  }

  Future<void> _switchViewMode(TimelineViewMode mode) async {
    _deckController.close();
    await submitInlineInput(ref);
    await _commitSelectedTitle(clearSelection: true);
    if (!mounted) return;
    if (mode == TimelineViewMode.timeline &&
        ref.read(pendingTimelineJumpMinuteProvider) == null &&
        ref.read(timelineViewModeProvider).isChecklist) {
      final activeNodeKey = ref.read(activeUnifiedNodeKeyProvider);
      if (activeNodeKey != null && activeNodeKey.startsWith('p:')) {
        final activeSlotId = activeNodeKey.substring(2);
        final slot = ref
            .read(eventAxisProvider)
            .activePeriodSlots
            .where((s) => s.id == activeSlotId)
            .firstOrNull;
        if (slot != null) {
          ref.read(pendingTimelineJumpMinuteProvider.notifier).state =
              slot.startMinutes;
        }
      }
    }
    ref.read(activeBatchBarProvider.notifier).state = null;
    ref.read(axisInlineEditingProvider.notifier).state = false;
    ref.read(mainNavTabProvider.notifier).state = MainNavTab.timeline;
    await ref.read(timelineViewModeProvider.notifier).setMode(mode);
  }

  Future<void> _jumpToTimelineEvent(Event event) async {
    final minuteOfDay = event.startTime.hour * 60 + event.startTime.minute;
    ref.read(pendingTimelineJumpMinuteProvider.notifier).state = minuteOfDay;
    await _switchViewMode(TimelineViewMode.timeline);
  }

  void _swipeMainNavTab({required bool swipeLeft}) {
    if (_moreMenuOpenNotifier.value) return;
    final tabs = MainNavTab.values;
    if (tabs.length < 2) return;
    final currentIndex = ref.read(mainNavTabProvider).index;
    final nextIndex = swipeLeft
        ? (currentIndex + 1) % tabs.length
        : (currentIndex - 1 + tabs.length) % tabs.length;
    final targetTab = tabs[nextIndex];
    final slideDirection = swipeLeft ? 1 : -1;
    unawaited(HapticFeedback.selectionClick());
    unawaited(_switchMainTab(targetTab, slideDirection: slideDirection));
  }

  Future<void> _switchMainTab(MainNavTab target, {int? slideDirection}) async {
    if (ref.read(mainNavTabProvider) == target) return;
    if (target != MainNavTab.timeline) {
      _deckController.close();
    }
    if (ref.read(inlineInputProvider) != null) {
      await submitInlineInput(ref);
    }
    if (_selectedEvent != null) {
      await _commitSelectedTitle(clearSelection: true);
    }
    if (!mounted) return;
    if (slideDirection != null && slideDirection != 0) {
      _tabSlideDirection = slideDirection;
      _tabSlideDirectionSerial++;
    }
    if (ref.read(activeBatchBarProvider) != null) {
      ref.read(activeBatchBarProvider.notifier).state = null;
    }
    if (ref.read(axisInlineEditingProvider)) {
      ref.read(axisInlineEditingProvider.notifier).state = false;
    }
    ref.read(mainNavTabProvider.notifier).state = target;
  }

  Future<void> _onNavTap(int index, {int? slideDirection}) async {
    if (index == BottomNavBar.timelineIndex) {
      await _switchMainTab(
        MainNavTab.timeline,
        slideDirection: slideDirection,
      );
      return;
    }
    if (index == BottomNavBar.filesIndex) {
      await _switchMainTab(
        MainNavTab.files,
        slideDirection: slideDirection,
      );
      return;
    }
    if (index == BottomNavBar.moreIndex) {
      if (ref.read(inlineInputProvider) != null) {
        await submitInlineInput(ref);
      }
      if (_selectedEvent != null) {
        await _commitSelectedTitle();
      }
      if (!mounted) return;
      final isTimelineTab = ref.read(mainNavTabProvider) == MainNavTab.timeline;
      _moreMenuOpenNotifier.value = true;
      try {
        await showMoreMenuPanel(
          context,
          showTimelineControls: isTimelineTab,
          currentMode: ref.read(timelineViewModeProvider),
          onSelectMode: (mode) => unawaited(_switchViewMode(mode)),
          selectedDate: ref.read(currentDateProvider),
          onSelectDate: (picked) {
            if (!mounted) return;
            if (ref.read(inlineInputProvider) != null) {
              unawaited(submitInlineInput(ref));
            }
            if (_selectedEvent != null) {
              unawaited(_commitSelectedTitle(clearSelection: true));
            }
            ref.read(mainNavTabProvider.notifier).state = MainNavTab.timeline;
            ref.read(currentDateProvider.notifier).state = TimeUtils.dayStartOf(
              picked,
            );
          },
          onOpenSettings: () {
            if (!mounted) return;
            Navigator.of(context).pushNamed(SettingsPage.routeName);
          },
        );
      } finally {
        if (mounted) {
          _moreMenuOpenNotifier.value = false;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mainTab = ref.watch(mainNavTabProvider);
    final isFilesTab = mainTab == MainNavTab.files;
    final is24hMode = ref.watch(
      timelineViewModeProvider.select((m) => m == TimelineViewMode.timeline),
    );

    ref.listen(currentDateProvider, (_, next) {
      if (!ref.read(dragStateProvider).isActive && _selectedEvent != null) {
        unawaited(_commitSelectedTitle(clearSelection: true));
      }
    });

    ref.listen(dragStateProvider, (prev, next) {
      if ((prev?.isDragging ?? false) && !next.isDragging) {
        _stopAutoScroll(clearState: false);
      }
      if (next.finishSerial != (prev?.finishSerial ?? 0) &&
          next.lastFinishedEvent != null &&
          !_editorOpen) {
        final target = next.lastFinishedEvent!;
        _setSelectedEvent(target, draft: target.title);
      }
    });

    // §8.5 松手时序的第三步：Snackbar（带撤销）。事件总线是唯一入口。
    ref.listen(uiEventsProvider, (_, next) {
      final event = next.value;
      if (event is ShowSnackEvent) _showSnack(event);
    });

    final useLightCanvas = !context.isDark && (isFilesTab || !is24hMode);
    final topBarBg = useLightCanvas ? AppColors.listCanvas : null;

    return Scaffold(
      backgroundColor: topBarBg,
      drawer: isFilesTab
          ? null
          : SideDrawer(
              onSwitchMode: (mode) => unawaited(_switchViewMode(mode)),
              onSelectEvent: (event) {
                if (ref
                    .read(eventAxisProvider.notifier)
                    .hasExplicitTime(event.id)) {
                  unawaited(_jumpToTimelineEvent(event));
                  unawaited(_selectEvent(event));
                } else {
                  unawaited(_editEvent(event));
                }
              },
              onEditEvent: _editEvent,
            ),
      endDrawer: const RightDrawer(),
      // 独立底栏宿主：隔离多选勾选与更多菜单开关，彻底消除勾选触发根 DayViewPage 重建。
      bottomNavigationBar: _BottomBarHost(
        isFilesTab: isFilesTab,
        moreMenuOpenListenable: _moreMenuOpenNotifier,
        onTapItem: _onNavTap,
        onSwipeLeft: () => _swipeMainNavTab(swipeLeft: true),
        onSwipeRight: () => _swipeMainNavTab(swipeLeft: false),
      ),
      // 左边缘 52dp 是刻度列，横滑换日优先于拉抽屉；左右抽屉均只由按钮入口打开（D52）
      drawerEnableOpenDragGesture: false,
      endDrawerEnableOpenDragGesture: false,
      // 外层 Stack 的原点＝屏幕左上角（Scaffold body 不自动让状态栏），
      // DragOverlay 用全局坐标定位，必须挂在这一层。
      body: Listener(
        // 拖拽的跟手／松手／跨日判定续在页面这一层：跨日后源块被卸载，
        // 块上的识别器跟着失联，不会再回调（§8.4）。只观察不拦截。
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerMove: _onPointerMove,
        onPointerUp: _onPointerUp,
        onPointerCancel: _onPointerCancel,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // 顶层主工作区持久保活整页横向并排滑移（时间轴 ↔ 文件栏 ↔ 未来新增主页面）：
            // 懒挂载后双页各自独立订阅、永久保活，切页 0 次全树销毁/重建，仅由 GPU 合成层平滑滑移。
            KeepAliveSlideTabs<MainNavTab>(
              activeKey: mainTab,
              tabs: MainNavTab.values,
              explicitDirection: _tabSlideDirection,
              directionSerial: _tabSlideDirectionSerial,
              duration: AppMotion.pageSlide,
              tabBuilder: _buildMainTabPage,
            ),
            if (!isFilesTab && is24hMode)
              _TimelineDragOverlayHost(bodyKey: _bodyKey),
          ],
        ),
      ),
    );
  }

  /// 顶层主工作区页面注册表：未来新增任何主页面，只需在 [MainNavTab] 追加枚举并在
  /// 此处注册独立保活组件，即可自动获得零重建整页左右滑动动画与方向判定。
  Widget _buildMainTabPage(
    BuildContext context,
    MainNavTab tab,
    ValueListenable<bool> activeListenable,
  ) {
    return switch (tab) {
      MainNavTab.timeline => _TimelineTabHost(
        activeListenable: activeListenable,
        controller: _controller,
        bodyKey: _bodyKey,
        actionBarKey: _actionBarKey,
        deckController: _deckController,
        scrollSettled: _scrollSettled,
        selectedEventListenable: _selectedEventNotifier,
        onSwipeLeft: () => _swipeMainNavTab(swipeLeft: true),
        onSwipeRight: () => _swipeMainNavTab(swipeLeft: false),
        onTapEvent: _onTapEvent,
        onEditEvent: _editEvent,
        onDeleteEvent: _deleteEvent,
        onSelectedTitleChanged: (value) => _selectedTitleDraft = value,
        onCommitSelectedTitle: () =>
            unawaited(_commitSelectedTitle(clearSelection: true)),
        onResizeEventStart: _startAction,
        onZoomChanged: _onZoomChanged,
        onJumpToTimelineEvent: (ev) => unawaited(_jumpToTimelineEvent(ev)),
      ),
      MainNavTab.files => _FilesTabHost(
        activeListenable: activeListenable,
        selectedEventListenable: _selectedEventNotifier,
        onSwipeLeft: () => _swipeMainNavTab(swipeLeft: true),
        onSwipeRight: () => _swipeMainNavTab(swipeLeft: false),
      ),
    };
  }

  int? _trackedPointer;

  void _stopAutoScroll({bool clearState = true}) {
    if (_autoScrollTicker.isActive) {
      _autoScrollTicker.stop();
    }
    _lastAutoScrollElapsed = Duration.zero;
    _autoScrollVelocity = 0;
    final prevSide = _autoScrollSide;
    _autoScrollSide = null;
    if (clearState && prevSide != null) {
      ref.read(dragStateProvider.notifier).setEdgeScrollSide(null);
    }
  }

  void _updateAutoScroll(double pointerY) {
    final body = _bodyKey.currentState;
    final viewport = body?.viewportRect();
    if (body == null || viewport == null) {
      _stopAutoScroll();
      return;
    }
    final target = computeEdgeAutoScroll(
      pointerY: pointerY,
      viewport: viewport,
      canScrollUp: body.canScrollUp,
      canScrollDown: body.canScrollDown,
    );
    if (target == null) {
      _stopAutoScroll();
      return;
    }
    _autoScrollVelocity = target.velocity;
    _autoScrollSide = target.side;
    ref.read(dragStateProvider.notifier).setEdgeScrollSide(target.side);
    if (!_autoScrollTicker.isActive) {
      _lastAutoScrollElapsed = Duration.zero;
      _autoScrollTicker.start();
    }
  }

  void _onAutoScrollTick(Duration elapsed) {
    final dt = _lastAutoScrollElapsed == Duration.zero
        ? 1 / 60
        : ((elapsed - _lastAutoScrollElapsed).inMicroseconds / 1000000.0)
              .clamp(0.0, 0.05)
              .toDouble();
    _lastAutoScrollElapsed = elapsed;
    if (!ref.read(dragStateProvider).isDragging || _autoScrollVelocity == 0) {
      _stopAutoScroll(clearState: false);
      return;
    }
    final body = _bodyKey.currentState;
    if (body == null) {
      _stopAutoScroll();
      return;
    }
    final actualDelta = body.scrollBy(_autoScrollVelocity * dt);
    if (actualDelta.abs() < 0.001) {
      _stopAutoScroll();
      return;
    }
    ref
        .read(dragStateProvider.notifier)
        .applyScrollDelta(actualDelta, edgeSide: _autoScrollSide);
  }

  void _onPointerDown(PointerDownEvent event) {
    _trackedPointer ??= event.pointer;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _trackedPointer) return;
    if (!ref.read(dragStateProvider).isDragging) return;
    final pointer = UiScale.screenToLocal(context, event.position);
    ref
        .read(dragStateProvider.notifier)
        .trackPointer(
          pointer,
          MediaQuery.sizeOf(context).width,
          zoneWidth: UiScale.minTouchTargetOf(context),
        );
    _updateAutoScroll(pointer.dy);
  }

  // 块上的识别器若还在，会先一步 finish/cancel；notifier 两头都幂等
  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _trackedPointer) return;
    _trackedPointer = null;
    _stopAutoScroll(clearState: false);
    if (ref.read(dragStateProvider).isDragging) {
      unawaited(ref.read(dragStateProvider.notifier).finish());
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _trackedPointer) return;
    _trackedPointer = null;
    _stopAutoScroll(clearState: false);
    if (ref.read(dragStateProvider).isDragging) {
      ref.read(dragStateProvider.notifier).cancel();
    }
  }

  void _showSnack(ShowSnackEvent event) {
    final messenger = ScaffoldMessenger.of(context);
    final target = UiScale.minTouchTargetOf(context);
    final actionBar =
        _actionBarKey.currentContext?.findRenderObject() as RenderBox?;
    final actionHeight = actionBar?.size.height ?? 0;
    var undoRequested = false;
    messenger
      ..clearSnackBars()
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(event.message),
              if (event.canUndo)
                // SDK 的 action 局部主题会丢弃缩放补偿后的最小尺寸。
                TextButton(
                  key: const Key('snackUndo'),
                  style: TextButton.styleFrom(
                    minimumSize: Size(target, target),
                    foregroundColor: Theme.of(context)
                        .colorScheme
                        .inversePrimary,
                    visualDensity: VisualDensity.standard,
                  ),
                  onPressed: () {
                    if (undoRequested) return;
                    undoRequested = true;
                    messenger.removeCurrentSnackBar(
                      reason: SnackBarClosedReason.action,
                    );
                    unawaited(performUndo(ref));
                  },
                  child: const Text('撤销'),
                ),
            ],
          ),
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(15, 5, 15, 10 + actionHeight),
          duration: AppConstants.undoSnackbarDuration,
          persist: event.canUndo,
          showCloseIcon: true,
        ),
      );
  }
}

/// 独立底栏宿主：仅在本子树订阅 `activeBatchBarProvider` 与更多面板展开态，
/// 彻底隔绝多选勾选和点击更多对根 `DayViewPage` 整棵 `Scaffold` 的重建波及。
class _BottomBarHost extends ConsumerWidget {
  const _BottomBarHost({
    required this.isFilesTab,
    required this.moreMenuOpenListenable,
    required this.onTapItem,
    required this.onSwipeLeft,
    required this.onSwipeRight,
  });

  final bool isFilesTab;
  final ValueListenable<bool> moreMenuOpenListenable;
  final ValueChanged<int> onTapItem;
  final VoidCallback onSwipeLeft;
  final VoidCallback onSwipeRight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final batchBar = ref.watch(activeBatchBarProvider);
    return ValueListenableBuilder<bool>(
      valueListenable: moreMenuOpenListenable,
      builder: (context, moreOpen, _) {
        return RepaintBoundary(
          child: AnimatedSwitcher(
            duration: AppMotion.resolve(context, AppMotion.fast),
            switchInCurve: AppMotion.emphasized,
            switchOutCurve: AppMotion.exit,
            child: batchBar != null
                ? BatchBottomActionBar(
                    key: const ValueKey<String>('bottomBarBatch'),
                    payload: batchBar,
                  )
                : BottomNavBar(
                    key: const ValueKey<String>('bottomBarNav'),
                    currentIndex: isFilesTab
                        ? BottomNavBar.filesIndex
                        : BottomNavBar.timelineIndex,
                    moreActive: moreOpen,
                    onTapItem: onTapItem,
                    onSwipeLeft: moreOpen ? null : onSwipeLeft,
                    onSwipeRight: moreOpen ? null : onSwipeRight,
                  ),
          ),
        );
      },
    );
  }
}

/// 跨日热区与边缘自动滚动提示层独立宿主：仅在拖拽热区变化时局部刷新，
/// 与 `_TimelineTabHost` 与底层 `CalendarBody` 完全解耦。
class _TimelineDragZonesHost extends ConsumerWidget {
  const _TimelineDragZonesHost();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final drag = ref.watch(dragStateProvider);
    if (!drag.isDragging) return const SizedBox.shrink();
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        CrossDayZones(state: drag),
        EdgeScrollZones(state: drag),
      ],
    );
  }
}

/// 选中日程操作条独立宿主：精确订阅当前选中项的 `isDone`，避免勾选牵连整棵 24h 时间轴重建。
class _SelectedEventActionBarHost extends ConsumerWidget {
  const _SelectedEventActionBarHost({
    required this.actionBarKey,
    required this.event,
    required this.onEdit,
    required this.onDelete,
    required this.onClose,
  });

  final GlobalKey actionBarKey;
  final Event event;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDone = ref.watch(
      eventAxisProvider.select((s) => s.doneEventIds.contains(event.id)),
    );
    return EventActionBar(
      key: actionBarKey,
      event: event,
      isDone: isDone,
      onToggleDone: () =>
          ref.read(eventAxisProvider.notifier).toggleEventDone(event.id),
      onEdit: onEdit,
      onDelete: onDelete,
      onClose: onClose,
    );
  }
}

/// 24h 时间轴拖拽浮层隔离宿主：仅在 24h 刻度轴激活时独立监听 `dragStateProvider`，
/// 避免拖拽或常规切页波及顶层 `DayViewPage` 与保活标签页重建。
class _TimelineDragOverlayHost extends ConsumerWidget {
  const _TimelineDragOverlayHost({required this.bodyKey});

  final GlobalKey<CalendarBodyState> bodyKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final drag = ref.watch(dragStateProvider);
    return UiScale.timelineScope(
      context: context,
      child: DragOverlay(
        state: drag,
        viewportBounds: drag.isActive
            ? bodyKey.currentState?.viewportRect()
            : null,
      ),
    );
  }
}

/// 时间轴主标签页独立保活宿主：
/// 自持时间轴专属 Provider 订阅，在「时间轴 ↔ 文件栏」切换期间零重建、零销毁，
/// 且清单模式下不订阅日期/事件/分钟流，确保切天与分钟跳动同样零顶层重建。
class _TimelineTabHost extends ConsumerWidget {
  const _TimelineTabHost({
    required this.activeListenable,
    required this.controller,
    required this.bodyKey,
    required this.actionBarKey,
    required this.deckController,
    required this.scrollSettled,
    required this.selectedEventListenable,
    required this.onSwipeLeft,
    required this.onSwipeRight,
    required this.onTapEvent,
    required this.onEditEvent,
    required this.onDeleteEvent,
    required this.onSelectedTitleChanged,
    required this.onCommitSelectedTitle,
    required this.onResizeEventStart,
    required this.onZoomChanged,
    required this.onJumpToTimelineEvent,
  });

  final ValueListenable<bool> activeListenable;
  final cv.EventController<Event> controller;
  final GlobalKey<CalendarBodyState> bodyKey;
  final GlobalKey actionBarKey;
  final SwipeNodeDeckController deckController;
  final ValueNotifier<int> scrollSettled;
  final ValueListenable<Event?> selectedEventListenable;
  final VoidCallback onSwipeLeft;
  final VoidCallback onSwipeRight;
  final ValueChanged<Event> onTapEvent;
  final ValueChanged<Event> onEditEvent;
  final ValueChanged<Event> onDeleteEvent;
  final ValueChanged<String> onSelectedTitleChanged;
  final VoidCallback onCommitSelectedTitle;
  final void Function(Event event, DragMode mode, Offset position)
  onResizeEventStart;
  final ValueChanged<double> onZoomChanged;
  final ValueChanged<Event> onJumpToTimelineEvent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final viewMode = ref.watch(timelineViewModeProvider);
    final isTimelineAxis = viewMode == TimelineViewMode.timeline;
    final weekStripVisible = ref.watch(weekStripVisibleProvider);
    final axisEditing = ref.watch(axisInlineEditingProvider);
    // 精确订阅时间轴所需 5 个设置字段，改主题/打卡/吸附粒度等不再重建整个主舞台
    final (
      isFull24h,
      customStartHour,
      customEndHour,
      defaultDurationMinutes,
      inPageTimelineSwipeDay,
    ) = ref.watch(
      settingsProvider.select(
        (s) => (
          s.isFull24h,
          s.customStartHour,
          s.customEndHour,
          s.defaultDurationMinutes,
          s.timelineSwipeDayEnabled,
        ),
      ),
    );
    final startHour = isFull24h ? 0 : (customStartHour ?? 8);
    final endHour = isFull24h ? 24 : (customEndHour ?? 22);
    final inputOpen = ref.watch(inlineInputProvider.select((s) => s != null));
    // 拖拽移动期间仅订阅布尔状态，彻底消灭 120Hz 手指移动时底层 CalendarBody 与全部 EventBlock 重建
    final (dragIsActive, dragIsDragging) = isTimelineAxis
        ? ref.watch(
            dragStateProvider.select((d) => (d.isActive, d.isDragging)),
          )
        : (false, false);

    final DateTime? timelineDay = isTimelineAxis
        ? ref.watch(currentDateProvider)
        : null;
    final List<Event> timelineEvents = isTimelineAxis
        ? (ref.watch(eventsProvider(timelineDay!)).value ?? const <Event>[])
        : const <Event>[];
    final double heightPerMinute = isTimelineAxis
        ? ref.watch(heightPerMinuteProvider)
        : AppConstants.defaultZoom;
    final int snapMinutes = isTimelineAxis
        ? ref.watch(snapMinutesProvider)
        : AppConstants.fixedSnapMinutes;
    // 仅订阅显式时刻白名单，勾选完成/折叠/模板改动不再触发 24h 刻度轴重建
    final Set<String>? explicitTimedIds = isTimelineAxis
        ? ref.watch(eventAxisProvider.select((s) => s.explicitTimedEventIds))
        : null;
    final DateTime? timelineNow = isTimelineAxis
        ? ref.watch(currentTimeProvider)
        : null;
    final scheduledEvents = isTimelineAxis
        ? timelineEvents
              .where((e) => explicitTimedIds!.contains(e.id))
              .toList(growable: false)
        : const <Event>[];

    final theme = Theme.of(context);
    final useLightCanvas = !context.isDark && viewMode.isChecklist;
    final topBarBg = useLightCanvas ? AppColors.listCanvas : null;
    final pageCanvasBg = useLightCanvas
        ? AppColors.listCanvas
        : theme.scaffoldBackgroundColor;
    final normalizedMode = viewMode.isChecklist
        ? TimelineViewMode.period
        : TimelineViewMode.timeline;

    return ValueListenableBuilder<Event?>(
      valueListenable: selectedEventListenable,
      builder: (context, rawSelected, _) {
        final selected = isTimelineAxis
            ? (scheduledEvents
                      .where((event) => event.id == rawSelected?.id)
                      .firstOrNull ??
                  (dragIsActive ? rawSelected : null))
            : null;

        return ColoredBox(
          color: pageCanvasBg,
          child: SafeArea(
            bottom: false,
            child: InteractiveSwipeNodeDeck(
              controller: deckController,
              viewMode: viewMode,
              enabled:
                  !inputOpen && !axisEditing && !dragIsActive && selected == null,
              swipeDragEnabled: !inPageTimelineSwipeDay,
              onSwipeLeft: !inPageTimelineSwipeDay ? onSwipeLeft : null,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  Column(
                    children: <Widget>[
                      if (weekStripVisible)
                        WeekStrip(
                          backgroundColor: topBarBg,
                          onHeaderSwipeLeft: onSwipeLeft,
                          onHeaderSwipeRight: onSwipeRight,
                        )
                      else
                        _CompactDateBar(
                          backgroundColor: topBarBg,
                          onExpand: () => unawaited(
                            ref
                                .read(weekStripVisibleProvider.notifier)
                                .setVisible(true),
                          ),
                          onSwipeLeft: onSwipeLeft,
                          onSwipeRight: onSwipeRight,
                        ),
                      Expanded(
                        child: HorizontalSlideSwitcher(
                          pageKey: normalizedMode,
                          orderIndex: normalizedMode.index,
                          style: HorizontalSlideStyle.carousel,
                          duration: AppMotion.subPageSlide,
                          child: switch (normalizedMode) {
                            TimelineViewMode.timeline => ColoredBox(
                              color: theme.scaffoldBackgroundColor,
                              child: Column(
                                children: <Widget>[
                                  ProgressOverviewCard(day: timelineDay!),
                                  Expanded(
                                    child: UiScale.timelineScope(
                                      context: context,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: <Widget>[
                                          CalendarBody(
                                            key: bodyKey,
                                            controller: controller,
                                            day: timelineDay,
                                            events: scheduledEvents,
                                            heightPerMinute: heightPerMinute,
                                            snapMinutes: snapMinutes,
                                            defaultDurationMinutes:
                                                defaultDurationMinutes,
                                            startHour: startHour,
                                            endHour: endHour,
                                            now: timelineNow!,
                                            selectedEvent:
                                                (!dragIsActive && !inputOpen)
                                                ? selected
                                                : null,
                                            onTapEvent: onTapEvent,
                                            onSelectedTitleChanged:
                                                onSelectedTitleChanged,
                                            onCommitSelectedTitle:
                                                onCommitSelectedTitle,
                                            onResizeEventStart:
                                                onResizeEventStart,
                                            onClearSelection:
                                                onCommitSelectedTitle,
                                            onZoomChanged: onZoomChanged,
                                            onScrollIdle: () =>
                                                scrollSettled.value++,
                                            // 拖拽期间锁滚动（§十），松手恢复
                                            scrollEnabled: !dragIsDragging,
                                            swipeDayEnabled:
                                                inPageTimelineSwipeDay,
                                            // 拖拽跨日只翻横向，纵向不动，手指下的时刻不跳（§8.4）
                                            keepScrollOnDayChange:
                                                dragIsDragging,
                                            // 时间轴横滑换日（D51）：库吸附到整日，写回同一个 currentDateProvider，周条随之居中
                                            onDayChange: (day) =>
                                                ref
                                                        .read(
                                                          currentDateProvider
                                                              .notifier,
                                                        )
                                                        .state =
                                                    day,
                                            // T8 内联创建桥（§8.1）：开＝写入选区，被点掉＝提交或取消
                                            onSlotSelection: (selection) {
                                              if (selection == null) {
                                                submitInlineInput(ref);
                                              } else {
                                                ref
                                                    .read(
                                                      inlineInputProvider
                                                          .notifier,
                                                    )
                                                    .syncSelection(selection);
                                              }
                                            },
                                          ),
                                          const _TimelineDragZonesHost(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            TimelineViewMode.period ||
                            TimelineViewMode.chain => ColoredBox(
                              color: context.isDark
                                  ? theme.scaffoldBackgroundColor
                                  : AppColors.listCanvas,
                              child: PeriodTimelineView(
                                activeTabListenable: activeListenable,
                                onOpenDeck: deckController.open,
                                onDayChange: inPageTimelineSwipeDay
                                    ? (d) =>
                                          ref
                                                  .read(
                                                    currentDateProvider
                                                        .notifier,
                                                  )
                                                  .state =
                                              d
                                    : null,
                                onJumpToTimeline: onJumpToTimelineEvent,
                              ),
                            ),
                          },
                        ),
                      ),
                      if (viewMode == TimelineViewMode.timeline &&
                          selected != null &&
                          !inputOpen)
                        _SelectedEventActionBarHost(
                          actionBarKey: actionBarKey,
                          event: selected,
                          onEdit: () => onEditEvent(selected),
                          onDelete: () => onDeleteEvent(selected),
                          onClose: onCommitSelectedTitle,
                        ),
                    ],
                  ),
                  // 输入态与选中操作条态自动收起右下角入口，避免遮挡（§6.3 层级）。
                  if (!inputOpen && !axisEditing && selected == null)
                    BackToNow(
                      bodyKey: bodyKey,
                      scrollSettled: scrollSettled,
                      topAction: const RightDrawerButton(),
                    ),
                  if (viewMode == TimelineViewMode.timeline)
                    const InlineInputBar(),
                  // Builder 提供 Scaffold 之下的 context，菜单不占用日期格。
                  Positioned(
                    left: 0,
                    top: AppConstants.weekMonthTopPad,
                    child: Builder(
                      builder: (context) => IconButton(
                        key: const Key('drawerMenu'),
                        tooltip: '打开菜单',
                        icon: const Icon(Icons.menu),
                        iconSize: AppConstants.drawerMenuIconSize,
                        style: IconButton.styleFrom(
                          minimumSize: Size(
                            UiScale.minTouchTargetOf(context),
                            WeekStrip.monthRowHeightOf(context),
                          ),
                          padding: const EdgeInsets.all(AppConstants.sm),
                          visualDensity: VisualDensity.standard,
                          tapTargetSize: MaterialTapTargetSize.padded,
                        ),
                        onPressed: () => Scaffold.of(context).openDrawer(),
                      ),
                    ),
                  ),
                  if (weekStripVisible)
                    Positioned(
                      right: 0,
                      top: AppConstants.weekMonthTopPad,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          _TimelineBatchToggleButton(
                            rowHeight: WeekStrip.monthRowHeightOf(context),
                          ),
                          IconButton(
                            key: const Key('collapseWeekStripBtn'),
                            tooltip: '收起顶部日期栏',
                            icon: const Icon(Icons.keyboard_arrow_up_rounded),
                            iconSize: AppConstants.drawerMenuIconSize,
                            style: IconButton.styleFrom(
                              minimumSize: Size(
                                UiScale.minTouchTargetOf(context),
                                WeekStrip.monthRowHeightOf(context),
                              ),
                              padding: const EdgeInsets.all(AppConstants.sm),
                              visualDensity: VisualDensity.standard,
                              tapTargetSize: MaterialTapTargetSize.padded,
                            ),
                            onPressed: () => unawaited(
                              ref
                                  .read(weekStripVisibleProvider.notifier)
                                  .setVisible(false),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 文件栏主标签页独立保活宿主：切出到时间轴时保活并零重建，仅在自身编辑状态变化时局部切换悬浮按钮。
class _FilesTabHost extends ConsumerWidget {
  const _FilesTabHost({
    required this.activeListenable,
    required this.selectedEventListenable,
    required this.onSwipeLeft,
    required this.onSwipeRight,
  });

  final ValueListenable<bool> activeListenable;
  final ValueListenable<Event?> selectedEventListenable;
  final VoidCallback onSwipeLeft;
  final VoidCallback onSwipeRight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filesCanvasBg = context.isDark
        ? Theme.of(context).scaffoldBackgroundColor
        : AppColors.listCanvas;
    return ColoredBox(
      color: filesCanvasBg,
      child: SafeArea(
        bottom: false,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            FileShelfView(
              activeTabListenable: activeListenable,
              onSwipeRight: onSwipeRight,
              onHeaderSwipeLeft: onSwipeLeft,
              onHeaderSwipeRight: onSwipeRight,
            ),
            Positioned(
              right: AppConstants.backToNowRight,
              bottom: AppConstants.inlineBarGap,
              child: _FilesRightDrawerButtonOverlay(
                selectedEventListenable: selectedEventListenable,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 隔离文件栏右下角快捷按钮的编辑态监听，避免触发 `FileShelfView` 整页重建。
class _FilesRightDrawerButtonOverlay extends ConsumerWidget {
  const _FilesRightDrawerButtonOverlay({
    required this.selectedEventListenable,
  });

  final ValueListenable<Event?> selectedEventListenable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inputOpen = ref.watch(inlineInputProvider.select((s) => s != null));
    final axisEditing = ref.watch(axisInlineEditingProvider);
    if (inputOpen || axisEditing) return const SizedBox.shrink();
    return ValueListenableBuilder<Event?>(
      valueListenable: selectedEventListenable,
      builder: (context, selected, child) {
        if (selected != null) return const SizedBox.shrink();
        return child!;
      },
      child: const RightDrawerButton(),
    );
  }
}

/// 隐藏顶部周条时的精简日期栏，留出左侧抽屉入口并提供一键展开周条按钮。
class _CompactDateBar extends ConsumerStatefulWidget {
  const _CompactDateBar({
    required this.onExpand,
    this.backgroundColor,
    this.onSwipeLeft,
    this.onSwipeRight,
  });

  final VoidCallback onExpand;
  final Color? backgroundColor;
  final VoidCallback? onSwipeLeft;
  final VoidCallback? onSwipeRight;

  @override
  ConsumerState<_CompactDateBar> createState() => _CompactDateBarState();
}

class _CompactDateBarState extends ConsumerState<_CompactDateBar> {
  double? _swipeStartX;
  double _swipeDx = 0;
  int _daySlideDirection = 1;
  int? _lastDayOrd;

  static int _dayOrdinalOf(DateTime day) =>
      DateTime.utc(day.year, day.month, day.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;

  @override
  Widget build(BuildContext context) {
    final day = ref.watch(currentDateProvider);
    final dayOrd = _dayOrdinalOf(day);
    if (_lastDayOrd != null && _lastDayOrd != dayOrd) {
      _daySlideDirection = dayOrd > _lastDayOrd! ? 1 : -1;
    }
    _lastDayOrd = dayOrd;

    final target = UiScale.minTouchTargetOf(context);
    final rowHeight = WeekStrip.monthRowHeightOf(context);
    final theme = Theme.of(context);
    final tokens = context.timelineTokens;
    final dark = context.isDark;
    final swipeEnabled =
        widget.onSwipeLeft != null || widget.onSwipeRight != null;
    final titleDuration = AppMotion.resolve(context, AppMotion.subPageSlide);

    return ColoredBox(
      key: const Key('compactDateBar'),
      color:
          widget.backgroundColor ??
          (dark ? theme.scaffoldBackgroundColor : AppColors.cardSurface),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(height: AppConstants.weekMonthTopPad),
          SizedBox(
            height: rowHeight,
            child: Row(
              children: <Widget>[
                SizedBox(width: target),
                Expanded(
                  child: GestureDetector(
                    key: const Key('compactDateHeaderSwipeArea'),
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: DragStartBehavior.down,
                    onHorizontalDragDown: swipeEnabled
                        ? (d) {
                            _swipeStartX = d.localPosition.dx;
                            _swipeDx = 0;
                          }
                        : null,
                    onHorizontalDragUpdate: swipeEnabled
                        ? (d) {
                            _swipeDx = _swipeStartX != null
                                ? (d.localPosition.dx - _swipeStartX!)
                                : (_swipeDx + d.delta.dx);
                          }
                        : null,
                    onHorizontalDragEnd: swipeEnabled
                        ? (d) {
                            final vx = d.primaryVelocity ?? 0;
                            final dx = _swipeDx;
                            _swipeStartX = null;
                            _swipeDx = 0;
                            if (vx < -120 || dx <= -28) {
                              widget.onSwipeLeft?.call();
                            } else if (vx > 120 || dx >= 28) {
                              widget.onSwipeRight?.call();
                            }
                          }
                        : null,
                    onHorizontalDragCancel: swipeEnabled
                        ? () {
                            _swipeStartX = null;
                            _swipeDx = 0;
                          }
                        : null,
                    child: ClipRect(
                      child: Center(
                        child: AnimatedSwitcher(
                          duration: titleDuration,
                          switchInCurve: AppMotion.pageSlideCurve,
                          switchOutCurve: AppMotion.pageSlideCurve.flipped,
                          transitionBuilder: (child, animation) {
                            if (titleDuration == Duration.zero) return child;
                            final isIncoming =
                                child.key == ValueKey<int>(dayOrd);
                            final beginDx = isIncoming
                                ? _daySlideDirection * 0.28
                                : -_daySlideDirection * 0.28;
                            return FadeTransition(
                              opacity: animation,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: Offset(beginDx, 0),
                                  end: Offset.zero,
                                ).animate(animation),
                                child: child,
                              ),
                            );
                          },
                          child: FittedBox(
                            key: ValueKey<int>(dayOrd),
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${day.month}月${day.day}日 ${TimeUtils.weekdayFull(day)}',
                              maxLines: 1,
                              softWrap: false,
                              style: AppTextStyles.topBarTitle.copyWith(
                                fontSize: 18,
                                color: dark
                                    ? theme.colorScheme.onSurface
                                    : AppColors.titleDark,
                                fontFeatures: AppTextStyles.tabularFigures,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _TimelineBatchToggleButton(rowHeight: rowHeight),
                IconButton(
                  key: const Key('expandWeekStripBtn'),
                  tooltip: '显示顶部日期栏',
                  iconSize: AppConstants.drawerMenuIconSize,
                  style: IconButton.styleFrom(
                    minimumSize: Size(target, rowHeight),
                    padding: const EdgeInsets.all(AppConstants.sm),
                    visualDensity: VisualDensity.standard,
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  onPressed: widget.onExpand,
                ),
              ],
            ),
          ),
          SizedBox(
            height: dark ? 1 : AppConstants.hairlineDivider,
            child: ColoredBox(
              color: dark ? tokens.trackBorder : AppColors.divider,
            ),
          ),
        ],
      ),
    );
  }
}

/// 时间轴顶栏右上角多选切换按钮（视觉对标文件栏顶栏 `fileShelfBatchBtn`，仅局部订阅多选态）。
class _TimelineBatchToggleButton extends ConsumerWidget {
  const _TimelineBatchToggleButton({required this.rowHeight});

  final double rowHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isBatchActive = ref.watch(timelineBatchModeActiveProvider);
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;

    return IconButton(
      key: const Key('timelineBatchBtn'),
      tooltip: isBatchActive ? '退出批量选择' : '批量选择',
      style: IconButton.styleFrom(
        minimumSize: Size(40, rowHeight),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
      icon: Icon(
        Icons.checklist_rounded,
        size: AppConstants.drawerMenuIconSize,
        color: isBatchActive
            ? scheme.primary
            : (dark ? scheme.onSurfaceVariant : AppColors.textSecondary),
      ),
      onPressed: () {
        unawaited(HapticFeedback.selectionClick());
        final mode = ref.read(timelineViewModeProvider);
        if (!mode.isChecklist) {
          ref.read(pendingTimelineEnterBatchProvider.notifier).state = true;
          unawaited(
            ref
                .read(timelineViewModeProvider.notifier)
                .setMode(TimelineViewMode.period),
          );
          return;
        }
        ref.read(timelineBatchToggleSignalProvider.notifier).state++;
      },
    );
  }
}
