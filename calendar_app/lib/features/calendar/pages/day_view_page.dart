import 'dart:async';

import 'package:calendar_view/calendar_view.dart' as cv;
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
  String? _selectedTitleDraft;
  bool _editorOpen = false;
  bool _moreMenuOpen = false;
  int _tabSlideDirection = 0;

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
      setState(() {
        _selectedEvent = null;
        _selectedTitleDraft = null;
      });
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
      setState(() {
        _selectedEvent = updated;
        _selectedTitleDraft = updated.title;
      });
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
    setState(() {
      _selectedEvent = null;
      _selectedTitleDraft = null;
    });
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
    setState(() {
      _selectedEvent = event;
      _selectedTitleDraft = event.title;
    });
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

  Future<void> _unscheduleEvent(Event event) async {
    await _commitSelectedTitle(clearSelection: true);
    if (!mounted) return;
    ref.read(eventAxisProvider.notifier).setExplicitTime(event.id, false);
    ref.read(uiEventBusProvider).emit(
      ShowSnackEvent(message: '「${event.title}」已移回待排程清单'),
    );
  }

  void _swipeMainNavTab({required bool swipeLeft}) {
    if (_moreMenuOpen) return;
    final isFiles = ref.read(mainNavTabProvider) == MainNavTab.files;
    final slideDirection = swipeLeft ? 1 : -1;
    unawaited(HapticFeedback.selectionClick());
    unawaited(
      _onNavTap(
        isFiles ? BottomNavBar.timelineIndex : BottomNavBar.filesIndex,
        slideDirection: slideDirection,
      ),
    );
  }

  Future<void> _onNavTap(int index, {int? slideDirection}) async {
    if (index == BottomNavBar.timelineIndex) {
      if (ref.read(mainNavTabProvider) != MainNavTab.timeline) {
        await submitInlineInput(ref);
        await _commitSelectedTitle(clearSelection: true);
        if (!mounted) return;
        _tabSlideDirection = slideDirection ?? -1;
        ref.read(activeBatchBarProvider.notifier).state = null;
        ref.read(axisInlineEditingProvider.notifier).state = false;
        ref.read(mainNavTabProvider.notifier).state = MainNavTab.timeline;
      }
      return;
    }
    if (index == BottomNavBar.filesIndex) {
      if (ref.read(mainNavTabProvider) != MainNavTab.files) {
        _deckController.close();
        await submitInlineInput(ref);
        await _commitSelectedTitle(clearSelection: true);
        if (!mounted) return;
        _tabSlideDirection = slideDirection ?? 1;
        ref.read(activeBatchBarProvider.notifier).state = null;
        ref.read(axisInlineEditingProvider.notifier).state = false;
        ref.read(mainNavTabProvider.notifier).state = MainNavTab.files;
      }
      return;
    }
    if (index == BottomNavBar.moreIndex) {
      await submitInlineInput(ref);
      await _commitSelectedTitle();
      if (!mounted) return;
      final isTimelineTab = ref.read(mainNavTabProvider) == MainNavTab.timeline;
      setState(() => _moreMenuOpen = true);
      try {
        await showMoreMenuPanel(
          context,
          showTimelineControls: isTimelineTab,
          currentMode: ref.read(timelineViewModeProvider),
          onSelectMode: (mode) => unawaited(_switchViewMode(mode)),
          selectedDate: ref.read(currentDateProvider),
          onSelectDate: (picked) {
            if (!mounted) return;
            unawaited(submitInlineInput(ref));
            unawaited(_commitSelectedTitle(clearSelection: true));
            ref.read(mainNavTabProvider.notifier).state = MainNavTab.timeline;
            ref.read(currentDateProvider.notifier).state =
                TimeUtils.dayStartOf(picked);
          },
          onOpenSettings: () {
            if (!mounted) return;
            Navigator.of(context).pushNamed(SettingsPage.routeName);
          },
        );
      } finally {
        if (mounted) {
          setState(() => _moreMenuOpen = false);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final day = ref.watch(currentDateProvider);
    final events = ref.watch(eventsProvider(day)).value ?? const <Event>[];
    final mainTab = ref.watch(mainNavTabProvider);
    final isFilesTab = mainTab == MainNavTab.files;
    final viewMode = ref.watch(timelineViewModeProvider);
    final weekStripVisible = ref.watch(weekStripVisibleProvider);
    final axisEditing = ref.watch(axisInlineEditingProvider);
    final heightPerMinute = ref.watch(heightPerMinuteProvider);
    final snapMinutes = ref.watch(snapMinutesProvider);
    final settings = ref.watch(settingsProvider);
    final axisState = ref.watch(eventAxisProvider);
    final startHour = settings.isFull24h ? 0 : (settings.customStartHour ?? 8);
    final endHour = settings.isFull24h ? 24 : (settings.customEndHour ?? 22);
    final now = ref.watch(currentTimeProvider);
    final inputOpen = ref.watch(inlineInputProvider.select((s) => s != null));
    final drag = ref.watch(dragStateProvider);
    final batchBar = ref.watch(activeBatchBarProvider);
    final scheduledEvents = EventAxisNotifier.scheduledEventsForDay(
      events,
      axisState,
    );
    final unscheduledEvents = EventAxisNotifier.unscheduledEventsForDay(
      events,
      axisState,
    );
    final rightDrawerBadgeCount = isFilesTab ? 0 : unscheduledEvents.length;
    final selected =
        scheduledEvents
            .where((event) => event.id == _selectedEvent?.id)
            .firstOrNull ??
        (drag.isActive ? _selectedEvent : null);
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
        setState(() {
          _selectedEvent = target;
          _selectedTitleDraft = target.title;
        });
      }
    });

    // §8.5 松手时序的第三步：Snackbar（带撤销）。事件总线是唯一入口。
    ref.listen(uiEventsProvider, (_, next) {
      final event = next.value;
      if (event is ShowSnackEvent) _showSnack(event);
    });

    // 页内滑动优先于页外滑动：24h 时间轴开启页内左右滑切天时，内容区横滑由日视图独占，
    // 不触发页外切至文件栏（顶栏与底栏仍可随时页外滑切）；关闭后内容区左滑退让给页外切页。
    final inPageTimelineSwipeDay =
        viewMode == TimelineViewMode.timeline &&
        settings.timelineSwipeDayEnabled;

    return Scaffold(
      drawer: SideDrawer(
        onSelectEvent: (event) {
          if (ref.read(eventAxisProvider.notifier).hasExplicitTime(event.id)) {
            unawaited(_jumpToTimelineEvent(event));
            unawaited(_selectEvent(event));
          } else {
            unawaited(_editEvent(event));
          }
        },
        onEditEvent: _editEvent,
      ),
      endDrawer: Builder(
        builder: (drawerContext) => RightDrawer(
          onJumpToTimeline: (event) {
            Scaffold.maybeOf(drawerContext)?.closeEndDrawer();
            unawaited(_jumpToTimelineEvent(event));
          },
        ),
      ),
      bottomNavigationBar: AnimatedSwitcher(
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
                moreActive: _moreMenuOpen,
                onTapItem: _onNavTap,
                onSwipeLeft: _moreMenuOpen
                    ? null
                    : () => _swipeMainNavTab(swipeLeft: true),
                onSwipeRight: _moreMenuOpen
                    ? null
                    : () => _swipeMainNavTab(swipeLeft: false),
              ),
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
            SafeArea(
              bottom: false,
              child: InteractiveSwipeNodeDeck(
                controller: _deckController,
                viewMode: viewMode,
                day: day,
                dayEvents: events,
                enabled:
                    !isFilesTab &&
                    !inputOpen &&
                    !axisEditing &&
                    !drag.isActive &&
                    selected == null,
                onSwipeLeft: !_moreMenuOpen && !inPageTimelineSwipeDay
                    ? () => _swipeMainNavTab(swipeLeft: true)
                    : null,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    Column(
                      children: <Widget>[
                        if (!isFilesTab) ...<Widget>[
                          if (weekStripVisible)
                            WeekStrip(
                              onHeaderSwipeLeft: _moreMenuOpen
                                  ? null
                                  : () => _swipeMainNavTab(swipeLeft: true),
                              onHeaderSwipeRight: _moreMenuOpen
                                  ? null
                                  : () => _swipeMainNavTab(swipeLeft: false),
                            )
                          else
                            _CompactDateBar(
                              day: day,
                              onExpand: () => unawaited(
                                ref
                                    .read(weekStripVisibleProvider.notifier)
                                    .setVisible(true),
                              ),
                              onSwipeLeft: _moreMenuOpen
                                  ? null
                                  : () => _swipeMainNavTab(swipeLeft: true),
                              onSwipeRight: _moreMenuOpen
                                  ? null
                                  : () => _swipeMainNavTab(swipeLeft: false),
                            ),
                          ColoredBox(
                            color: (!context.isDark && viewMode.isChecklist)
                                ? AppColors.listCanvas
                                : Colors.transparent,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Builder(
                                  builder: (barContext) => _TimelineModeStrip(
                                    viewMode: viewMode,
                                    lastChecklistMode: ref.watch(
                                      lastChecklistModeProvider,
                                    ),
                                    unscheduledCount: unscheduledEvents.length,
                                    onSelectMode: (m) =>
                                        unawaited(_switchViewMode(m)),
                                    onOpenDeck: _deckController.open,
                                    onOpenScheduleDrawer: () => Scaffold.of(
                                      barContext,
                                    ).openEndDrawer(),
                                  ),
                                ),
                                ActiveDeckFilterBar(
                                  viewMode: viewMode,
                                  day: day,
                                  onOpenDeck: _deckController.open,
                                ),
                              ],
                            ),
                          ),
                        ],
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: AppMotion.resolve(
                              context,
                              AppMotion.fast,
                            ),
                            switchInCurve: AppMotion.emphasized,
                            switchOutCurve: AppMotion.exit,
                            layoutBuilder: (currentChild, previousChildren) =>
                                Stack(
                                  fit: StackFit.expand,
                                  children: <Widget>[
                                    ...previousChildren,
                                    ?currentChild,
                                  ],
                                ),
                            transitionBuilder: (child, animation) {
                              if (MediaQuery.disableAnimationsOf(context) ||
                                  _tabSlideDirection == 0) {
                                return child;
                              }
                              final isIncoming =
                                  child.key == ValueKey<MainNavTab>(mainTab);
                              if (!isIncoming) {
                                return FadeTransition(
                                  opacity: animation,
                                  child: child,
                                );
                              }
                              return FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: Offset(
                                      _tabSlideDirection * 0.08,
                                      0,
                                    ),
                                    end: Offset.zero,
                                  ).animate(animation),
                                  child: child,
                                ),
                              );
                            },
                            child: KeyedSubtree(
                              key: ValueKey<MainNavTab>(mainTab),
                              child: isFilesTab
                                  ? FileShelfView(
                                      onSwipeRight: _moreMenuOpen
                                          ? null
                                          : () => _swipeMainNavTab(
                                              swipeLeft: false,
                                            ),
                                      onHeaderSwipeLeft: _moreMenuOpen
                                          ? null
                                          : () => _swipeMainNavTab(
                                              swipeLeft: true,
                                            ),
                                      onHeaderSwipeRight: _moreMenuOpen
                                          ? null
                                          : () => _swipeMainNavTab(
                                              swipeLeft: false,
                                            ),
                                    )
                                  : switch (viewMode) {
                                      TimelineViewMode.timeline =>
                                        UiScale.timelineScope(
                                          context: context,
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              CalendarBody(
                                                key: _bodyKey,
                                                controller: _controller,
                                                day: day,
                                                events: scheduledEvents,
                                                heightPerMinute: heightPerMinute,
                                                snapMinutes: snapMinutes,
                                                defaultDurationMinutes: settings
                                                    .defaultDurationMinutes,
                                                startHour: startHour,
                                                endHour: endHour,
                                                now: now,
                                                selectedEvent:
                                                    (!drag.isActive &&
                                                        !inputOpen)
                                                    ? selected
                                                    : null,
                                                onTapEvent: _onTapEvent,
                                                onSelectedTitleChanged:
                                                    (value) =>
                                                        _selectedTitleDraft =
                                                            value,
                                                onCommitSelectedTitle: () =>
                                                    unawaited(
                                                      _commitSelectedTitle(
                                                        clearSelection: true,
                                                      ),
                                                    ),
                                                onResizeEventStart:
                                                    _startAction,
                                                onClearSelection: () =>
                                                    unawaited(
                                                      _commitSelectedTitle(
                                                        clearSelection: true,
                                                      ),
                                                    ),
                                                onZoomChanged: _onZoomChanged,
                                                onScrollIdle: () =>
                                                    _scrollSettled.value++,
                                                // 拖拽期间锁滚动（§十），松手恢复
                                                scrollEnabled: !drag.isDragging,
                                                swipeDayEnabled: settings
                                                    .timelineSwipeDayEnabled,
                                                // 拖拽跨日只翻横向，纵向不动，手指下的时刻不跳（§8.4）
                                                keepScrollOnDayChange:
                                                    drag.isDragging,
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
                                                        .syncSelection(
                                                          selection,
                                                        );
                                                  }
                                                },
                                              ),
                                              CrossDayZones(state: drag),
                                              EdgeScrollZones(state: drag),
                                            ],
                                          ),
                                        ),
                                      TimelineViewMode.period ||
                                      TimelineViewMode.chain =>
                                        PeriodTimelineView(
                                          day: day,
                                          events: events,
                                          now: now,
                                          onJumpToTimeline: (ev) => unawaited(
                                            _jumpToTimelineEvent(ev),
                                          ),
                                        ),
                                    },
                            ),
                          ),
                        ),
                        if (!isFilesTab &&
                            viewMode == TimelineViewMode.timeline &&
                            selected != null &&
                            !inputOpen)
                          EventActionBar(
                            key: _actionBarKey,
                            event: selected,
                            isDone: axisState.doneEventIds.contains(selected.id),
                            onToggleDone: () => ref
                                .read(eventAxisProvider.notifier)
                                .toggleEventDone(selected.id),
                            onUnschedule: () =>
                                unawaited(_unscheduleEvent(selected)),
                            onEdit: () => _editEvent(selected),
                            onDelete: () => _deleteEvent(selected),
                            onClose: () => unawaited(
                              _commitSelectedTitle(clearSelection: true),
                            ),
                          ),
                      ],
                    ),
                    // 输入态与选中操作条态自动收起右下角入口，避免遮挡（§6.3 层级）；文件栏保留右下角悬浮按钮。
                    if (!inputOpen && !axisEditing && selected == null)
                      if (isFilesTab)
                        const Positioned(
                          right: AppConstants.backToNowRight,
                          bottom: AppConstants.inlineBarGap,
                          child: RightDrawerButton(),
                        )
                      else
                        BackToNow(
                          bodyKey: _bodyKey,
                          scrollSettled: _scrollSettled,
                          topAction: RightDrawerButton(
                            badgeCount: rightDrawerBadgeCount,
                          ),
                        ),
                    if (!isFilesTab && viewMode == TimelineViewMode.timeline)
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
                    if (!isFilesTab && weekStripVisible)
                      Positioned(
                        right: 0,
                        top: AppConstants.weekMonthTopPad,
                        child: IconButton(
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
                      ),
                  ],
                ),
              ),
            ),
            if (!isFilesTab && viewMode == TimelineViewMode.timeline)
              UiScale.timelineScope(
                context: context,
                child: DragOverlay(
                  state: drag,
                  viewportBounds: drag.isActive
                      ? _bodyKey.currentState?.viewportRect()
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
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

/// 隐藏顶部周条时的精简日期栏，留出左侧抽屉入口并提供一键展开周条按钮。
class _CompactDateBar extends StatefulWidget {
  const _CompactDateBar({
    required this.day,
    required this.onExpand,
    this.onSwipeLeft,
    this.onSwipeRight,
  });

  final DateTime day;
  final VoidCallback onExpand;
  final VoidCallback? onSwipeLeft;
  final VoidCallback? onSwipeRight;

  @override
  State<_CompactDateBar> createState() => _CompactDateBarState();
}

class _CompactDateBarState extends State<_CompactDateBar> {
  double? _swipeStartX;
  double _swipeDx = 0;

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final rowHeight = WeekStrip.monthRowHeightOf(context);
    final theme = Theme.of(context);
    final tokens = context.timelineTokens;
    final dark = context.isDark;
    final swipeEnabled =
        widget.onSwipeLeft != null || widget.onSwipeRight != null;

    return ColoredBox(
      key: const Key('compactDateBar'),
      color: dark ? theme.scaffoldBackgroundColor : AppColors.cardSurface,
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
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${widget.day.month}月${widget.day.day}日 ${TimeUtils.weekdayFull(widget.day)}',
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

/// 顶栏主视图双态切换条：「清单（按时段 / 按触发点）」⇄「刻度轴」与右侧上下文联动控件。
class _TimelineModeStrip extends StatelessWidget {
  const _TimelineModeStrip({
    required this.viewMode,
    required this.lastChecklistMode,
    required this.unscheduledCount,
    required this.onSelectMode,
    required this.onOpenDeck,
    required this.onOpenScheduleDrawer,
  });

  final TimelineViewMode viewMode;
  final TimelineViewMode lastChecklistMode;
  final int unscheduledCount;
  final ValueChanged<TimelineViewMode> onSelectMode;
  final VoidCallback onOpenDeck;
  final VoidCallback onOpenScheduleDrawer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final isChecklist = viewMode.isChecklist;

    final barBg = dark ? scheme.surfaceContainerLowest : AppColors.cardSurface;
    final segBg = dark
        ? scheme.surfaceContainerHigh
        : scheme.surfaceContainerHighest.withValues(alpha: 0.7);

    Widget buildPrimaryTab({
      required Key key,
      required IconData icon,
      required String label,
      required bool active,
      required VoidCallback onTap,
    }) {
      return Material(
        color: active
            ? (dark ? scheme.primaryContainer : scheme.surface)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  icon,
                  size: 15,
                  color: active
                      ? (dark ? scheme.onPrimaryContainer : scheme.primary)
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Text(
                  label,
                  maxLines: 1,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active
                        ? (dark ? scheme.onPrimaryContainer : scheme.onSurface)
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      key: const Key('timelineModeStrip'),
      color: barBg,
      padding: const EdgeInsets.fromLTRB(
        AppConstants.md,
        6,
        AppConstants.md,
        6,
      ),
      child: Row(
        children: <Widget>[
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: segBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    buildPrimaryTab(
                      key: const Key('modeStripChecklistBtn'),
                      icon: Icons.checklist_rounded,
                      label: '清单',
                      active: isChecklist,
                      onTap: () {
                        if (!isChecklist) {
                          onSelectMode(
                            lastChecklistMode.isChecklist
                                ? lastChecklistMode
                                : TimelineViewMode.period,
                          );
                        }
                      },
                    ),
                    buildPrimaryTab(
                      key: const Key('modeStripTimelineBtn'),
                      icon: Icons.view_day_rounded,
                      label: '刻度轴',
                      active: !isChecklist,
                      onTap: () {
                        if (isChecklist) {
                          onSelectMode(TimelineViewMode.timeline);
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          const Spacer(),
          if (isChecklist)
            Flexible(
              fit: FlexFit.loose,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Material(
                  key: const Key('modeStripOpenDeckBtn'),
                  color: segBg,
                  borderRadius: BorderRadius.circular(999),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      unawaited(HapticFeedback.selectionClick());
                      onOpenDeck();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.layers_outlined,
                            size: 15,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '节点面板',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            )
          else if (unscheduledCount > 0)
            Flexible(
              fit: FlexFit.loose,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Material(
                  key: const Key('modeStripUnscheduledChip'),
                  color: scheme.primaryContainer.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(999),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onOpenScheduleDrawer,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.schedule_send_outlined,
                            size: 14,
                            color: scheme.onPrimaryContainer,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '待排 $unscheduledCount',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: scheme.onPrimaryContainer,
                              fontFeatures: AppTextStyles.tabularFigures,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
