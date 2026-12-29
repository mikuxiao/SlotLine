import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/app_constants.dart';
import '../core/utils/snap_time.dart';
import '../core/utils/time_utils.dart';
import '../data/models/event_model.dart';
import 'event_axis_provider.dart';
import 'events_provider.dart';
import 'providers.dart';

/// 拖拽状态机（§12.1）：主体移动＋上下边缘拉伸＋跨日悬停（§8.4）。
/// 跨日悬停＝moving 的子状态（[DragState.hoverSide] 非空），不另开枚举值：
/// 吸附、浮层、落库全程仍按 moving 走。
enum DragMode { idle, moving, resizingTop, resizingBottom }

enum CrossDaySide { left, right }

enum EdgeScrollSide { top, bottom }

class DragState {
  const DragState({
    this.mode = DragMode.idle,
    this.event,
    this.currentStart,
    this.currentEnd,
    this.rect = Rect.zero,
    this.grabOffsetY = 0,
    this.settleRect,
    this.settled = false,
    this.dayShift = 0,
    this.hoverSide,
    this.edgeScrollSide,
    this.lastFinishedEvent,
    this.lastFinishedMode,
    this.finishSerial = 0,
  });

  final DragMode mode;
  final Event? event;

  /// 吸附后的目标时间（气泡显示与落库都用它，浮块本身跟手不吸附）
  final DateTime? currentStart;
  final DateTime? currentEnd;

  /// 浮块的屏幕矩形；DragOverlay 直接按它定位
  final Rect rect;

  /// 触点距块顶的距离，保证起拖瞬间不跳手
  final double grabOffsetY;

  /// 松手后的吸附落点：浮层在 [snapSettleDuration] 内滑到这里再消失（§8.5）
  final Rect? settleRect;

  /// 已松手、只剩落位动画。手指已离开＝滚动锁与「我正在拖」都应解除。
  final bool settled;

  /// 经跨日热区累计切了几天（负＝往前）；0＝仍在原日
  final int dayShift;

  /// 手指正停在哪侧跨日热区（null＝不在热区）
  final CrossDaySide? hoverSide;

  /// 拖拽进入时间轴上下边缘自动滚动热区方向（null＝未触发边缘滚动）
  final EdgeScrollSide? edgeScrollSide;

  /// 最近一次结束的拖拽/长按所涉及的日程与模式（供破局 B 在松手后亮出上下拉伸拖手）
  final Event? lastFinishedEvent;
  final DragMode? lastFinishedMode;
  final int finishSerial;

  bool get isDragging => mode != DragMode.idle && !settled;

  /// 跨日热区只给整块移动：拉伸改的是单侧时间，跨日没有意义
  bool get zonesVisible => mode == DragMode.moving && !settled;

  bool get isActive => mode != DragMode.idle;

  bool get isSettling => settled;

  bool get isResizing =>
      mode == DragMode.resizingTop || mode == DragMode.resizingBottom;

  bool isSourceOf(String id) => isActive && event?.id == id;
}

class DragNotifier extends AutoDisposeNotifier<DragState> {
  double _hourHeight = 0;
  double _originTop = 0;
  double _originBottom = 0;
  double _grabOffsetY = 0;
  double _pointerStartY = 0;
  int _snapMinutes = AppConstants.fixedSnapMinutes;
  Duration _duration = Duration.zero;
  DateTime _origStart = DateTime(2000);
  DateTime _origEnd = DateTime(2000);
  DateTime _dayStart = DateTime(2000);

  /// 本次拖拽由三点手柄发起。同一个手指还会喂着块上的长按识别器，
  /// 位移一出长按死区它就回调 onLongPressCancel——那时不能把握把的拖拽抹掉（D53）。
  bool _gripOwned = false;
  bool _disableAnimations = false;

  Timer? _settleTimer;

  int _dayShift = 0;
  CrossDaySide? _hoverSide;
  Timer? _hoverTimer;
  double _lastPointerY = 0;
  double _scrollDelta = 0;
  EdgeScrollSide? _edgeScrollSide;
  int _finishSerial = 0;

  @override
  DragState build() {
    ref.onDispose(() {
      _settleTimer?.cancel();
      _hoverTimer?.cancel();
    });
    return const DragState();
  }

  DateTime get _targetDay =>
      DateTime(_dayStart.year, _dayStart.month, _dayStart.day + _dayShift);

