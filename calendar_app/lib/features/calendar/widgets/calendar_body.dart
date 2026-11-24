import 'dart:async';

import 'package:calendar_view/calendar_view.dart' as cv;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/painters/timeline_painters.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/fragment_utils.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/inline_input_provider.dart';
import 'event_layer.dart';
import 'fragment_band.dart';
import 'inline_input_card.dart';

class CalendarBody extends ConsumerStatefulWidget {
  const CalendarBody({
    super.key,
    required this.controller,
    required this.day,
    required this.events,
    required this.heightPerMinute,
    required this.snapMinutes,
    required this.now,
    this.defaultDurationMinutes = AppConstants.defaultDurationMinutes,
    this.startHour = 0,
    this.endHour = 24,
    this.onZoomChanged,
    this.onScrollIdle,
    this.scrollEnabled = true,
    this.onSlotSelection,
    this.onDayChange,
    this.keepScrollOnDayChange = false,
    this.onEditEvent,
  });

  final cv.EventController<Event> controller;
  final DateTime day;
  final List<Event> events;
  final double heightPerMinute;
  final int snapMinutes;
  final DateTime now;
  final int defaultDurationMinutes;
  final int startHour;
  final int endHour;
  final ValueChanged<double>? onZoomChanged;
  final VoidCallback? onScrollIdle;
  final bool scrollEnabled;
  final ValueChanged<SlotSelection?>? onSlotSelection;
  final ValueChanged<DateTime>? onDayChange;
  final bool keepScrollOnDayChange;
  final ValueChanged<Event>? onEditEvent;

  @override
  ConsumerState<CalendarBody> createState() => CalendarBodyState();
}

class CalendarBodyState extends ConsumerState<CalendarBody> {
  final plannerKey = GlobalKey<cv.DayViewState<Event>>();
  final _positions = <DateTime, ScrollPosition>{};
  final _paintOffset = ValueNotifier<double>(0);
  final _pointers = <int, Offset>{};
  late double _heightPerMinute = widget.heightPerMinute;
  late DateTime _lastSyncedDay = widget.day;
  Map<String, FragmentBand> _bands = const {};
  Map<String, String> _expandedOwner = const {};
  Timer? _idleTimer;
  bool _syncScheduled = false;
  DateTime? _swipedDay;
  double? _pendingOffset;
  double _viewportHeight = 0;
  int _selectionSerial = 0;
  double? _pinchDistance;
  double _pinchHeight = 0;
  double _pinchMinute = 0;

  double get viewportHeight => _viewportHeight;
  double get heightPerMinute => _heightPerMinute;
  double get scrollOffset =>
      _positions[widget.day]?.pixels ?? _paintOffset.value;
  int get _visibleMinutes => (widget.endHour - widget.startHour) * 60;
  double get dayOffset => _heightPerMinute * _visibleMinutes;
  double get nowContentOffset =>
      (TimeUtils.minutesOfDay(widget.now) - widget.startHour * 60) *
      _heightPerMinute;
  bool get nowLineOutOfView =>
      viewportHeight > 0 &&
      (nowContentOffset < scrollOffset ||
          nowContentOffset > scrollOffset + viewportHeight);

  double centeredNowOffset() =>
      (nowContentOffset - viewportHeight * AppConstants.backToNowNowGap).clamp(
        0.0,
        dayOffset,
      );

  double initialOffsetFor(DateTime day) {
    final minutes = TimeUtils.isSameDay(day, widget.now)
        ? TimeUtils.minutesOfDay(widget.now) -
              AppConstants.offScrollHoursBeforeNow * 60 -
              widget.startHour * 60
        : 0;
    return (minutes * _heightPerMinute).clamp(0.0, dayOffset);
  }

  void jumpToOffset(double offset) {
    _pendingOffset = offset;
    _applyOffset();
  }

