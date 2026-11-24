import 'dart:async';

import 'package:calendar_view/calendar_view.dart' as cv;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/utils/fragment_utils.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/drag_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/inline_input_provider.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import '../../settings/pages/settings_page.dart';
import '../widgets/back_to_now.dart';
import '../widgets/bottom_nav_bar.dart';
import '../widgets/calendar_body.dart';
import '../widgets/cross_day_zones.dart';
import '../widgets/drag_overlay.dart';
import '../widgets/event_action_bar.dart';
import '../widgets/event_edit_sheet.dart';
import '../widgets/inline_input_bar.dart';
import '../widgets/side_drawer.dart';
import '../widgets/week_strip.dart';

/// 操作条占独立布局行，浮层坐标仍以 Scaffold body 为原点。
class DayViewPage extends ConsumerStatefulWidget {
  const DayViewPage({super.key});

  @override
  ConsumerState<DayViewPage> createState() => _DayViewPageState();
}

class _DayViewPageState extends ConsumerState<DayViewPage> {
  static const _timelineItemIndex = 1;
  static const _settingsItemIndex = 4;

  final _controller = cv.EventController<Event>();
  final _bodyKey = GlobalKey<CalendarBodyState>();
  final _actionBarKey = GlobalKey();
  Event? _selectedEvent;
  bool _editorOpen = false;

  Future<void> _editEvent(Event event) async {
    if (_editorOpen || ref.read(dragStateProvider).isActive) return;
    _editorOpen = true;
    await submitInlineInput(ref);
    if (!mounted) return;
    await showEventEditSheet(context, event);
    if (mounted) _editorOpen = false;
  }

  Future<void> _selectEvent(Event event) async {
    await submitInlineInput(ref);
    if (!mounted) return;
    final day = ref.read(currentDateProvider);
    final events = ref.read(eventsProvider(day)).value ?? const <Event>[];
    for (final band in buildFragmentBands(events)) {
      if (band.events.any((member) => member.id == event.id)) {
        final provider = expandedBandsProvider(day);
        ref.read(provider.notifier).state = {...ref.read(provider), band.id};
      }
    }
    setState(() => _selectedEvent = event);
  }

