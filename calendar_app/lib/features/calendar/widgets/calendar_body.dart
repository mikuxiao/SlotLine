import 'dart:async';

import 'package:flutter/material.dart';
import 'package:infinite_calendar_view/infinite_calendar_view.dart' as icv;

import '../../../core/constants/app_constants.dart';
import '../../../core/painters/timeline_painters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../data/models/event_model.dart';
import 'event_layer.dart';
import 'inline_input_card.dart';

/// 库可行性边界（§12.4）：
/// · 不用库的 DraggableEventWidget（D26），事件块只有我们自己的手势；
/// · 空白区点击走库的 onSlotTap（M2 内联输入接这里），拖选走 SlotSelectionParam（D27）；
/// · 高度＝hourHeight/60，单位对齐见 §11.1。
class CalendarBody extends StatefulWidget {
  const CalendarBody({
    super.key,
    required this.controller,
    required this.day,
    required this.events,
    required this.heightPerMinute,
    required this.snapMinutes,
    required this.now,
    this.onZoomChanged,
    this.onScrollIdle,
    this.scrollEnabled = true,
    this.onSlotSelection,
  });

  final icv.EventsController controller;
  final DateTime day;
  final List<Event> events;
  final double heightPerMinute;
  final int snapMinutes;
  final DateTime now;
  final ValueChanged<double>? onZoomChanged;

  /// 滚动停下 150ms 后回调，供 BackToNow 判定（D40）
  final VoidCallback? onScrollIdle;
  final bool scrollEnabled;

  /// 内联输入桥（§8.1／§9.3）：库的选区事件转给页面，状态与落库都归页面
  final ValueChanged<icv.SlotSelection?>? onSlotSelection;

  @override
  State<CalendarBody> createState() => CalendarBodyState();
}

class CalendarBodyState extends State<CalendarBody> {
  final plannerKey = GlobalKey<icv.EventsPlannerState>();

  late double _heightPerMinute = widget.heightPerMinute;
  DateTime? _lastSyncedDay;
  bool _swappedDuringUpdate = false;
  Timer? _idleTimer;

  /// 「点其他槽＝提交当前＋新槽重开」（§9.3）：库会先清掉旧选区，
  /// 新选区只能在清理完成后的那一帧再开，否则同一帧里被它覆盖。
  icv.SlotSelection? _pendingReopen;
  bool _inputWasOpen = false;

  void _onSlotTap(int column, DateTime exact, DateTime rounded) {
    if (!_inputWasOpen) return;
    _pendingReopen = icv.SlotSelection(
        column, rounded, rounded, AppConstants.defaultDurationMinutes);
  }

