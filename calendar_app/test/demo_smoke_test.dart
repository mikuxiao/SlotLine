import 'package:calendar_app/m0_demo/hand_feel_demo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infinite_calendar_view/infinite_calendar_view.dart';

/// demo 自身的冒烟 + Q21 方案一回归：headless 里先验一遍手感逻辑接得上
Future<void> settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  setUp(() {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(400, 800);
    view.devicePixelRatio = 1;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
  });

  Future<void> pumpDemo(WidgetTester tester) async {
    await tester.pumpWidget(const DemoApp());
    await settle(tester);
    // 1px = 1 分钟，滚到 0 点后坐标可预测
    tester
        .state<EventsPlannerState>(find.byType(EventsPlanner))
        .mainVerticalController
        .jumpTo(0);
    await settle(tester);
  }

  testWidgets('冷启动：日历在、状态栏在、三个演示事件已渲染', (tester) async {
    await pumpDemo(tester);
    expect(find.text('M0 手感 demo'), findsOneWidget);
    expect(find.byType(EventsPlanner), findsOneWidget);
    expect(find.textContaining('吸附 30 min'), findsOneWidget);
    expect(find.text('晨会'), findsOneWidget);
    expect(find.text('长按我 0.2 秒再拖'), findsOneWidget);
  });

  testWidgets('两个调参按钮循环生效', (tester) async {
    await pumpDemo(tester);
    await tester.tap(find.byTooltip('切换吸附粒度'));
    await settle(tester);
    expect(find.textContaining('吸附 15 min'), findsOneWidget);
    await tester.tap(find.byTooltip('切换吸附粒度'));
    await settle(tester);
    expect(find.textContaining('吸附 5 min'), findsOneWidget);
    await tester.tap(find.byTooltip('切换长按阈值 200ms / 500ms'));
    await settle(tester);
    expect(find.textContaining('长按 500 ms'), findsOneWidget);
  });

  testWidgets('Q21 方案一：空白区单指快拖 = 只滚动，不出现选区', (tester) async {
    await pumpDemo(tester);
    final planner = find.byType(EventsPlanner);
    final before = tester
        .state<EventsPlannerState>(planner)
        .mainVerticalController
        .offset;
    // 中心点约 05:40，避开 9 点起的事件块
    await tester.drag(planner, const Offset(0, -160));
    await settle(tester);
    final after = tester
        .state<EventsPlannerState>(planner)
        .mainVerticalController
        .offset;
    expect(after, greaterThan(before), reason: '单指快拖必须滚得动');
    expect(find.textContaining('拖选 无'), findsOneWidget,
        reason: '轻拖不应激活库的长按拖选');
  });

  testWidgets('Q21 方案一：空白区长按后再拖 = 库的选区出现', (tester) async {
    await pumpDemo(tester);
    final origin = tester.getCenter(find.byType(EventsPlanner));
    final gesture = await tester.startGesture(origin);
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(origin + const Offset(0, 120));
    await tester.pump();
    await gesture.up();
    await settle(tester);
    expect(find.textContaining('拖选 无'), findsNothing,
        reason: '长按 500ms 后拖动应由库画出选区并回调 onSlotSelectionChange');
    expect(find.textContaining('拖选 '), findsOneWidget);
  });

  testWidgets('D25：事件块长按 200ms 后拖动，松手吸附写回库', (tester) async {
    await pumpDemo(tester);
    // 1px = 1 分钟：滚到 13:00，14:00 的事件块才在视口里
    tester
        .state<EventsPlannerState>(find.byType(EventsPlanner))
        .mainVerticalController
        .jumpTo(780);
    await settle(tester);
    final block = find.text('长按我 0.2 秒再拖');
    expect(block, findsOneWidget);
    final origin = tester.getCenter(block);
    final gesture = await tester.startGesture(origin);
    await tester.pump(const Duration(milliseconds: 260));
    expect(find.textContaining('达成，开始拖'), findsOneWidget);
    await gesture.moveTo(origin + const Offset(0, 60));
    await tester.pump();
    expect(find.textContaining('跟随 → 预览'), findsOneWidget);
    await gesture.up();
    await settle(tester);
    expect(find.textContaining('松手 → '), findsOneWidget);
    // 14:00 → 15:00（60px @1px/min，吸附 30min 格）
    expect(find.text('15:00 → 16:30'), findsOneWidget);
  });
}
