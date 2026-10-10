import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:infinite_calendar_view/infinite_calendar_view.dart';

/// M0 手感 demo
/// 验的是 Q21 方案一：空白区单指留给滚动，拖选走库自带的长按拖选；
/// 事件拖拽走 D25：单一长按识别器 + onLongPressMoveUpdate。
/// 右上角是实时手势日志，底部是当前缩放/吸附/长按阈值/拖选时长。
void main() => runApp(const DemoApp());

class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '日视图手势 demo',
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
      home: const DemoPage(),
    );
  }
}

class DemoPage extends StatefulWidget {
  const DemoPage({super.key});

  @override
  State<DemoPage> createState() => _DemoPageState();
}

class _DemoPageState extends State<DemoPage> {
  static const _snapSteps = <int>[30, 15, 5];
  static const _longPressSteps = <int>[200, 500];

  final _controller = EventsController();
  final _log = <String>[];
  final _day = DateTime(DateTime.now().year, DateTime.now().month,
      DateTime.now().day);

  int _snapIndex = 0;
  int _longPressIndex = 0;
  double _heightPerMinute = 1.0;
  DateTime? _pointerDownAt;
  SlotSelection? _selection;

  int get _snapMinutes => _snapSteps[_snapIndex];
  int get _longPressMs => _longPressSteps[_longPressIndex];

  @override
  void initState() {
    super.initState();
    _controller.updateCalendarData((data) {
      data.addEvents([
        Event(
          startTime: _day.add(const Duration(hours: 9)),
          endTime: _day.add(const Duration(hours: 10, minutes: 30)),
          title: '晨会',
          color: Colors.indigo,
        ),
        Event(
          startTime: _day.add(const Duration(hours: 10)),
          endTime: _day.add(const Duration(hours: 11)),
          title: '与晨会重叠，看并排',
          color: Colors.teal,
        ),
        Event(
          startTime: _day.add(const Duration(hours: 14)),
          endTime: _day.add(const Duration(hours: 15, minutes: 30)),
          title: '长按我 0.2 秒再拖',
          color: Colors.deepOrange,
        ),
      ]);
    });
  }

  void _addLog(String message) {
    final now = DateTime.now();
    setState(() {
      _log.insert(
        0,
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}.'
        '${now.millisecond.toString().padLeft(3, '0')}  $message',
      );
      if (_log.length > 8) _log.removeLast();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('M0 手感 demo'),
        actions: [
          IconButton(
            tooltip: '切换吸附粒度',
            onPressed: () => setState(
                () => _snapIndex = (_snapIndex + 1) % _snapSteps.length),
            icon: const Icon(Icons.grid_on),
          ),
          IconButton(
            tooltip: '切换长按阈值 200ms / 500ms',
            onPressed: () => setState(
                () => _longPressIndex = (_longPressIndex + 1) % _longPressSteps.length),
            icon: const Icon(Icons.timer),
          ),
        ],
      ),
      body: Stack(
        children: [
          Listener(
            onPointerDown: (_) => _pointerDownAt = DateTime.now(),
            child: Column(
              children: [
                Expanded(
                  child: EventsPlanner(
                    controller: _controller,
                    initialDate: _day,
                    daysShowed: 1,
                    heightPerMinute: _heightPerMinute,
                    daySeparationWidth: 0,
                    pinchToZoomParam: PinchToZoomParameters(
                      pinchToZoom: true,
                      onZoomChange: (value) {
                        if ((value - _heightPerMinute).abs() > 0.05) {
                          setState(() => _heightPerMinute = value);
                        }
                      },
                    ),
                    dayParam: DayParam(
                      onSlotMinutesRound: _snapMinutes,
                      onSlotTap: (column, exact, round) {
                        final latency = _pointerDownAt == null
                            ? 0
                            : DateTime.now()
                                .difference(_pointerDownAt!)
                                .inMilliseconds;
                        _addLog('库 onSlotTap 延迟 ${latency}ms → $round');
                      },
                      dayEventBuilder: (event, height, width, hpm) =>
                          _EventBlock(
                        event: event,
                        height: height,
                        width: width,
                        heightPerMinute: hpm,
                        longPressDuration: Duration(milliseconds: _longPressMs),
                        snapMinutes: _snapMinutes,
                        controller: _controller,
                        onLog: _addLog,
                      ),
                      slotSelectionParam: SlotSelectionParam(
                        enableLongPressSlotSelection: true,
                        slotSelectionDefaultDurationInMinutes:
                            (column, date) => _snapMinutes * 2,
                        onSlotSelectionChange: (slot) {
                          if (slot?.durationInMinutes !=
                              _selection?.durationInMinutes) {
                            setState(() => _selection = slot);
                          }
                          if (slot == null) _addLog('拖选已取消/已消费');
                        },
                      ),
                    ),
                  ),
                ),
                _StatusBar(
                  heightPerMinute: _heightPerMinute,
                  snapMinutes: _snapMinutes,
                  longPressMs: _longPressMs,
                  selection: _selection,
                ),
              ],
            ),
          ),
          Positioned(top: 8, right: 8, child: _LogPanel(log: _log)),
        ],
      ),
    );
  }
}