  /// 目标日还能落下的最后一格开始时间＝24:00 − 一个粒度
  DateTime get _lastSlotOfTargetDay => _targetDay.add(
    Duration(minutes: AppConstants.minutesPerDay - _snapMinutes),
  );

  /// 原开始时间平移到目标日（按日历日加，不按 24h 加，避开夏令时）
  DateTime get _shiftedOrigStart => DateTime(
    _origStart.year,
    _origStart.month,
    _origStart.day + _dayShift,
    _origStart.hour,
    _origStart.minute,
  );

  /// 像素 / 分钟换算（`_hourHeight` 由块层按实测 heightPerMinute 传入）
  double _minutesToPx(int minutes) => minutes / 60 * _hourHeight;

  /// `onLongPressStart` 回调即代表 200ms 达成，直接进 moving（§十：禁止再叠定时器）
  void start({
    required Event event,
    required Rect blockRect,
    required double pointerY,
    required double hourHeight,
    required int snapMinutes,
    required DateTime day,
    bool grip = false,
    bool disableAnimations = false,
  }) {
    // 握把起拖后长按定时器才到点：保持原抓取几何，否则浮块会跳手
    if (_gripOwned && state.isDragging && state.event?.id == event.id) return;
    _begin(
      mode: DragMode.moving,
      event: event,
      blockRect: blockRect,
      pointerY: pointerY,
      hourHeight: hourHeight,
      snapMinutes: snapMinutes,
      day: day,
    );
    _gripOwned = grip;
    _disableAnimations = disableAnimations;
  }

  /// 边缘拉伸（T11）：上下 12dp 热区各自起拖，与移动共用同一套吸附／落库／撤销。
  void startResize({
    required Event event,
    required Rect blockRect,
    required double pointerY,
    required double hourHeight,
    required int snapMinutes,
    required DateTime day,
    required bool topEdge,
    bool disableAnimations = false,
  }) {
    _begin(
      mode: topEdge ? DragMode.resizingTop : DragMode.resizingBottom,
      event: event,
      blockRect: blockRect,
      pointerY: pointerY,
      hourHeight: hourHeight,
      snapMinutes: snapMinutes,
      day: day,
    );
    _gripOwned = false;
    _disableAnimations = disableAnimations;
  }

  void _begin({
    required DragMode mode,
    required Event event,
    required Rect blockRect,
    required double pointerY,
    required double hourHeight,
    required int snapMinutes,
    required DateTime day,
  }) {
    _settleTimer?.cancel();
    _settleTimer = null;
    _stopHover();
    _dayShift = 0;
    _lastPointerY = pointerY;
    _scrollDelta = 0;
    _edgeScrollSide = null;
    _hourHeight = hourHeight;
    _originTop = blockRect.top;
    _originBottom = blockRect.bottom;
    _grabOffsetY = pointerY - blockRect.top;
    _pointerStartY = pointerY;
    _snapMinutes = snapMinutes;
    _duration = event.duration;
    _origStart = event.startTime;
    _origEnd = event.endTime;
    _dayStart = TimeUtils.dayStartOf(day);
    state = DragState(
      mode: mode,
      event: event,
      currentStart: event.startTime,
      currentEnd: event.endTime,
      rect: blockRect,
      grabOffsetY: _grabOffsetY,
    );
  }

  void moveTo(double pointerY) {
    final current = state;
    if (current.event == null || _hourHeight <= 0 || current.settled) return;
    _lastPointerY = pointerY;
    switch (current.mode) {
      case DragMode.idle:
        return;
      case DragMode.moving:
        _moveBody(current, pointerY);
      case DragMode.resizingTop:
        _resizeTop(current, pointerY);
      case DragMode.resizingBottom:
        _resizeBottom(current, pointerY);
    }
  }

  /// 页面级指针入口（子树 dp）：块在换日时会被卸载、识别器随之失联，
  /// 跟手与跨日热区判定都靠这一条续上。热区进出只在这里判，热区组件只负责画。
  void trackPointer(Offset pointer, double viewWidth, {double? zoneWidth}) {
    if (!state.isDragging) return;
    moveTo(pointer.dy);
    if (!state.zonesVisible) return;
    final zone = zoneWidth ?? AppConstants.crossDayZoneWidth;
    hover(
      pointer.dx < zone
          ? CrossDaySide.left
          : pointer.dx > viewWidth - zone
          ? CrossDaySide.right
          : null,
    );
  }

