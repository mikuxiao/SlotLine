import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infinite_calendar_view/infinite_calendar_view.dart';

/// M0 技术验证（Q12 / T4）
/// 对象：infinite_calendar_view 2.12.0 + 我们自研的手势层。
/// 这些用例是"事实记录"，不是回归测试；M1 起可删可留。
void main() {
  final day = DateTime(2026, 10, 8);

  late EventsController controller;
  late List<String> log;

  setUp(() {
    controller = EventsController();
    log = <String>[];
    // 事件放在 01:00–02:00，heightPerMinute=2 时落在初始视口内
    controller.updateCalendarData(
      (data) => data.addEvents([
        Event(
          startTime: day.add(const Duration(hours: 1)),
          endTime: day.add(const Duration(hours: 2)),
          title: '测试事件',
        ),
      ]),
    );
  });

  Widget host({
    bool emptyOverlay = false,
    bool longPressMoveLayer = false,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 600,
          child: Stack(
            children: [
              EventsPlanner(
                controller: controller,
                initialDate: day,
                daysShowed: 1,
                heightPerMinute: 2,
                onVerticalScrollChange: (offset) =>
                    log.add('scroll:${offset.round()}'),
                dayParam: DayParam(
                  onSlotMinutesRound: 30,
                  onSlotTap: (c, exact, round) => log.add('libTap'),
                  onSlotLongTap: (c, exact, round) => log.add('libLongTap'),
                  dayEventBuilder: (event, height, width, hpm) =>
                      longPressMoveLayer
                          ? _BlockLongPressMove(
                              log: log, height: height, width: width)
                          : _BlockTwoRecognizers(
                              log: log, height: height, width: width),
                ),
              ),
              if (emptyOverlay)
                Positioned.fill(child: _EmptyAreaPanLayer(log: log)),
            ],
          ),
        ),
      ),
    );
  }

  /// 库每次 build 都用 `Future(()=>...)` 排一个零时长 timer（events_planner.dart:492），
  /// 测试结束前必须让它跑掉，否则报 "Timer is still pending"。
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> pressHoldDrag(
    WidgetTester tester,
    Offset from,
    Offset delta, {
    Duration hold = const Duration(milliseconds: 250),
  }) async {
    final gesture = await tester.startGesture(from);
    await tester.pump(hold);
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(delta / 10);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await finish(tester);
  }

  Offset emptySpot(WidgetTester tester) =>
      tester.getTopLeft(find.byType(EventsPlanner)) + const Offset(250, 450);

  testWidgets('V1 库自带拖拽是 opt-in：不套 DraggableEventWidget 时树里没有 Draggable',
      (tester) async {
    await tester.pumpWidget(host());
    await finish(tester);

    expect(find.byWidgetPredicate((w) => w is Draggable), findsNothing);
  });

  testWidgets('V2 文档原方案（长按识别器 + pan 识别器并存）：pan 永远不触发',
      (tester) async {
    await tester.pumpWidget(host());
    await finish(tester);

    await pressHoldDrag(
        tester, tester.getCenter(find.byKey(const Key('block'))), const Offset(0, 60));

    debugPrint('V2 log = $log');
    expect(log, contains('two:longPress'), reason: '200ms 长按识别器触发');
    expect(log.any((e) => e.startsWith('two:pan')), isFalse,
        reason: '长按先赢下竞技场后，同一指针序列的 pan 不可能再触发');
  });

  testWidgets('V3 修正方案（长按识别器的 move 回调）：拖拽生效且能拿到全局坐标，期间不滚动',
      (tester) async {
    await tester.pumpWidget(host(longPressMoveLayer: true));
    await finish(tester);

    await pressHoldDrag(
        tester, tester.getCenter(find.byKey(const Key('block'))), const Offset(0, 60));

    debugPrint('V3 log = $log');
    expect(log.any((e) => e.startsWith('lp:start')), isTrue);
    expect(log.where((e) => e.startsWith('lp:update:global=')).length,
        greaterThan(0),
        reason: 'onLongPressMoveUpdate 的 globalPosition 可用（跨日判定依赖它）');
    expect(log.any((e) => e == 'lp:end'), isTrue);
    expect(log.any((e) => e.startsWith('scroll:')), isFalse,
        reason: '拖事件期间不应带动时间轴滚动');
  });

  testWidgets('V4 基线：没有覆盖层时，空白区单指拖动 = 时间轴滚动', (tester) async {
    await tester.pumpWidget(host());
    await finish(tester);

    await pressHoldDrag(tester, emptySpot(tester), const Offset(0, -120),
        hold: Duration.zero);

    debugPrint('V4 log = $log');
    expect(log.any((e) => e.startsWith('scroll:')), isTrue);
  });

  testWidgets('V5 D10 冲突：空白区加一层按下即拖的 pan 层后，时间轴滚不动了',
      (tester) async {
    await tester.pumpWidget(host(emptyOverlay: true));
    await finish(tester);

    await pressHoldDrag(tester, emptySpot(tester), const Offset(0, -120),
        hold: Duration.zero);

    debugPrint('V5 log = $log');
    expect(log.any((e) => e == 'overlay:panStart'), isTrue);
    expect(log.any((e) => e.startsWith('scroll:')), isFalse,
        reason: '证实：拖选层与纵向滚动互斥，二者只能取其一');
  });

  testWidgets('V6 空白区静止按住 600ms：库的长按仍触发，必须显式中和', (tester) async {
    await tester.pumpWidget(host(emptyOverlay: true));
    await finish(tester);

    final gesture = await tester.startGesture(emptySpot(tester));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.up();
    await finish(tester);

    debugPrint('V6 log = $log');
    expect(log.any((e) => e == 'libLongTap'), isTrue,
        reason: '库在空白区无条件注册 tap/双击/长按，需按需关掉入口回调');
  });

  testWidgets('V7 空白区轻点：库的 onSlotTap 要等多久才回调', (tester) async {
    await tester.pumpWidget(host());
    await finish(tester);

    await tester.tapAt(emptySpot(tester));
    await tester.pump(const Duration(milliseconds: 100));
    debugPrint('V7 @100ms log = $log');
    expect(log.any((e) => e == 'libTap'), isFalse,
        reason: '库把 tap 与 doubleTap 绑进同一竞技场，单击要等 doubleTap 超时');

    await tester.pump(const Duration(milliseconds: 400));
    debugPrint('V7 @500ms log = $log');
    expect(log.any((e) => e == 'libTap'), isTrue);
    await finish(tester);
  });

  testWidgets('V8 缩放参数：heightPerMinute 即每分钟像素，pinch 可关', (tester) async {
    await tester.pumpWidget(host());
    await finish(tester);

    final state = tester.state<EventsPlannerState>(find.byType(EventsPlanner));
    debugPrint('V8 heightPerMinute=${state.heightPerMinute} '
        'dayWidth=${state.dayWidth} controllers 可见=${state.mainVerticalController.hasClients}');
    expect(state.heightPerMinute, 2);
    expect(state.mainVerticalController.hasClients, isTrue,
        reason: '自研层可读写滚动位置');
  });

  testWidgets('V9 D30：自定义 EventArranger 被调用，且 left/right/top/bottom 是四边内缩',
      (tester) async {
    controller.updateCalendarData((data) => data.addEvents([
          Event(
            startTime: day.add(const Duration(hours: 3)),
            endTime: day.add(const Duration(hours: 4)),
            title: '第二个重叠事件',
          ),
        ]));

    final builderArgs = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 600,
          child: EventsPlanner(
            controller: controller,
            initialDate: day,
            daysShowed: 1,
            heightPerMinute: 2,
            dayEventsArranger: _FixedArranger(log, left: 100, right: 100),
            dayParam: DayParam(
              onSlotMinutesRound: 30,
              dayEventBuilder: (event, height, width, hpm) {
                builderArgs.add('builder:h=${height.round()}:w=${width.round()}');
                return _BlockTwoRecognizers(
                    log: log, height: height, width: width);
              },
            ),
          ),
        ),
      ),
    ));
    await finish(tester);

    debugPrint('V9 log = $log');
    debugPrint('V9 builderArgs = $builderArgs');
    final arrangeCall = log.firstWhere((e) => e.startsWith('arrange:'));
    final dayWidth =
        double.parse(RegExp(r'dayW=([\d.]+)').firstMatch(arrangeCall)!.group(1)!);
    final dayHeight =
        double.parse(RegExp(r'dayH=([\d.]+)').firstMatch(arrangeCall)!.group(1)!);

    // 关键事实：left/right 是"距左右边的内缩"，top/bottom 是"距上下边的内缩"
    expect(builderArgs, isNotEmpty);
    for (final arg in builderArgs.toSet()) {
      final w = double.parse(RegExp(r'w=([-\d.]+)').firstMatch(arg)!.group(1)!);
      expect(w, closeTo(dayWidth - 200, 1),
          reason: 'width = dayWidth - (left + right)，不是 right - left');
      final h = double.parse(RegExp(r'h=([-\d.]+)').firstMatch(arg)!.group(1)!);
      expect(h, closeTo(120, 1),
          reason: 'height = plannerHeight - (top + bottom)；两段事件都是 1 小时 * 2px/分钟');
      expect(h, lessThan(dayHeight));
    }
  });
}