DateTime _snapTo(DateTime value, int snapMinutes) {
  final dayStart = DateTime(value.year, value.month, value.day);
  final offset = value.difference(dayStart).inMinutes;
  final snapped = (offset / snapMinutes).round() * snapMinutes;
  return dayStart.add(Duration(minutes: snapped.clamp(0, 1440)));
}

String _hm(DateTime value) =>
    '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

/// 事件块：只用一个长按识别器，跟随走它的 move 回调（D25 实测结论）
class _EventBlock extends StatefulWidget {
  const _EventBlock({
    required this.event,
    required this.height,
    required this.width,
    required this.heightPerMinute,
    required this.longPressDuration,
    required this.snapMinutes,
    required this.controller,
    required this.onLog,
  });

  final Event event;
  final double height;
  final double width;
  final double heightPerMinute;
  final Duration longPressDuration;
  final int snapMinutes;
  final EventsController controller;
  final void Function(String) onLog;

  @override
  State<_EventBlock> createState() => _EventBlockState();
}

class _EventBlockState extends State<_EventBlock> {
  double _dragDy = 0;
  bool _dragging = false;
  DateTime? _lastLoggedPreview;

  DateTime _previewStart() {
    final shift = Duration(minutes: (_dragDy / widget.heightPerMinute).round());
    return _snapTo(widget.event.startTime.add(shift), widget.snapMinutes);
  }

  void _commit() {
    final shift = Duration(minutes: (_dragDy / widget.heightPerMinute).round());
    final newStart = _snapTo(widget.event.startTime.add(shift), widget.snapMinutes);
    final duration = widget.event.endTime == null
        ? const Duration(minutes: 30)
        : widget.event.endTime!.difference(widget.event.startTime);
    widget.controller.updateCalendarData(
      (data) => data.moveEvent(widget.event, newStart, newStart.add(duration)),
    );
    widget.onLog('松手 → ${_hm(newStart)} 起（位移 ${shift.inMinutes} 分钟，'
        '吸附 ${widget.snapMinutes}min 格）');
  }