  /// 手指进出跨日热区（§8.4／§11.5）：进同侧热区开 300ms 周期计时，
  /// 每到点切 ±1 天、不设上限；离开热区取消计时、回普通 moving。
  void hover(CrossDaySide? side) {
    if (!state.zonesVisible || side == _hoverSide) return;
    _stopHover();
    _hoverSide = side;
    if (side != null) {
      _hoverTimer = Timer.periodic(
        AppConstants.crossDayHoverDuration,
        (_) => _flipDay(side),
      );
    }
    _moveBody(state, _lastPointerY);
  }

  void _flipDay(CrossDaySide side) {
    if (!state.zonesVisible) {
      _stopHover();
      return;
    }
    _dayShift += side == CrossDaySide.right ? 1 : -1;
    // 时间轴跟着换日（唯一日期真值源），纵向位置由 CalendarBody 在拖拽中保持
    ref.read(currentDateProvider.notifier).state = _targetDay;
    _moveBody(state, _lastPointerY);
  }

  void _stopHover() {
    _hoverTimer?.cancel();
    _hoverTimer = null;
    _hoverSide = null;
  }

  /// 累加边缘自动滚动引起的时间轴位移（向上滚动为负，向下滚动为正），并按当前触点重算目标时间。
  void applyScrollDelta(double deltaPx, {EdgeScrollSide? edgeSide}) {
    if (!state.isDragging) return;
    _scrollDelta += deltaPx;
    _edgeScrollSide = edgeSide;
    moveTo(_lastPointerY);
  }

  /// 更新当前边缘自动滚动方向提示，仅在方向变更时触发状态重算。
  void setEdgeScrollSide(EdgeScrollSide? side) {
    if (!state.isDragging || _edgeScrollSide == side) return;
    _edgeScrollSide = side;
    moveTo(_lastPointerY);
  }

  void _moveBody(DragState current, double pointerY) {
    final event = current.event!;
    final top = _originTop + (pointerY - _pointerStartY);
    final contentDelta = (pointerY - _pointerStartY) + _scrollDelta;
    final deltaMinutes = (contentDelta / _hourHeight * 60).round();
    final start = clampSnap(
      _shiftedOrigStart.add(Duration(minutes: deltaMinutes)),
      _targetDay,
      // §8.6：开始时间不越 24:00＝钳到「当天最后一格」；结束时间越过 24:00 允许，自动进位次日期
      _lastSlotOfTargetDay,
      _snapMinutes,
    );
    state = DragState(
      mode: DragMode.moving,
      event: event,
      currentStart: start,
      currentEnd: start.add(_duration),
      rect: Rect.fromLTWH(
        current.rect.left,
        top,
        current.rect.width,
        current.rect.height,
      ),
      grabOffsetY: _grabOffsetY,
      dayShift: _dayShift,
      hoverSide: _hoverSide,
      edgeScrollSide: _edgeScrollSide,
    );
  }

  /// 顶边：结束时间钉住，只动开始（§11.3）。吸附后若越过「结束 − 5min」，
  /// 落到不超过它的最后一个吸附格——固定 30min 档时最小时长实际＝一个粒度。
  void _resizeTop(DragState current, double pointerY) {
    final event = current.event!;
    final delta = pointerY - _pointerStartY;
    final contentDelta = delta + _scrollDelta;
    final scrolledOriginTop = _originTop - _scrollDelta;
    final scrolledOriginBottom = _originBottom - _scrollDelta;
    var start = snapTime(
      _origStart.add(Duration(minutes: (contentDelta / _hourHeight * 60).round())),
      _snapMinutes,
    );
    final maxStart = _origEnd.subtract(
      const Duration(minutes: AppConstants.minEventMinutes),
    );
    if (start.isAfter(maxStart)) start = _floorSnap(maxStart, _snapMinutes);
    if (start.isBefore(_dayStart)) start = _dayStart;

    // 浮层跟手；只有越过钳制边界时才改用吸附后的时间画（否则气泡与块边会打架）
    final rawTop = _originTop + delta;
    final minTop =
        scrolledOriginTop -
        _minutesToPx(_origStart.difference(_dayStart).inMinutes);
    final maxTop =
        scrolledOriginTop +
        _minutesToPx(
          _origEnd.difference(_origStart).inMinutes -
              AppConstants.minEventMinutes,
        );
    final top = rawTop > maxTop
        ? scrolledOriginTop + _minutesToPx(start.difference(_origStart).inMinutes)
        : rawTop.clamp(minTop, maxTop);

    state = DragState(
      mode: DragMode.resizingTop,
      event: event,
      currentStart: start,
      currentEnd: _origEnd,
      rect: Rect.fromLTRB(
        current.rect.left,
        top,
        current.rect.right,
        scrolledOriginBottom,
      ),
      grabOffsetY: _grabOffsetY,
      edgeScrollSide: _edgeScrollSide,
    );
  }

