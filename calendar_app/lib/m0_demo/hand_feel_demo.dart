import 'package:calendar_view/calendar_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Standalone calendar_view 2.0.0 probe. Selection, moving, resizing and
/// two-finger zoom are demo gestures, not built-in calendar_view features.
void main() => runApp(const DemoApp());

class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '日视图手势 demo',
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
    home: const DemoPage(),
  );
}

class DemoPage extends StatefulWidget {
  const DemoPage({super.key});

  @override
  State<DemoPage> createState() => _DemoPageState();
}

class _DemoPageState extends State<DemoPage> {
  static const _snapSteps = [30, 15, 5];
  static const _holdSteps = [200, 500];
  final _controller = EventController<String>();
  final _viewKey = GlobalKey<DayViewState<String>>();
  final _log = <String>[];
  final _pointers = <int, Offset>{};
  late final DateTime _today;
  int _snapIndex = 0;
  int _holdIndex = 0;
  double _heightPerMinute = 1;
  double? _pinchSpan;
  double? _pinchPreview;
  DateTimeRange? _selection;

  int get _snapMinutes => _snapSteps[_snapIndex];
  int get _holdMs => _holdSteps[_holdIndex];
  bool get _pinching => _pinchSpan != null;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _today = DateTime(now.year, now.month, now.day);
    _controller.addAll([
      _event('meeting', '晨会', 540, 630, Colors.indigo),
      _event('overlap', '与晨会重叠，看并排', 600, 660, Colors.teal),
      _event('move', '按当前阈值长按再拖', 840, 930, Colors.deepOrange),
    ]);
  }

  CalendarEventData<String> _event(
    String id,
    String title,
    int start,
    int end,
    Color color,
  ) => CalendarEventData<String>(
    event: id,
    date: _today,
    title: title,
    startTime: _today.add(Duration(minutes: start)),
    endTime: _today.add(Duration(minutes: end)),
    color: color,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _addLog(String message) {
    if (!mounted) return;
    setState(() {
      _log.insert(0, message);
      if (_log.length > 6) _log.removeLast();
    });
  }

  void _zoom(double value) {
    final next = value.clamp(0.5, 3.0);
    if ((next - _heightPerMinute).abs() < 0.001) return;
    final scroll = _viewKey.currentState?.scrollController;
    final minute = scroll != null && scroll.positions.length == 1
        ? scroll.offset / _heightPerMinute
        : 0.0;
    setState(() {
      _heightPerMinute = next;
      _selection = null;
    });
    // DayView rebuilds its internal page when heightPerMinute changes. Restore
    // the top visible minute after that page attaches to the public controller.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = _viewKey.currentState?.scrollController;
      if (current != null && current.positions.length == 1) {
        current.jumpTo(
          (minute * next).clamp(
            current.position.minScrollExtent,
            current.position.maxScrollExtent,
          ),
        );
      }
    });
    _addLog('自研缩放 → ${next.toStringAsFixed(2)} px/分钟');
  }

  void _pointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.position;
    if (_pointers.length == 2 && !_pinching) {
      final points = _pointers.values.toList();
      setState(() {
        _pinchSpan = (points[0] - points[1]).distance.clamp(1, double.infinity);
        _pinchPreview = _heightPerMinute;
        _selection = null;
      });
    }
  }

  void _pointerMove(PointerMoveEvent event) {
    _pointers[event.pointer] = event.position;
    if (_pinching && _pointers.length == 2) {
      final points = _pointers.values.toList();
      setState(
        () => _pinchPreview =
            (_heightPerMinute * (points[0] - points[1]).distance / _pinchSpan!)
                .clamp(0.5, 3.0),
      );
    }
  }

  void _pointerEnd(PointerEvent event, {bool cancelled = false}) {
    _pointers.remove(event.pointer);
    if (cancelled) _pinchPreview = null;
    if (_pointers.isEmpty && _pinching) {
      final value = _pinchPreview;
      setState(() {
        _pinchSpan = null;
        _pinchPreview = null;
      });
      // Apply on release: do not replace the page under active pointers.
      if (value != null) _zoom(value);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('M0 手感 demo'),
      actions: [
        IconButton(
          tooltip: '切换吸附粒度',
          onPressed: () => setState(() {
            _snapIndex = (_snapIndex + 1) % _snapSteps.length;
            _selection = null;
          }),
          icon: const Icon(Icons.grid_on),
        ),
        IconButton(
          tooltip: '切换长按阈值 200ms / 500ms',
          onPressed: () =>
              setState(() => _holdIndex = (_holdIndex + 1) % _holdSteps.length),
          icon: const Icon(Icons.timer),
        ),
      ],
    ),
    body: Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              Listener(
                onPointerDown: _pointerDown,
                onPointerMove: _pointerMove,
                onPointerUp: _pointerEnd,
                onPointerCancel: (event) => _pointerEnd(event, cancelled: true),
                child: DayView<String>(
                  key: _viewKey,
                  controller: _controller,
                  initialDay: _today,
                  heightPerMinute: _heightPerMinute,
                  timeLineWidth: 52,
                  verticalLineOffset: 0,
                  keepScrollOffset: false,
                  startDuration: const Duration(hours: 8),
                  liveTimeIndicatorSettings: LiveTimeIndicatorSettings.none(),
                  scrollPhysics: _pinching
                      ? const NeverScrollableScrollPhysics()
                      : const ClampingScrollPhysics(),
                  pageViewPhysics: _pinching
                      ? const NeverScrollableScrollPhysics()
                      : const ClampingScrollPhysics(),
                  onPageChange: (date, _) {
                    setState(() => _selection = null);
                    _addLog('库切日 → ${date.month}/${date.day}');
                  },
                  dayTitleBuilder: (date) => Row(
                    children: [
                      IconButton(
                        tooltip: '前一天',
                        onPressed: () => _viewKey.currentState!.jumpToDate(
                          DateTime(date.year, date.month, date.day - 1),
                        ),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Expanded(
                        child: Text(
                          '${date.year}-${date.month}-${date.day}',
                          textAlign: TextAlign.center,
                        ),
                      ),
                      IconButton(
                        tooltip: '后一天',
                        onPressed: () => _viewKey.currentState!.jumpToDate(
                          DateTime(date.year, date.month, date.day + 1),
                        ),
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                  eventArranger: const SideEventArranger<String>(),
                  eventTileBuilder: (date, events, bounds, start, end) =>
                      _EventBlock(
                        key: ValueKey(events.single.event),
                        event: events.single,
                        heightPerMinute: _heightPerMinute,
                        holdMs: _holdMs,
                        snapMinutes: _snapMinutes,
                        enabled: !_pinching,
                        controller: _controller,
                        onLog: _addLog,
                      ),
                  dayDetectorBuilder:
                      ({
                        required date,
                        required height,
                        required width,
                        required heightPerMinute,
                        required minuteSlotSize,
                      }) => _SelectionSurface(
                        key: ValueKey(date),
                        date: date,
                        height: height,
                        width: width,
                        heightPerMinute: heightPerMinute,
                        holdMs: _holdMs,
                        snapMinutes: _snapMinutes,
                        enabled: !_pinching,
                        selection: _selection,
                        onSelection: (value) =>
                            setState(() => _selection = value),
                        onLog: _addLog,
                      ),
                ),
              ),
              Positioned(top: 52, right: 8, child: _LogPanel(log: _log)),
            ],
          ),
        ),
        Material(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: '缩小时间轴',
                      onPressed: () => _zoom(_heightPerMinute - 0.25),
                      icon: const Icon(Icons.remove),
                    ),
                    Expanded(
                      child: Text(
                        '缩放 ${(_pinchPreview ?? _heightPerMinute).toStringAsFixed(2)} px/分钟  '
                        '吸附 $_snapMinutes min  长按 $_holdMs ms\n'
                        '拖选 ${_selection == null ? '无' : '${_selection!.duration.inMinutes} min'}',
                      ),
                    ),
                    IconButton(
                      tooltip: '放大时间轴',
                      onPressed: () => _zoom(_heightPerMinute + 0.25),
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
                Text(
                  'calendar_view 排版/滚动；自研：空白长按拖选、事件长按拖动、底边改时长。'
                  '双指缩放松手应用；切日清选区。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

int _snapMinute(double minute, int step) => (minute / step).round() * step;
String _hm(DateTime value) =>
    '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

/// One long-press recognizer owns the entire hold/move/end sequence. A key
/// recreates it when duration changes (recognizer.duration is immutable).
class _HoldDrag extends StatelessWidget {
  const _HoldDrag({
    required this.holdMs,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.onCancel,
    required this.child,
    this.onTapUp,
  });
  final int holdMs;
  final GestureLongPressStartCallback onStart;
  final GestureLongPressMoveUpdateCallback onMove;
  final GestureLongPressEndCallback onEnd;
  final VoidCallback onCancel;
  final GestureTapUpCallback? onTapUp;
  final Widget child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    key: ValueKey(holdMs),
    behavior: HitTestBehavior.opaque,
    gestures: {
      LongPressGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(
              duration: Duration(milliseconds: holdMs),
            ),
            (instance) => instance
              ..onLongPressStart = onStart
              ..onLongPressMoveUpdate = onMove
              ..onLongPressEnd = onEnd
              ..onLongPressCancel = onCancel,
          ),
      if (onTapUp != null)
        TapGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              () => TapGestureRecognizer(),
              (instance) => instance..onTapUp = onTapUp,
            ),
    },
    child: child,
  );
}

class _SelectionSurface extends StatefulWidget {
  const _SelectionSurface({
    super.key,
    required this.date,
    required this.height,
    required this.width,
    required this.heightPerMinute,
    required this.holdMs,
    required this.snapMinutes,
    required this.enabled,
    required this.selection,
    required this.onSelection,
    required this.onLog,
  });
  final DateTime date;
  final double height;
  final double width;
  final double heightPerMinute;
  final int holdMs;
  final int snapMinutes;
  final bool enabled;
  final DateTimeRange? selection;
  final ValueChanged<DateTimeRange?> onSelection;
  final ValueChanged<String> onLog;

  @override
  State<_SelectionSurface> createState() => _SelectionSurfaceState();
}

class _SelectionSurfaceState extends State<_SelectionSurface> {
  int? _anchor;
  void _select(double y) {
    final anchor = _anchor;
    if (!widget.enabled || anchor == null) return;
    final minute = _snapMinute(
      y / widget.heightPerMinute,
      widget.snapMinutes,
    ).clamp(0, 1440);
    final start = minute < anchor ? minute : anchor;
    final end = minute > anchor ? minute : anchor + widget.snapMinutes * 2;
    widget.onSelection(
      DateTimeRange(
        start: widget.date.add(Duration(minutes: start)),
        end: widget.date.add(Duration(minutes: end.clamp(start + 5, 1440))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selection = widget.selection;
    final visible =
        selection != null && DateUtils.isSameDay(selection.start, widget.date);
    return _HoldDrag(
      holdMs: widget.holdMs,
      onTapUp: (details) {
        if (!widget.enabled) return;
        widget.onSelection(null);
        final minute = _snapMinute(
          details.localPosition.dy / widget.heightPerMinute,
          widget.snapMinutes,
        ).clamp(0, 1439);
        widget.onLog(
          '自研空白点击 → ${_hm(widget.date.add(Duration(minutes: minute)))}',
        );
      },
      onStart: (details) {
        if (!widget.enabled) return;
        _anchor = _snapMinute(
          details.localPosition.dy / widget.heightPerMinute,
          widget.snapMinutes,
        ).clamp(0, 1440 - widget.snapMinutes * 2);
        _select(details.localPosition.dy);
      },
      onMove: (details) => _select(details.localPosition.dy),
      onEnd: (_) {
        if (_anchor != null && widget.enabled) widget.onLog('自研拖选完成');
        _anchor = null;
      },
      onCancel: () {
        if (_anchor != null) {
          _anchor = null;
          widget.onSelection(null);
        }
      },
      child: SizedBox(
        key: const Key('demo-day-surface'),
        height: widget.height,
        width: widget.width,
        child: Stack(
          children: [
            if (visible)
              Positioned(
                top:
                    selection.start.difference(widget.date).inMinutes *
                    widget.heightPerMinute,
                height: selection.duration.inMinutes * widget.heightPerMinute,
                left: 57,
                right: 0,
                child: IgnorePointer(
                  child: Container(
                    key: const Key('demo-selection'),
                    color: Colors.indigo.withValues(alpha: 0.22),
                    child: Text(
                      '${_hm(selection.start)} → ${_hm(selection.end)}',
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EventBlock extends StatefulWidget {
  const _EventBlock({
    super.key,
    required this.event,
    required this.heightPerMinute,
    required this.holdMs,
    required this.snapMinutes,
    required this.enabled,
    required this.controller,
    required this.onLog,
  });
  final CalendarEventData<String> event;
  final double heightPerMinute;
  final int holdMs;
  final int snapMinutes;
  final bool enabled;
  final EventController<String> controller;
  final ValueChanged<String> onLog;

  @override
  State<_EventBlock> createState() => _EventBlockState();
}

class _EventBlockState extends State<_EventBlock> {
  double _dy = 0;
  double? _resizeOrigin;
  OverlayEntry? _feedback;
  Rect? _origin;
  DateTime? _lastPreview;

  DateTime get _preview {
    final event = widget.event;
    final minutes = event.startTime!.difference(event.date).inMinutes;
    final moved = _snapMinute(
      minutes + _dy / widget.heightPerMinute,
      widget.snapMinutes,
    ).clamp(0, 1440 - event.duration.inMinutes);
    return event.date.add(Duration(minutes: moved));
  }

  void _clearFeedback() {
    _feedback?.remove();
    _feedback?.dispose();
    _feedback = null;
    _dy = 0;
  }

  @override
  void dispose() {
    _clearFeedback();
    super.dispose();
  }

  Widget _face({bool preview = false}) => Container(
    decoration: BoxDecoration(
      color: widget.event.color,
      borderRadius: BorderRadius.circular(8),
    ),
    padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
    // Short events remain valid at minimum zoom; clip text rather than letting
    // a fixed two-line Column overflow the duration-sized tile.
    child: ClipRect(
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minHeight: 0,
        maxHeight: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.event.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              preview
                  ? '${_hm(_preview)} …'
                  : '${_hm(widget.event.startTime!)} → ${_hm(widget.event.endTime!)}',
              maxLines: 1,
              style: const TextStyle(color: Colors.white70, fontSize: 11),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final handleHeight = bounds.maxHeight > 36 ? 12.0 : 0.0;
      return SizedBox(
        key: ValueKey('demo-event-${widget.event.event}'),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Opacity(opacity: _feedback == null ? 1 : 0.35, child: _face()),
            Positioned.fill(
              bottom: handleHeight,
              child: _HoldDrag(
                holdMs: widget.holdMs,
                onStart: (details) {
                  if (!widget.enabled) return;
                  final overlay = Overlay.of(context);
                  final box = context.findRenderObject()! as RenderBox;
                  final overlayBox =
                      overlay.context.findRenderObject()! as RenderBox;
                  _origin =
                      overlayBox.globalToLocal(box.localToGlobal(Offset.zero)) &
                      box.size;
                  _lastPreview = null;
                  _dy = 0;
                  // calendar_view clips each tile. Paint feedback in the overlay
                  // instead of translating a child inside the clipped tile.
                  _feedback = OverlayEntry(
                    builder: (_) => Positioned(
                      left: _origin!.left,
                      top: _origin!.top + _dy,
                      width: _origin!.width,
                      height: _origin!.height,
                      child: IgnorePointer(
                        child: Material(
                          key: const Key('demo-drag-preview'),
                          elevation: 8,
                          child: _face(preview: true),
                        ),
                      ),
                    ),
                  );
                  overlay.insert(_feedback!);
                  setState(() {});
                  widget.onLog('长按 ${widget.holdMs}ms 达成，开始拖');
                },
                onMove: (details) {
                  if (_feedback == null || !widget.enabled) return;
                  _dy = details.offsetFromOrigin.dy;
                  _feedback!.markNeedsBuild();
                  if (_lastPreview != _preview) {
                    _lastPreview = _preview;
                    widget.onLog('跟随 → 预览 ${_hm(_preview)}');
                  }
                },
                onEnd: (_) {
                  if (_feedback == null) return;
                  final start = _preview;
                  final end = start.add(widget.event.duration);
                  if (widget.enabled) {
                    widget.controller.update(
                      widget.event,
                      widget.event.copyWith(startTime: start, endTime: end),
                    );
                    widget.onLog(
                      '松手 → ${_hm(start)} 起（吸附 ${widget.snapMinutes}min）',
                    );
                  }
                  setState(_clearFeedback);
                },
                onCancel: () {
                  if (_feedback != null) setState(_clearFeedback);
                },
                child: const SizedBox.expand(),
              ),
            ),
            if (handleHeight > 0)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: handleHeight,
                child: GestureDetector(
                  key: ValueKey('demo-resize-${widget.event.event}'),
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onVerticalDragStart: (details) =>
                      _resizeOrigin = details.globalPosition.dy,
                  onVerticalDragUpdate: (details) {
                    _dy = details.globalPosition.dy - _resizeOrigin!;
                  },
                  onVerticalDragCancel: () {
                    _dy = 0;
                    _resizeOrigin = null;
                  },
                  onVerticalDragEnd: (_) {
                    if (widget.enabled) {
                      final start = widget.event.startTime!;
                      final endMinute =
                          _snapMinute(
                            widget.event.endTime!
                                    .difference(widget.event.date)
                                    .inMinutes +
                                _dy / widget.heightPerMinute,
                            widget.snapMinutes,
                          ).clamp(
                            start.difference(widget.event.date).inMinutes + 5,
                            1440,
                          );
                      final end = widget.event.date.add(
                        Duration(minutes: endMinute),
                      );
                      widget.controller.update(
                        widget.event,
                        widget.event.copyWith(endTime: end),
                      );
                      widget.onLog(
                        '拉伸 → 时长 ${end.difference(start).inMinutes} 分钟',
                      );
                    }
                    _dy = 0;
                    _resizeOrigin = null;
                  },
                  child: const Icon(
                    Icons.drag_indicator,
                    size: 12,
                    color: Colors.white70,
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _LogPanel extends StatelessWidget {
  const _LogPanel({required this.log});
  final List<String> log;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      width: 220,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '手势日志',
            style: TextStyle(color: Colors.white70, fontSize: 11),
          ),
          for (final line in log)
            Text(
              line,
              style: const TextStyle(color: Colors.white, fontSize: 11),
            ),
        ],
      ),
    ),
  );
}
