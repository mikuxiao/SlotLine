import 'package:calendar_app/m0_demo/hand_feel_demo.dart';
import 'package:calendar_view/calendar_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(400, 800);
    view.devicePixelRatio = 1;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
  });

  DayViewState<String> state(WidgetTester tester) =>
      tester.state<DayViewState<String>>(find.byType(DayView<String>));
  Finder block(String id) => find.byKey(ValueKey('demo-event-$id'));
  Future<void> scrollTo(WidgetTester tester, double minute) async {
    final view = state(tester);
    view.scrollController.jumpTo(minute * view.widget.heightPerMinute);
    await tester.pumpAndSettle();
  }

  Future<void> pumpDemo(WidgetTester tester) async {
    await tester.pumpWidget(const DemoApp());
    await tester.pumpAndSettle();
    await scrollTo(tester, 0);
  }

  Offset emptySpot(WidgetTester tester) =>
      tester.getTopLeft(find.byKey(const Key('demo-day-surface'))) +
      const Offset(250, 240);

  testWidgets('Standalone entrypoint shows calendar, status and three events', (
    tester,
  ) async {
    await pumpDemo(tester);
    expect(find.text('M0 手感 demo'), findsOneWidget);
    expect(find.byType(DayView<String>), findsOneWidget);
    expect(find.textContaining('吸附 30 min'), findsOneWidget);
    expect(state(tester).controller.allEvents, hasLength(3));
    expect(block('meeting'), findsOneWidget);
    expect(block('overlap'), findsOneWidget);
    expect(block('move'), findsOneWidget);
    expect(tester.getSize(block('meeting')).height, 90);
    expect(tester.getSize(block('overlap')).height, 60);
  });

  testWidgets('Snap and hold controls cycle and update the actual recognizer', (
    tester,
  ) async {
    await pumpDemo(tester);
    for (final minutes in [15, 5, 30]) {
      await tester.tap(find.byTooltip('切换吸附粒度'));
      await tester.pumpAndSettle();
      expect(find.textContaining('吸附 $minutes min'), findsOneWidget);
    }
    await tester.tap(find.byTooltip('切换长按阈值 200ms / 500ms'));
    await tester.pumpAndSettle();
    expect(find.textContaining('长按 500 ms'), findsOneWidget);
    await scrollTo(tester, 780);
    final gesture = await tester.startGesture(
      tester.getTopLeft(block('move')) + const Offset(40, 20),
    );
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('demo-drag-preview')), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('demo-drag-preview')), findsOneWidget);
    expect(find.textContaining('长按 500ms 达成'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('Quick empty-area drag scrolls without creating a selection', (
    tester,
  ) async {
    await pumpDemo(tester);
    await tester.dragFrom(emptySpot(tester), const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(state(tester).scrollController.offset, greaterThan(0));
    expect(find.byKey(const Key('demo-selection')), findsNothing);
    expect(find.textContaining('拖选 无'), findsOneWidget);
  });

  testWidgets(
    'Custom blank hold-drag selects a snapped range without scrolling',
    (tester) async {
      await pumpDemo(tester);
      final origin = emptySpot(tester);
      final gesture = await tester.startGesture(origin);
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(origin + const Offset(0, 120));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.textContaining('拖选 120 min'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('demo-selection'))).height,
        120,
      );
      expect(state(tester).scrollController.offset, 0);
      await tester.tapAt(origin + const Offset(0, -60));
      await tester.pumpAndSettle();
      expect(find.textContaining('拖选 无'), findsOneWidget);
      expect(find.textContaining('自研空白点击'), findsOneWidget);
    },
  );

  testWidgets(
    'Event drag previews outside its clipped tile then commits once',
    (tester) async {
      await pumpDemo(tester);
      await scrollTo(tester, 780);
      final view = state(tester);
      final before = view.scrollController.offset;
      final originalTop = tester.getTopLeft(block('move')).dy;
      final origin = tester.getTopLeft(block('move')) + const Offset(40, 20);
      final gesture = await tester.startGesture(origin);
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(origin + const Offset(0, 60));
      await tester.pump();
      expect(find.textContaining('跟随 → 预览 15:00'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const Key('demo-drag-preview'))).dy,
        originalTop + 60,
      );
      expect(
        view.controller.allEvents
            .singleWhere((e) => e.event == 'move')
            .startTime!
            .hour,
        14,
        reason: 'Preview must not update stored event data',
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('15:00 → 16:30'), findsOneWidget);
      expect(find.byKey(const Key('demo-drag-preview')), findsNothing);
      expect(view.controller.allEvents, hasLength(3));
      expect(view.scrollController.offset, before);
    },
  );

  testWidgets('Cancelled event drag removes feedback without committing', (
    tester,
  ) async {
    await pumpDemo(tester);
    await scrollTo(tester, 780);
    final event = state(tester).controller.allEvents
        .singleWhere((e) => e.event == 'move');
    final origin = tester.getTopLeft(block('move')) + const Offset(40, 20);
    final gesture = await tester.startGesture(origin);
    await tester.pump(const Duration(milliseconds: 250));
    await gesture.moveBy(const Offset(0, 60));
    await tester.pump();
    expect(find.byKey(const Key('demo-drag-preview')), findsOneWidget);
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('demo-drag-preview')), findsNothing);
    expect(
      state(tester).controller.allEvents.singleWhere((e) => e.event == 'move'),
      event,
    );
    expect(find.textContaining('松手 →'), findsNothing);
  });

  testWidgets(
    'Minimum zoom keeps short overlapping tiles free of layout overflow',
    (tester) async {
      await pumpDemo(tester);
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byTooltip('缩小时间轴'));
        await tester.pumpAndSettle();
      }
      expect(state(tester).widget.heightPerMinute, 0.5);
      expect(tester.getSize(block('overlap')).height, 30);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Bottom resize handle changes duration without activating event move',
    (tester) async {
      await pumpDemo(tester);
      await scrollTo(tester, 780);
      final scroll = state(tester).scrollController;
      final before = scroll.offset;
      final origin = tester.getCenter(
        find.byKey(const ValueKey('demo-resize-move')),
      );
      final gesture = await tester.startGesture(origin);
      await gesture.moveTo(origin + const Offset(0, 60));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('14:00 → 16:30'), findsOneWidget);
      expect(tester.getSize(block('move')).height, 150);
      expect(find.textContaining('拉伸 → 时长 150 分钟'), findsOneWidget);
      expect(find.byKey(const Key('demo-drag-preview')), findsNothing);
      expect(scroll.offset, before);
    },
  );

  testWidgets(
    'Zoom rebuild preserves the day and top minute, then drag uses new scale',
    (tester) async {
      await pumpDemo(tester);
      await scrollTo(tester, 300);
      final view = state(tester);
      final day = view.currentDate;
      await tester.tap(find.byTooltip('放大时间轴'));
      await tester.pumpAndSettle();
      expect(state(tester), same(view));
      expect(view.currentDate, day);
      expect(view.widget.heightPerMinute, 1.25);
      expect(view.scrollController.offset, 375);
      expect(tester.getSize(block('meeting')).height, 112.5);
      await scrollTo(tester, 780);
      final origin = tester.getTopLeft(block('move')) + const Offset(40, 20);
      final gesture = await tester.startGesture(origin);
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(origin + const Offset(0, 75));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        find.text('15:00 → 16:30'),
        findsOneWidget,
        reason: '75px at 1.25px/min is 60 minutes',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Two-finger zoom applies on release without a spurious selection',
    (tester) async {
      await pumpDemo(tester);
      final top = tester.getTopLeft(find.byKey(const Key('demo-day-surface')));
      final first = await tester.startGesture(
        top + const Offset(120, 240),
        pointer: 1,
      );
      final second = await tester.startGesture(
        top + const Offset(220, 240),
        pointer: 2,
      );
      await tester.pump();
      await first.moveTo(top + const Offset(70, 240));
      await second.moveTo(top + const Offset(270, 240));
      await tester.pump();
      expect(
        state(tester).widget.heightPerMinute,
        1,
        reason: 'Keep the day page stable while fingers are down',
      );
      await first.up();
      await second.up();
      await tester.pumpAndSettle();
      expect(state(tester).widget.heightPerMinute, 2);
      expect(tester.getSize(block('meeting')).height, 180);
      expect(find.byKey(const Key('demo-selection')), findsNothing);
      expect(find.textContaining('拖选 无'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Changing day clears selection and zoom does not return to initialDay',
    (tester) async {
      await pumpDemo(tester);
      final day = state(tester).currentDate;
      final gesture = await tester.startGesture(emptySpot(tester));
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('demo-selection')), findsOneWidget);
      await tester.tap(find.byTooltip('后一天'));
      await tester.pumpAndSettle();
      final tomorrow = DateTime(day.year, day.month, day.day + 1);
      expect(state(tester).currentDate, tomorrow);
      expect(find.byKey(const Key('demo-selection')), findsNothing);
      expect(find.textContaining('拖选 无'), findsOneWidget);
      expect(block('meeting'), findsNothing);
      await tester.tap(find.byTooltip('放大时间轴'));
      await tester.pumpAndSettle();
      expect(state(tester).currentDate, tomorrow);
      expect(
        find.text('${tomorrow.year}-${tomorrow.month}-${tomorrow.day}'),
        findsOneWidget,
      );
      expect(state(tester).scrollController.positions, hasLength(1));
      await tester.tap(find.byTooltip('前一天'));
      await tester.pumpAndSettle();
      expect(state(tester).currentDate, day);
      expect(block('meeting'), findsOneWidget);
      expect(tester.getSize(block('meeting')).height, 112.5);
      expect(tester.takeException(), isNull);
    },
  );
}