  void _startAction(Event event, DragMode mode, Offset position) {
    final rect = _bodyKey.currentState?.rectForEvent(event);
    if (rect == null || ref.read(dragStateProvider).isDragging) return;
    final notifier = ref.read(dragStateProvider.notifier);
    final pointer = UiScale.screenToLocal(context, position);
    if (mode == DragMode.moving) {
      notifier.start(
        event: event,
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
        event: event,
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

  Future<void> _onNavTap(int index) async {
    if (index == _timelineItemIndex) return;
    if (index == _settingsItemIndex) {
      await submitInlineInput(ref);
      if (!mounted) return;
      await Navigator.of(context).pushNamed(SettingsPage.routeName);
      return;
    }
    final label = BottomNavBar.items[index].label;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$label 将在后续里程碑开放'),
          behavior: SnackBarBehavior.floating,
          duration: AppConstants.undoSnackbarDuration,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final day = ref.watch(currentDateProvider);
    final events = ref.watch(eventsProvider(day)).value ?? const <Event>[];
    final heightPerMinute = ref.watch(heightPerMinuteProvider);
    final snapMinutes = ref.watch(snapMinutesProvider);
    final settings = ref.watch(settingsProvider);
    final startHour = settings.isFull24h ? 0 : (settings.customStartHour ?? 8);
    final endHour = settings.isFull24h ? 24 : (settings.customEndHour ?? 22);
    final now = ref.watch(currentTimeProvider);
    final inputOpen = ref.watch(inlineInputProvider.select((s) => s != null));
    final drag = ref.watch(dragStateProvider);
    final selected =
        events.where((event) => event.id == _selectedEvent?.id).firstOrNull ??
        (drag.isActive ? _selectedEvent : null);
    ref.listen(currentDateProvider, (_, next) {
      if (!ref.read(dragStateProvider).isActive && _selectedEvent != null) {
        setState(() => _selectedEvent = null);
      }
    });

    // §8.5 松手时序的第三步：Snackbar（带撤销）。事件总线是唯一入口。
    ref.listen(uiEventsProvider, (_, next) {
      final event = next.value;
      if (event is ShowSnackEvent) _showSnack(event);
    });

    return Scaffold(
      drawer: SideDrawer(onSelectEvent: _selectEvent, onEditEvent: _editEvent),
      bottomNavigationBar: BottomNavBar(
        currentIndex: _timelineItemIndex,
        onTapItem: _onNavTap,
      ),
      // 左边缘 52dp 是刻度列，横滑换日优先于拉抽屉；抽屉只由左上角图标打开（D52）
      drawerEnableOpenDragGesture: false,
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
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  Column(
                    children: <Widget>[
                      const WeekStrip(),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CalendarBody(
                              key: _bodyKey,
                              controller: _controller,
                              day: day,
                              events: events,
                              heightPerMinute: heightPerMinute,
                              snapMinutes: snapMinutes,
                              defaultDurationMinutes:
                                  settings.defaultDurationMinutes,
                              startHour: startHour,
                              endHour: endHour,
                              now: now,
                              onEditEvent: _editEvent,
                              onZoomChanged: _onZoomChanged,
                              onScrollIdle: () => _scrollSettled.value++,
                              // 拖拽期间锁滚动（§十），松手恢复
                              scrollEnabled: !drag.isDragging,
                              // 拖拽跨日只翻横向，纵向不动，手指下的时刻不跳（§8.4）
                              keepScrollOnDayChange: drag.isDragging,
                              // 时间轴横滑换日（D51）：库吸附到整日，写回同一个 currentDateProvider，周条随之居中
                              onDayChange: (day) =>
                                  ref.read(currentDateProvider.notifier).state =
                                      day,
                              // T8 内联创建桥（§8.1）：开＝写入选区，被点掉＝提交或取消
                              onSlotSelection: (selection) {
                                if (selection == null) {
                                  submitInlineInput(ref);
                                } else {
                                  ref
                                      .read(inlineInputProvider.notifier)
                                      .syncSelection(selection);
                                }
                              },
                            ),
                            CrossDayZones(state: drag),
                          ],
                        ),
                      ),
                      if (selected != null && !inputOpen)
                        EventActionBar(
                          key: _actionBarKey,
                          event: selected,
                          onStart: (mode, position) =>
                              _startAction(selected, mode, position),
                          onEdit: () => _editEvent(selected),
                          onClose: () => setState(() => _selectedEvent = null),
                        ),
                    ],
                  ),
                  // 输入态不出现回当前药丸，二者都占右下角（§6.3 层级）
                  if (!inputOpen && selected == null)
                    BackToNow(bodyKey: _bodyKey, scrollSettled: _scrollSettled),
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
                ],
              ),
            ),
            DragOverlay(state: drag),
          ],
        ),
      ),
    );
  }

  int? _trackedPointer;

  void _onPointerDown(PointerDownEvent event) {
    _trackedPointer ??= event.pointer;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _trackedPointer) return;
    if (!ref.read(dragStateProvider).isDragging) return;
    ref
        .read(dragStateProvider.notifier)
        .trackPointer(
          UiScale.screenToLocal(context, event.position),
          MediaQuery.sizeOf(context).width,
          zoneWidth: UiScale.minTouchTargetOf(context),
        );
  }

  // 块上的识别器若还在，会先一步 finish/cancel；notifier 两头都幂等
  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _trackedPointer) return;
    _trackedPointer = null;
    if (ref.read(dragStateProvider).isDragging) {
      unawaited(ref.read(dragStateProvider.notifier).finish());
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _trackedPointer) return;
    _trackedPointer = null;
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