  void _applyOffset() {
    final position = _positions[widget.day];
    final offset = _pendingOffset;
    if (position == null || !position.hasContentDimensions || offset == null) {
      return;
    }
    _pendingOffset = null;
    position.jumpTo(
      offset.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
    _recordScroll(widget.day, position);
  }

  void _attachPosition(DateTime day, ScrollPosition position) {
    _positions[day] = position;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _positions[day] != position || day != widget.day) return;
      _applyOffset();
      _recordScroll(day, position);
    });
  }

  void _detachPosition(DateTime day, ScrollPosition position) {
    if (_positions[day] == position) _positions.remove(day);
  }

  void _recordScroll(DateTime day, ScrollPosition position) {
    if (!mounted || day != widget.day || !position.hasContentDimensions) return;
    _viewportHeight = position.viewportDimension;
    _paintOffset.value = position.pixels;
    _idleTimer?.cancel();
    _idleTimer = Timer(AppConstants.backToNowSettleDelay, () {
      if (mounted) widget.onScrollIdle?.call();
    });
  }

  void applyHeightPerMinute(double value) {
    if (!mounted || value == _heightPerMinute) return;
    final wasDense =
        _heightPerMinute * 60 < AppConstants.fragBandDenseHourHeight;
    final isDense = value * 60 < AppConstants.fragBandDenseHourHeight;
    _pendingOffset ??= scrollOffset / _heightPerMinute * value;
    setState(() => _heightPerMinute = value);
    if (wasDense != isDense) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final provider = expandedBandsProvider(widget.day);
        if (ref.read(provider).isNotEmpty) {
          ref.read(provider.notifier).state = <String>{};
        }
      });
    }
  }

  void _pointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length != 2 || !widget.scrollEnabled) return;
    final points = _pointers.values.toList();
    _pinchDistance = (points[0] - points[1]).distance;
    _pinchHeight = _heightPerMinute;
    _pinchMinute =
        (scrollOffset + (points[0].dy + points[1].dy) / 2) / _heightPerMinute;
    setState(() {});
  }

  void _pointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;
    final distance = _pinchDistance;
    if (distance == null || distance <= 0 || _pointers.length != 2) return;
    final points = _pointers.values.toList();
    final value = (_pinchHeight * (points[0] - points[1]).distance / distance)
        .clamp(AppConstants.minHeightPerMinute, AppConstants.maxZoom);
    _pendingOffset = _pinchMinute * value - (points[0].dy + points[1].dy) / 2;
    applyHeightPerMinute(value);
    widget.onZoomChanged?.call(value);
  }

  void _pointerEnd(PointerEvent event) {
    _pointers.remove(event.pointer);
    // 第二指离开后仍锁到最后一指抬起，避免余下的一指突然滚动。
    if (_pointers.isEmpty && _pinchDistance != null) {
      setState(() => _pinchDistance = null);
    }
  }

  void _onDayChange(DateTime day) {
    if (TimeUtils.isSameDay(day, widget.day)) return;
    _swipedDay = day;
    widget.onDayChange?.call(day);
  }

  void _openSelection(SlotSelection selection) {
    if (_pinchDistance != null || !widget.scrollEnabled) return;
    if (ref.read(inlineInputProvider) != null) {
      widget.onSlotSelection?.call(null);
    }
    _selectionSerial++;
    widget.onSlotSelection?.call(selection);
  }

  void _updateSelection(SlotSelection selection) {
    if (_pinchDistance != null || !widget.scrollEnabled) return;
    ref.read(inlineInputProvider.notifier).updateSelection(selection);
  }

  Rect? rectForEvent(Event event) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final width = box.size.width.floorToDouble() - AppConstants.timeAxisWidth;
    final arranged = const DayOverlapArranger().arrange(
      events: toLibEvents(
        layoutDay(
          widget.events,
          expanded: ref.read(expandedBandsProvider(widget.day)),
        ).events,
      ),
      height: dayOffset,
      width: width,
      heightPerMinute: _heightPerMinute,
      startHour: widget.startHour,
      calendarViewDate: widget.day,
    );
    for (final item in arranged) {
      if (domainOf(item.events.single)?.id != event.id) continue;
      final origin = UiScale.screenToLocal(
        context,
        box.localToGlobal(Offset.zero),
      );
      return Rect.fromLTWH(
        origin.dx + AppConstants.timeAxisWidth + item.left,
        origin.dy + item.top - scrollOffset,
        width - item.left - item.right,
        (dayOffset - item.top - item.bottom).clamp(1.0, double.infinity),
      );
    }
    return null;
  }

  Widget _buildDayEvent(LibEvent libEvent, double height, double width) {
    final event = domainOf(libEvent);
    if (event == null) return const SizedBox.shrink();
    final band = _bands[event.id];
    if (band != null) {
      return AbsorbPointer(
        child: FragmentBandView(
          band: band,
          width: width,
          heightPerMinute: _heightPerMinute,
        ),
      );
    }
    final owner = _expandedOwner[event.id];
    final block = buildEventBlock(
      libEvent,
      height,
      width,
      _heightPerMinute,
      onTap: () => widget.onEditEvent?.call(event),
    );
    return owner == null ? block : FragmentFadeIn(child: block);
  }

  @override
  void initState() {
    super.initState();
    _paintOffset.value = initialOffsetFor(widget.day);
    _syncController();
  }

  @override
  void didUpdateWidget(CalendarBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.day != oldWidget.day ||
        !identical(widget.events, oldWidget.events)) {
      if (widget.day != oldWidget.day) {
        _pendingOffset =
            widget.keepScrollOnDayChange || _swipedDay == widget.day
            ? _paintOffset.value
            : initialOffsetFor(widget.day);
      }
      _scheduleSync();
    }
    if (widget.heightPerMinute != oldWidget.heightPerMinute) {
      applyHeightPerMinute(widget.heightPerMinute);
    }
  }

  void _scheduleSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      _syncController();
      if (_lastSyncedDay != widget.day) {
        _lastSyncedDay = widget.day;
        if (ref.read(inlineInputProvider) != null) {
          widget.onSlotSelection?.call(null);
        }
        if (_swipedDay != widget.day) {
          plannerKey.currentState?.jumpToDate(widget.day);
        }
        _swipedDay = null;
      }
      _applyOffset();
    });
  }

  void _syncController() {
    final layout = layoutDay(
      widget.events,
      expanded: ref.read(expandedBandsProvider(widget.day)),
    );
    _bands = layout.bands;
    _expandedOwner = layout.expandedOwner;
    widget.controller
      ..clear()
      ..addAll(toLibEvents(layout.events));
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _paintOffset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.timelineTokens;
    final selection = ref.watch(inlineInputProvider)?.selection;
    final enabled = widget.scrollEnabled && _pinchDistance == null;
    ref.listen<Set<String>>(
      expandedBandsProvider(widget.day),
      (_, _) => _scheduleSync(),
    );
    return LayoutBuilder(
      builder: (context, constraints) => Align(
        alignment: Alignment.topLeft,
        // 长日期分页在小数页宽下积累精度误差，统一绘制与命中宽度。
        child: SizedBox(
          width: constraints.maxWidth.floorToDouble(),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: _pointerDown,
            onPointerMove: _pointerMove,
            onPointerUp: _pointerEnd,
            onPointerCancel: _pointerEnd,
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  CustomPaint(
                    foregroundPainter: _TimelineForeground(
                      offset: _paintOffset,
                      heightPerMinute: _heightPerMinute,
                      visibleMinutes: _visibleMinutes,
                      labels: TimelineLabelsPainter(
                        heightPerMinute: _heightPerMinute,
                        labelColor: tokens.axisLabel,
                        now: widget.now,
                        showNowCapsule: TimeUtils.isSameDay(
                          widget.day,
                          widget.now,
                        ),
                        capsuleColor: tokens.nowCapsule,
                        capsuleTextColor: tokens.nowCapsuleText,
                        startHour: widget.startHour,
                        endHour: widget.endHour,
                      ),
                      nowLine: NowLinePainter(
                        heightPerMinute: _heightPerMinute,
                        now: widget.now,
                        color: tokens.nowLine,
                        visible: TimeUtils.isSameDay(widget.day, widget.now),
                        startHour: widget.startHour,
                        endHour: widget.endHour,
                      ),
                    ),
                    child: cv.DayView<Event>(
                      key: plannerKey,
                      controller: widget.controller,
                      initialDay: widget.day,
                      startHour: widget.startHour,
                      endHour: widget.endHour,
                      heightPerMinute: _heightPerMinute,
                      scrollOffset: initialOffsetFor(widget.day),
                      keepScrollOffset: true,
                      scrollPhysics: enabled
                          ? const ClampingScrollPhysics()
                          : const NeverScrollableScrollPhysics(),
                      pageViewPhysics: enabled
                          ? const PageScrollPhysics()
                          : const NeverScrollableScrollPhysics(),
                      onPageChange: (day, _) => _onDayChange(day),
                      safeAreaOption: const cv.SafeAreaOption(
                        top: false,
                        bottom: false,
                        left: false,
                        right: false,
                      ),
                      dayTitleBuilder: cv.DayHeader.hidden,
                      fullDayEventBuilder: (_, _) => const SizedBox.shrink(),
                      timeLineWidth: AppConstants.timeAxisWidth,
                      timeLineBuilder: (_) => const SizedBox.shrink(),
                      showVerticalLine: false,
                      verticalLineOffset: 0,
                      hourIndicatorSettings: const cv.HourIndicatorSettings(
                        color: Colors.transparent,
                        height: 0,
                        offset: 0,
                      ),
                      liveTimeIndicatorSettings:
                          const cv.LiveTimeIndicatorSettings(height: 0),
                      backgroundColor:
                          Theme.of(context).scaffoldBackgroundColor,
                      eventArranger: const DayOverlapArranger(),
                      eventTileBuilder: (day, events, bounds, start, end) =>
                          _buildDayEvent(
                            events.single,
                            bounds.height,
                            bounds.width,
                          ),
                      dayDetectorBuilder:
                          ({
                            required date,
                            required height,
                            required width,
                            required heightPerMinute,
                            required minuteSlotSize,
                          }) => _CalendarDaySurface(
                            day: date,
                            events: TimeUtils.isSameDay(date, widget.day)
                                ? widget.events
                                : const <Event>[],
                            height: height,
                            width: width,
                            heightPerMinute: heightPerMinute,
                            snapMinutes: widget.snapMinutes,
                            startHour: widget.startHour,
                            endHour: widget.endHour,
                            enabled: enabled,
                            onOpen: _openSelection,
                            onUpdate: _updateSelection,
                            onAttach: _attachPosition,
                            onDetach: _detachPosition,
                            onScroll: _recordScroll,
                          ),
                    ),
                  ),
                  if (selection != null &&
                      TimeUtils.isSameDay(selection.startDateTime, widget.day))
                    _SelectionOverlay(
                      day: widget.day,
                      width: constraints.maxWidth.floorToDouble(),
                      offset: _paintOffset,
                      heightPerMinute: _heightPerMinute,
                      snapMinutes: widget.snapMinutes,
                      startHour: widget.startHour,
                      enabled: enabled,
                      selection: selection,
                      selectionSerial: _selectionSerial,
                      onUpdate: _updateSelection,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CalendarDaySurface extends StatefulWidget {
  const _CalendarDaySurface({
    required this.day,
    required this.events,
    required this.height,
    required this.width,
    required this.heightPerMinute,
    required this.snapMinutes,
    required this.startHour,
    required this.endHour,
    required this.enabled,
    required this.onOpen,
    required this.onUpdate,
    required this.onAttach,
    required this.onDetach,
    required this.onScroll,
  });
  final DateTime day;
  final List<Event> events;
  final double height;
  final double width;
  final double heightPerMinute;
  final int snapMinutes;
  final int startHour;
  final int endHour;
  final bool enabled;
  final ValueChanged<SlotSelection> onOpen;
  final ValueChanged<SlotSelection> onUpdate;
  final void Function(DateTime, ScrollPosition) onAttach;
  final void Function(DateTime, ScrollPosition) onDetach;
  final void Function(DateTime, ScrollPosition) onScroll;

  @override
  State<_CalendarDaySurface> createState() => _CalendarDaySurfaceState();
}

class _CalendarDaySurfaceState extends State<_CalendarDaySurface> {
  ScrollPosition? _position;
  SlotSelection? _dragSelection;
  double _dragY = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.of(context).position;
    if (_position == position) return;
    _detach();
    _position = position;
    position.addListener(_onScroll);
    widget.onAttach(widget.day, position);
  }

  void _onScroll() => widget.onScroll(widget.day, _position!);

  void _detach() {
    final position = _position;
    if (position == null) return;
    position.removeListener(_onScroll);
    widget.onDetach(widget.day, position);
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  double _localY(Offset global) =>
      (context.findRenderObject() as RenderBox).globalToLocal(global).dy;
  int _snap(double minutes) =>
      (minutes / widget.snapMinutes).round() * widget.snapMinutes;

  /// 点空白槽按当前颗粒度槽位创建（D75）：
  /// 向下对齐所在槽位顶部，时长等于当前颗粒度 `snapMinutes`（如 5min 格默认 5min、
  /// 30min 格默认 30min），若槽内后半段已有事件则收敛到该事件起点，不覆盖已有记录。
  SlotSelection _slot(double y) {
    final minMinute = widget.startHour * 60;
    final maxMinute = widget.endHour * 60;
    final rawMinutes = (minMinute + y / widget.heightPerMinute)
        .clamp(minMinute.toDouble(), (maxMinute - 1).toDouble());
    final slotStart =
        ((rawMinutes / widget.snapMinutes).floor() * widget.snapMinutes).clamp(
          minMinute,
          (maxMinute - widget.snapMinutes).clamp(minMinute, maxMinute),
        );
    var slotEnd = (slotStart + widget.snapMinutes).clamp(
      slotStart + AppConstants.minEventMinutes,
      maxMinute,
    );
    for (final event in widget.events) {
      final eventStart = event.startTime.difference(widget.day).inMinutes;
      if (eventStart > slotStart && eventStart < slotEnd) {
        slotEnd = eventStart;
      }
    }
    final duration = (slotEnd - slotStart).clamp(
      AppConstants.minEventMinutes,
      AppConstants.minutesPerDay - slotStart,
    );
    return SlotSelection(
      startDateTime: widget.day.add(Duration(minutes: slotStart)),
      durationInMinutes: duration,
    );
  }

  void _startMove(Offset global) {
    _dragY = _localY(global);
    _dragSelection = _slot(_dragY);
    widget.onOpen(_dragSelection!);
  }

  void _move(Offset global) {
    final original = _dragSelection;
    if (original == null) return;
    final delta = _snap((_localY(global) - _dragY) / widget.heightPerMinute);
    final startMinute = original.startDateTime.difference(widget.day).inMinutes;
    final start = (startMinute + delta).clamp(
      0,
      AppConstants.minutesPerDay - widget.snapMinutes,
    );
    widget.onUpdate(
      SlotSelection(
        startDateTime: widget.day.add(Duration(minutes: start)),
        durationInMinutes: original.durationInMinutes,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.timelineTokens;
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            left: AppConstants.timeAxisWidth,
            child: CustomPaint(
              painter: GridLinesPainter(
                heightPerMinute: widget.heightPerMinute,
                hourColor: tokens.hourLine,
                halfHourColor: tokens.halfHourLine,
                trackBorderColor: tokens.trackBorder,
                startHour: widget.startHour,
                endHour: widget.endHour,
              ),
            ),
          ),
          Positioned.fill(
            left: AppConstants.timeAxisWidth,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: widget.enabled
                  ? (details) =>
                        widget.onOpen(_slot(_localY(details.globalPosition)))
                  : null,
              onLongPressStart: widget.enabled
                  ? (details) => _startMove(details.globalPosition)
                  : null,
              onLongPressMoveUpdate: widget.enabled
                  ? (details) => _move(details.globalPosition)
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// 选区与内联输入前景层：位于 `cv.DayView` 事件块之上，避免新建选区与已有事件重叠时
/// 被事件块遮挡半截；直接监听 `_paintOffset` 与时间轴纵向滚动严丝合缝同步。
class _SelectionOverlay extends StatefulWidget {
  const _SelectionOverlay({
    required this.day,
    required this.width,
    required this.offset,
    required this.heightPerMinute,
    required this.snapMinutes,
    required this.startHour,
    required this.enabled,
    required this.selection,
    required this.selectionSerial,
    required this.onUpdate,
  });

  final DateTime day;
  final double width;
  final ValueNotifier<double> offset;
  final double heightPerMinute;
  final int snapMinutes;
  final int startHour;
  final bool enabled;
  final SlotSelection selection;
  final int selectionSerial;
  final ValueChanged<SlotSelection> onUpdate;

  @override
  State<_SelectionOverlay> createState() => _SelectionOverlayState();
}

class _SelectionOverlayState extends State<_SelectionOverlay> {
  SlotSelection? _dragSelection;
  double _dragY = 0;

  double _localY(Offset global) => UiScale.screenToLocal(context, global).dy;

  int _snap(double minutes) =>
      (minutes / widget.snapMinutes).round() * widget.snapMinutes;

  void _startMove(Offset global) {
    _dragY = _localY(global);
    _dragSelection = widget.selection;
  }

  void _move(Offset global, {bool? topEdge}) {
    final original = _dragSelection;
    if (original == null) return;
    final delta = _snap((_localY(global) - _dragY) / widget.heightPerMinute);
    final startMinute = original.startDateTime.difference(widget.day).inMinutes;
    final endMinute = startMinute + original.durationInMinutes;
    final start = topEdge == false
        ? startMinute
        : (startMinute + delta).clamp(
            0,
            topEdge == true
                ? endMinute - widget.snapMinutes
                : AppConstants.minutesPerDay - widget.snapMinutes,
          );
    final end = topEdge == null
        ? start + original.durationInMinutes
        : topEdge
        ? endMinute
        : (endMinute + delta).clamp(
            start + widget.snapMinutes,
            AppConstants.minutesPerDay * 2,
          );
    widget.onUpdate(
      SlotSelection(
        startDateTime: widget.day.add(Duration(minutes: start)),
        durationInMinutes: end - start,
      ),
    );
  }

  Widget _resizeHandle(bool top) => Positioned(
    left: 0,
    right: 0,
    top: top ? 0 : null,
    bottom: top ? null : 0,
    height: UiScale.minTouchTargetOf(context),
    child: GestureDetector(
      key: Key(top ? 'inlineResizeTop' : 'inlineResizeBottom'),
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (details) => _startMove(details.globalPosition),
      onVerticalDragUpdate: (details) =>
          _move(details.globalPosition, topEdge: top),
      child: const ColoredBox(color: Color(0x01000000)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final selection = widget.selection;
    final selectionHeight =
        selection.durationInMinutes * widget.heightPerMinute;
    final inlineEditable = selectionHeight >= target;
    final hasHandles =
        selectionHeight >= target * 3 &&
        widget.width - AppConstants.timeAxisWidth >= target * 2;
    final startTop =
        (selection.startDateTime.difference(widget.day).inMinutes -
            widget.startHour * 60) *
        widget.heightPerMinute;

    return AnimatedBuilder(
      animation: widget.offset,
      builder: (context, child) => Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          Positioned(
            left: AppConstants.timeAxisWidth,
            right: AppConstants.blockGap,
            top: startTop - widget.offset.value,
            height: selectionHeight,
            child: child!,
          ),
        ],
      ),
      child: IgnorePointer(
        ignoring: !widget.enabled,
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Positioned.fill(
              top: hasHandles ? target : 0,
              bottom: hasHandles ? target : 0,
              right: hasHandles ? target : 0,
              child: InlineInputCard(
                key: ValueKey(widget.selectionSerial),
                selection: selection,
                inlineEditable: inlineEditable,
              ),
            ),
            if (hasHandles)
              Positioned(
                right: 0,
                top: target,
                bottom: target,
                width: target,
                child: GestureDetector(
                  key: const Key('inlineMoveGrip'),
                  behavior: HitTestBehavior.opaque,
                  onLongPressStart: (details) =>
                      _startMove(details.globalPosition),
                  onLongPressMoveUpdate: (details) =>
                      _move(details.globalPosition),
                  child: const Center(
                    child: Icon(Icons.drag_indicator, size: 16),
                  ),
                ),
              ),
            if (hasHandles) _resizeHandle(true),
            if (hasHandles) _resizeHandle(false),
          ],
        ),
      ),
    );
  }
}

class _TimelineForeground extends CustomPainter {
  _TimelineForeground({
    required this.offset,
    required this.heightPerMinute,
    required this.visibleMinutes,
    required this.labels,
    required this.nowLine,
  }) : super(repaint: offset);
  final ValueNotifier<double> offset;
  final double heightPerMinute;
  final int visibleMinutes;
  final TimelineLabelsPainter labels;
  final NowLinePainter nowLine;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(AppConstants.xs, -offset.value);
    labels.paint(
      canvas,
      Size(
        AppConstants.timeAxisWidth - AppConstants.xs * 2,
        visibleMinutes * heightPerMinute,
      ),
    );
    canvas.translate(AppConstants.timeAxisWidth - AppConstants.xs, 0);
    nowLine.paint(
      canvas,
      Size(
        size.width - AppConstants.timeAxisWidth,
        visibleMinutes * heightPerMinute,
      ),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TimelineForeground oldDelegate) => true;
}