  /// 底边：开始时间钉住，只动结束；结束越过 24:00 允许（§8.6）。
  void _resizeBottom(DragState current, double pointerY) {
    final event = current.event!;
    final delta = pointerY - _pointerStartY;
    final contentDelta = delta + _scrollDelta;
    final scrolledOriginTop = _originTop - _scrollDelta;
    var end = snapTime(
      _origEnd.add(Duration(minutes: (contentDelta / _hourHeight * 60).round())),
      _snapMinutes,
    );
    final minEnd = _origStart.add(
      const Duration(minutes: AppConstants.minEventMinutes),
    );
    if (end.isBefore(minEnd)) end = _ceilSnap(minEnd, _snapMinutes);

    // 浮层跟手；越到最小时长以内时改用吸附后的时间画（气泡与块边保持一致）
    final rawBottom = _originBottom + delta;
    final minBottom =
        scrolledOriginTop + _minutesToPx(AppConstants.minEventMinutes);
    final bottom = rawBottom < minBottom
        ? scrolledOriginTop + _minutesToPx(end.difference(_origStart).inMinutes)
        : rawBottom;

    state = DragState(
      mode: DragMode.resizingBottom,
      event: event,
      currentStart: _origStart,
      currentEnd: end,
      rect: Rect.fromLTRB(
        current.rect.left,
        scrolledOriginTop,
        current.rect.right,
        bottom,
      ),
      grabOffsetY: _grabOffsetY,
      edgeScrollSide: _edgeScrollSide,
    );
  }

  /// 松手时序（§11.6）：先写库 → 成功才入撤销栈 → 再弹 Snackbar。
  /// 落库与 150ms 吸附动画并行：动画纯视觉，不等 IO（§8.5）。
  Future<void> finish() async {
    final current = state;
    final event = current.event;
    final start = current.currentStart;
    final end = current.currentEnd;
    _gripOwned = false;
    _stopHover();
    if (!current.isDragging || event == null || start == null || end == null) {
      return;
    }
    if (start == event.startTime && end == event.endTime) {
      _scrollDelta = 0;
      _edgeScrollSide = null;
      state = DragState(
        lastFinishedEvent: event,
        lastFinishedMode: current.mode,
        finishSerial: ++_finishSerial,
      );
      return;
    }

    // 先挂落位动画，再落库：动画不能等数据库流回来才开始
    final settleTarget = _settleTarget(current, start, end);
    final updatedEvent = event.copyWith(startTime: start, endTime: end);
    state = DragState(
      mode: current.mode,
      event: event,
      currentStart: start,
      currentEnd: end,
      rect: current.rect,
      grabOffsetY: current.grabOffsetY,
      settleRect: settleTarget,
      settled: true,
      dayShift: current.dayShift,
      lastFinishedEvent: updatedEvent,
      lastFinishedMode: current.mode,
      finishSerial: ++_finishSerial,
    );
    _settleTimer?.cancel();
    if (_disableAnimations) {
      state = const DragState();
    } else {
      _settleTimer = Timer(AppConstants.snapSettleDuration, () {
        _settleTimer = null;
        if (state.isSettling) state = const DragState();
      });
    }

    final repository = ref.read(eventRepositoryProvider);
    final eventAxis = ref.read(eventAxisProvider.notifier);
    final undoStack = ref.read(undoStackProvider.notifier);
    final bus = ref.read(uiEventBusProvider);
    _scrollDelta = 0;
    _edgeScrollSide = null;
    await repository.reschedule(event.id, start, end);
    eventAxis.registerExplicitTimedEvent(
      event.id,
      end.difference(start).inMinutes,
    );
    undoStack.push(
      UndoAction(
        before: event,
        after: event.copyWith(startTime: start, endTime: end),
      ),
    );
    bus.emit(
      ShowSnackEvent(
        message: current.mode == DragMode.moving
            ? '已移到 ${current.dayShift == 0 ? '' : '${TimeUtils.monthDay(start)} '}'
                  '${TimeUtils.hhmm(start)}'
            : '已改为 ${TimeUtils.hhmm(start)} – ${TimeUtils.hhmm(end)}',
        canUndo: true,
      ),
    );
  }