  void _onSlotSelectionChange(icv.SlotSelection? selection) {
    if (selection != null) {
      _pendingReopen = null;
      _inputWasOpen = true;
    } else {
      _inputWasOpen = false;
    }
    widget.onSlotSelection?.call(selection);
    if (selection != null) return;
    final pending = _pendingReopen;
    _pendingReopen = null;
    if (pending == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openSelection(pending);
    });
  }

  /// 我们自己开选区时库不会回调，得手动转给页面。
  void _openSelection(icv.SlotSelection selection) {
    _inputWasOpen = true;
    widget.controller.changeSlotSelection(selection);
    widget.onSlotSelection?.call(selection);
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    super.dispose();
  }

  /// 每次滚动都重置 150ms 计时器，停下才判定（D40）
  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification && notification.depth == 0) {
      _viewportHeight = notification.metrics.viewportDimension;
      _idleTimer?.cancel();
      _idleTimer = Timer(AppConstants.backToNowSettleDelay, () {
        if (mounted) widget.onScrollIdle?.call();
      });
    }
    return false;
  }

  /// 当前密度下的视口高，供 BackToNow 判定「当前时刻是否滚出视口」。
  /// 库的 `height` 是 late 字段，首帧布局前读取会 LateError，所以取滚动指标记一份。
  double get viewportHeight => _viewportHeight;
  double _viewportHeight = 0;

  double get heightPerMinute => _heightPerMinute;

  double get scrollOffset {
    final controller = plannerKey.currentState?.mainVerticalController;
    if (controller == null || !controller.hasClients) return 0;
    return controller.offset;
  }

  double get dayOffset => _heightPerMinute * AppConstants.minutesPerDay;

  /// 当前时刻线在当天内容坐标系里的 y
  double get nowContentOffset =>
      TimeUtils.minutesOfDay(widget.now) * _heightPerMinute;

  /// 当前时刻线是否滚出视口（非今天时无意义，调用方自行判断）
  bool get nowLineOutOfView {
    if (plannerKey.currentState == null || viewportHeight <= 0) return false;
    final top = scrollOffset;
    return nowContentOffset < top || nowContentOffset > top + viewportHeight;
  }

  /// 把当前时刻线放到视口上 1/3 处
  double centeredNowOffset() => (nowContentOffset -
          viewportHeight * AppConstants.backToNowNowGap)
      .clamp(0.0, dayOffset)
      .toDouble();

  /// 打开时滚到「当前时刻 − 2h」，非今天滚到 00:00（D39/D44）
  double initialOffsetFor(DateTime day) {
    final isToday = TimeUtils.isSameDay(day, widget.now);
    final minutes = isToday
        ? (widget.now.hour * 60 + widget.now.minute) -
            AppConstants.offScrollHoursBeforeNow * 60
        : 0;
    return (minutes * _heightPerMinute).clamp(0.0, dayOffset).toDouble();
  }

  void jumpToOffset(double offset) {
    final controller = plannerKey.currentState?.mainVerticalController;
    if (controller == null ||
        !controller.hasClients ||
        !controller.position.hasContentDimensions) {
      return;
    }
    controller.jumpTo(
        offset.clamp(0.0, controller.position.maxScrollExtent).toDouble());
  }

  /// 设置页两档密度走这条路：库的 didUpdateWidget 不会重读 heightPerMinute（§11.1）
  void applyHeightPerMinute(double heightPerMinute) {
    if (!mounted) return;
    setState(() => _heightPerMinute = heightPerMinute);
    plannerKey.currentState?.updateHeightPerMinute(heightPerMinute);
  }

  @override
  void initState() {
    super.initState();
    _syncController();
    _lastSyncedDay = widget.day;
  }

  @override
  void didUpdateWidget(CalendarBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final dataChanged = widget.day != oldWidget.day ||
        !identical(widget.events, oldWidget.events);
    if (dataChanged) {
      _swappedDuringUpdate = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _applyPendingSwap());
    }
    if (widget.heightPerMinute != oldWidget.heightPerMinute &&
        widget.heightPerMinute != _heightPerMinute) {
      applyHeightPerMinute(widget.heightPerMinute);
    }
  }

  void _applyPendingSwap() {
    if (!mounted) return;
    if (!_swappedDuringUpdate) return;
    _swappedDuringUpdate = false;
    final dayChanged = _lastSyncedDay != widget.day;
    _syncController();
    _lastSyncedDay = widget.day;
    if (dayChanged) {
      // 换日：输入块属于旧日，按「点框外」同一条口径提交掉
      if (_inputWasOpen) _closeSelection();
      // 换日后时间轴滚至 00:00，今天滚到当前时刻 − 2h 附近（§6.3）
      plannerKey.currentState?.jumpToDate(widget.day);
      jumpToOffset(initialOffsetFor(widget.day));
    }
  }

  void _closeSelection() {
    _inputWasOpen = false;
    _pendingReopen = null;
    widget.controller.changeSlotSelection(null);
    widget.onSlotSelection?.call(null);
  }

  void _syncController() {
    widget.controller.updateCalendarData((data) {
      data.clearAll();
      data.addEvents(toLibEvents(widget.events));
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.timelineTokens;
    final theme = Theme.of(context);
    final scaffoldColor = theme.scaffoldBackgroundColor;
    final isToday = TimeUtils.isSameDay(widget.day, widget.now);

    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: icv.EventsPlanner(
        key: plannerKey,
        controller: widget.controller,
        initialDate: widget.day,
        daysShowed: 1,
        daySeparationWidth: 0,
        heightPerMinute: _heightPerMinute,
        maxPreviousDays: 400,
        maxNextDays: 400,
        automaticAdjustHorizontalScrollToDay: false,
        verticalScrollPhysics:
            widget.scrollEnabled ? null : const NeverScrollableScrollPhysics(),
        initialVerticalScrollOffset: initialOffsetFor(widget.day),
        timesIndicatorsParam: icv.TimesIndicatorsParam(
          timesIndicatorsWidth: AppConstants.timeAxisWidth,
          timesIndicatorsHorizontalPadding: AppConstants.xs,
          timesIndicatorsCustomPainter: (heightPerMinute) =>
              TimelineLabelsPainter(
            heightPerMinute: heightPerMinute,
            labelColor: tokens.axisLabel,
            now: widget.now,
            showNowCapsule: isToday,
            capsuleColor: tokens.nowCapsule,
            capsuleTextColor: tokens.nowCapsuleText,
          ),
        ),
        daysHeaderParam: const icv.DaysHeaderParam(daysHeaderVisibility: false),
        fullDayParam:
            const icv.FullDayParam(fullDayEventsBarVisibility: false),
        offTimesParam: const icv.OffTimesParam(
            offTimesAllDaysRanges: <icv.OffTimeRange>[]),
        currentHourIndicatorParam: icv.CurrentHourIndicatorParam(
          currentHourIndicatorHourVisibility:
              false, // 胶囊由刻度列自己画（§9.3）
          currentHourIndicatorCustomPainter: (heightPerMinute, _) =>
              NowLinePainter(
            heightPerMinute: heightPerMinute,
            now: widget.now,
            color: tokens.nowLine,
            visible: isToday,
          ),
        ),
        dayEventsArranger: const DayOverlapArranger(),
        pinchToZoomParam: icv.PinchToZoomParameters(
          pinchToZoom: true,
          // 23dp/时档＝0.383 hpm，低于库默认下限 0.5，故放宽（§11.1 单位对齐）
          pinchToZoomMinHeightPerMinute: AppConstants.minHeightPerMinute,
          pinchToZoomMaxHeightPerMinute: AppConstants.maxZoom,
          onZoomChange: (value) {
            _heightPerMinute = value;
            widget.onZoomChanged?.call(value);
          },
        ),
        dayParam: icv.DayParam(
          dayTopPadding: 0,
          dayBottomPadding: 0,
          dayColor: scaffoldColor,
          todayColor: scaffoldColor,
          onSlotMinutesRound: widget.snapMinutes,
          onSlotRoundAlwaysBefore: false, // 四舍五入，与 §11.2 一致
          dayCustomPainter: (heightPerMinute, _) => GridLinesPainter(
            heightPerMinute: heightPerMinute,
            hourColor: tokens.hourLine,
            halfHourColor: tokens.halfHourLine,
            trackBorderColor: tokens.trackBorder,
          ),
          dayEventBuilder: buildEventBlock,
          onSlotTap: _onSlotTap,
          slotSelectionParam: icv.SlotSelectionParam(
            enableTapSlotSelection: true, // T8：点空档出时间块＋内联输入
            enableLongPressSlotSelection: true, // T8：长按拖选同样接内联输入
            slotSelectionDefaultDurationInMinutes: (column, date) =>
                AppConstants.defaultDurationMinutes,
            enableSlotSelectionResize: true,
            canDragSlotSelectionAfterShow: true,
            clearWhenBackgroundTap: true,
            slotSelectionContentBuilder: (slot) => InlineInputCard(
              selection: slot,
              controller: widget.controller,
            ),
            // 拉伸热区只留手势，不画库默认的 drag_handle 图标（§9.2 皮由我们出）
            slotSelectionTopHandleBuilder: () =>
                const _TransparentResizeHandle(),
            slotSelectionBottomHandleBuilder: () =>
                const _TransparentResizeHandle(),
            onSlotSelectionChange: _onSlotSelectionChange,
          ),
        ),
      ),
    );
  }
}

/// 拉伸热区：库默认的 15dp drag_handle 图标与备案5 不符，这里只保留手势。
/// alpha 取 1/255 而非 0——ColoredBox 全透明时不参与命中测试。
class _TransparentResizeHandle extends StatelessWidget {
  const _TransparentResizeHandle();

  @override
  Widget build(BuildContext context) => const SizedBox(
        height: AppConstants.inlineHandleHeight,
        width: double.infinity,
        child: ColoredBox(color: Color(0x01000000)),
      );
}