/// D30 探针：按库的真实语义返回四边内缩（top 距顶、bottom 距底、left/right 同）
class _FixedArranger extends EventArranger {
  _FixedArranger(this.log, {required this.left, required this.right});

  final List<String> log;
  final double left;
  final double right;

  @override
  List<OrganizedEvent> arrange({
    required List<Event> events,
    required double height,
    required double width,
    required double heightPerMinute,
  }) {
    log.add('arrange:n=${events.length}:dayH=${height.round()}'
        ':dayW=${width.round()}:hpm=$heightPerMinute');
    return [
      for (final e in events)
        () {
          final dayStart =
              DateTime(e.startTime.year, e.startTime.month, e.startTime.day);
          final end =
              e.endTime ?? e.startTime.add(const Duration(minutes: 30));
          final topInset =
              e.startTime.difference(dayStart).inMinutes * heightPerMinute;
          final bottomInset = height -
              end.difference(dayStart).inMinutes * heightPerMinute;
          return OrganizedEvent(
            startDuration: e.startTime,
            endDuration: end,
            top: topInset,
            bottom: bottomInset,
            left: left,
            right: right,
            event: e,
          );
        }(),
    ];
  }
}

/// 文档《核心 Widget 实现示例.md》现在的写法：长按 + pan 两条识别器
class _BlockTwoRecognizers extends StatelessWidget {
  const _BlockTwoRecognizers(
      {required this.log, required this.height, required this.width});