  @override
  Widget build(BuildContext context) {
    final preview = _dragging ? _previewStart() : widget.event.startTime;

    return Transform.translate(
      offset: Offset(0, _dragging ? _dragDy : 0),
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: <Type, GestureRecognizerFactory>{
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () =>
                LongPressGestureRecognizer(duration: widget.longPressDuration),
            (instance) => instance
              ..onLongPressStart = (details) {
                setState(() {
                  _dragging = true;
                  _dragDy = 0;
                  _lastLoggedPreview = null;
                });
                widget.onLog('长按 ${widget.longPressDuration.inMilliseconds}ms '
                    '达成，开始拖 global=${details.globalPosition}');
              }
              ..onLongPressMoveUpdate = (details) {
                setState(() => _dragDy = details.offsetFromOrigin.dy);
                final snapped = _previewStart();
                if (snapped != _lastLoggedPreview) {
                  _lastLoggedPreview = snapped;
                  widget.onLog('跟随 → 预览 ${_hm(snapped)} '
                      '(dy=${details.offsetFromOrigin.dy.round()}px)');
                }
              }
              ..onLongPressEnd = (_) {
                _commit();
                setState(() {
                  _dragging = false;
                  _dragDy = 0;
                });
              },
          ),
        },
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: widget.event.color,
            borderRadius: BorderRadius.circular(8),
            boxShadow: _dragging
                ? [const BoxShadow(blurRadius: 12, color: Colors.black26)]
                : null,
          ),
          child: SizedBox(
            height: widget.height,
            width: widget.width,
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.event.title ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                      Text(
                        _dragging || widget.event.endTime == null
                            ? '${_hm(preview)} …'
                            : '${_hm(widget.event.startTime)} → '
                                '${_hm(widget.event.endTime!)}',
                        maxLines: 1,
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                if (widget.height > 36)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 12,
                    child: _ResizeHandle(
                      heightPerMinute: widget.heightPerMinute,
                      snapMinutes: widget.snapMinutes,
                      event: widget.event,
                      controller: widget.controller,
                      onLog: widget.onLog,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 下边缘 12dp 拉伸热区：独立的 pan 识别器，落在长按热区之外，不与之竞争
class _ResizeHandle extends StatefulWidget {
  const _ResizeHandle({
    required this.heightPerMinute,
    required this.snapMinutes,
    required this.event,
    required this.controller,
    required this.onLog,
  });

  final double heightPerMinute;
  final int snapMinutes;
  final Event event;
  final EventsController controller;
  final void Function(String) onLog;

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
  double _dy = 0;

  void _commit() {
    final start = widget.event.startTime;
    final end = widget.event.endTime ?? start.add(const Duration(minutes: 30));
    final shift = Duration(minutes: (_dy / widget.heightPerMinute).round());
    final newEnd = _snapTo(end.add(shift), widget.snapMinutes);
    if (newEnd.difference(start).inMinutes < 5) return;
    widget.controller.updateCalendarData(
      (data) => data.updateEvent(
        oldEvent: widget.event,
        newEvent: widget.event.copyWith(endTime: newEnd),
      ),
    );
    widget.onLog('拉伸 → 时长 ${newEnd.difference(start).inMinutes} 分钟');
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragUpdate: (details) => setState(() => _dy += details.delta.dy),
      onVerticalDragEnd: (_) {
        _commit();
        setState(() => _dy = 0);
      },
      child: const SizedBox(
        height: 12,
        child: Icon(Icons.drag_indicator, size: 14, color: Colors.white70),
      ),
    );
  }
}

class _LogPanel extends StatelessWidget {
  const _LogPanel({required this.log});

  final List<String> log;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IgnorePointer(
      child: Container(
        width: 250,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: theme.colorScheme.inverseSurface.withValues(alpha: 0.82),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('手势日志',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.inversePrimary)),
            for (final line in log)
              Text(line,
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: theme.colorScheme.onInverseSurface)),
          ],
        ),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({
    required this.heightPerMinute,
    required this.snapMinutes,
    required this.longPressMs,
    required this.selection,
  });

  final double heightPerMinute;
  final int snapMinutes;
  final int longPressMs;
  final SlotSelection? selection;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Text(
          '缩放 ${heightPerMinute.toStringAsFixed(2)} px/分钟（双指改）  '
          '吸附 $snapMinutes min  长按 $longPressMs ms  '
          '拖选 ${selection == null ? '无' : '${selection!.durationInMinutes} min'}\n'
          '单指在空白区滑 = 滚时间轴；空白区按住再滑 = 库的拖选；'
          '事件上按住 0.2s 再拖 = 自研拖拽；块底部 12dp = 改时长',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    );
  }
}