  /// 松手后浮层该滑到的矩形：按吸附后的时间反算像素，并补偿拖拽期间累计的自动滚动偏移。
  /// 跨日后纵向滚动不变（同一时刻＝同一 y），故以平移到目标日的原开始时间为零点。
  Rect _settleTarget(DragState current, DateTime start, DateTime end) {
    final pxPerMinute = _hourHeight / 60;
    final origin = _shiftedOrigStart;
    final scrolledOriginTop = _originTop - _scrollDelta;
    final scrolledOriginBottom = _originBottom - _scrollDelta;
    double topOf(DateTime t) =>
        scrolledOriginTop + t.difference(origin).inMinutes * pxPerMinute;
    double bottomOf(DateTime t) =>
        scrolledOriginBottom + t.difference(_origEnd).inMinutes * pxPerMinute;

    return switch (current.mode) {
      DragMode.moving => Rect.fromLTRB(
        current.rect.left,
        topOf(start),
        current.rect.right,
        topOf(start) + current.rect.height,
      ),
      DragMode.resizingTop => Rect.fromLTRB(
        current.rect.left,
        topOf(start),
        current.rect.right,
        scrolledOriginBottom,
      ),
      DragMode.resizingBottom => Rect.fromLTRB(
        current.rect.left,
        scrolledOriginTop,
        current.rect.right,
        bottomOf(end),
      ),
      DragMode.idle => current.rect,
    };
  }

  /// 手势被系统打断＝丢弃不写库（§12.2）
  void cancel() {
    _settleTimer?.cancel();
    _settleTimer = null;
    _gripOwned = false;
    _scrollDelta = 0;
    _edgeScrollSide = null;
    _stopHover();
    state = const DragState();
  }

  /// 长按识别器的取消信号：握把正在拖同一块＝与它无关，忽略。
  void cancelFromLongPress() {
    if (_gripOwned) return;
    cancel();
  }

  /// 向下取整到吸附格：钳制上限不能因四舍五入越界
  static DateTime _floorSnap(DateTime t, int snap) {
    final dayStart = TimeUtils.dayStartOf(t);
    final minutes = t.difference(dayStart).inMinutes;
    return dayStart.add(Duration(minutes: minutes ~/ snap * snap));
  }

  /// 向上取整到吸附格：最小时长不能被四舍五入吃掉
  static DateTime _ceilSnap(DateTime t, int snap) {
    final dayStart = TimeUtils.dayStartOf(t);
    final minutes = t.difference(dayStart).inMinutes;
    final up = (minutes + snap - 1) ~/ snap * snap;
    return dayStart.add(Duration(minutes: up));
  }
}

final dragStateProvider = NotifierProvider.autoDispose<DragNotifier, DragState>(
  DragNotifier.new,
);

/// 根据触点纵向坐标与时间轴视口边界，计算边缘自动滚动方向与速度（dp/s）。
({EdgeScrollSide side, double velocity})? computeEdgeAutoScroll({
  required double pointerY,
  required Rect viewport,
  required bool canScrollUp,
  required bool canScrollDown,
}) {
  if (viewport.height <= 0) return null;
  final zone = math.min(
    AppConstants.dragAutoScrollZone,
    viewport.height * 0.15,
  );
  if (zone <= 0) return null;
  if (pointerY < viewport.top + zone && canScrollUp) {
    final ratio = ((viewport.top + zone - pointerY) / zone).clamp(0.0, 1.0);
    final speed =
        AppConstants.dragAutoScrollMinSpeed +
        (AppConstants.dragAutoScrollMaxSpeed -
                AppConstants.dragAutoScrollMinSpeed) *
            ratio *
            ratio;
    return (side: EdgeScrollSide.top, velocity: -speed);
  }
  if (pointerY > viewport.bottom - zone && canScrollDown) {
    final ratio = ((pointerY - (viewport.bottom - zone)) / zone).clamp(
      0.0,
      1.0,
    );
    final speed =
        AppConstants.dragAutoScrollMinSpeed +
        (AppConstants.dragAutoScrollMaxSpeed -
                AppConstants.dragAutoScrollMinSpeed) *
            ratio *
            ratio;
    return (side: EdgeScrollSide.bottom, velocity: speed);
  }
  return null;
}