  final List<String> log;
  final double height;
  final double width;

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(
              duration: const Duration(milliseconds: 200)),
          (instance) => instance
            ..onLongPressStart = (details) {
              log.add('two:longPress');
            },
        ),
        VerticalDragGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
          () => VerticalDragGestureRecognizer(),
          (instance) => instance
            ..onStart = (details) {
              log.add('two:panStart');
            }
            ..onUpdate = (details) {
              log.add('two:panUpdate:global=${details.globalPosition}');
            },
        ),
      },
      child: _box(),
    );
  }

  Widget _box() => SizedBox(
      key: const Key('block'),
      height: height,
      width: width,
      child: const ColoredBox(color: Colors.blue));
}

/// 修正写法：只用一个长按识别器，拖动走它的 move 回调
class _BlockLongPressMove extends StatelessWidget {
  const _BlockLongPressMove(
      {required this.log, required this.height, required this.width});

  final List<String> log;
  final double height;
  final double width;

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(
              duration: const Duration(milliseconds: 200)),
          (instance) => instance
            ..onLongPressStart = (details) {
              log.add('lp:start:global=${details.globalPosition}');
            }
            ..onLongPressMoveUpdate = (details) {
              log.add('lp:update:global=${details.globalPosition}');
            }
            ..onLongPressEnd = (details) {
              log.add('lp:end');
            },
        ),
      },
      child: SizedBox(
        key: const Key('block'),
        height: height,
        width: width,
        child: const ColoredBox(color: Colors.blue),
      ),
    );
  }
}

/// D10 的空白区拖选层：按下即拖，无长按
class _EmptyAreaPanLayer extends StatelessWidget {
  const _EmptyAreaPanLayer({required this.log});

  final List<String> log;

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        VerticalDragGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
          () => VerticalDragGestureRecognizer(),
          (instance) => instance
            ..onStart = (details) {
              log.add('overlay:panStart');
            }
            ..onUpdate = (details) {
              log.add('overlay:panUpdate:global=${details.globalPosition}');
            },
        ),
      },
      child: const SizedBox.expand(),
    );
  }
}
