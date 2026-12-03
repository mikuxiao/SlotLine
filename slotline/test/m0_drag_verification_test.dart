import 'package:calendar_view/calendar_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Executable calendar_view 2.0.0 contracts, independent of the demo's gestures.
void main() {
  final day = DateTime(2026, 10, 8);
  late EventController<String> controller;
  late GlobalKey<DayViewState<String>> viewKey;
  late Map<String, Rect> tiles;
  late List<DateTime> taps;
  late List<DateTime> holds;
  late List<String> moves;
  late List<DateTime> pages;

  CalendarEventData<String> event(
    String id,
    DateTime date,
    int start,
    int end,
  ) => CalendarEventData<String>(
    date: date,
    title: id,
    event: id,
    startTime: date.add(Duration(minutes: start)),
    endTime: date.add(Duration(minutes: end)),
  );

  setUp(() {
    controller = EventController<String>()..add(event('first', day, 540, 600));
    viewKey = GlobalKey<DayViewState<String>>();
    tiles = {};
    taps = [];
    holds = [];
    moves = [];
    pages = [];
  });
  tearDown(() => controller.dispose());

  Widget host({
    double hpm = 2,
    DateTime? initialDay,
    bool moveLayer = false,
    DetectorBuilder? detector,
    EventArranger<String>? arranger,
  }) => MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 400,
        height: 600,
        child: DayView<String>(
          key: viewKey,
          controller: controller,
          initialDay: initialDay ?? day,
          minDay: day.subtract(const Duration(days: 2)),
          maxDay: day.add(const Duration(days: 2)),
          dayTitleBuilder: DayHeader.hidden,
          startHour: 8,
          heightPerMinute: hpm,
          timeLineWidth: 50,
          verticalLineOffset: 10,
          hourIndicatorSettings: const HourIndicatorSettings(offset: 5),
          liveTimeIndicatorSettings: LiveTimeIndicatorSettings.none(),
          keepScrollOffset: false,
          scrollPhysics: const ClampingScrollPhysics(),
          minuteSlotSize: MinuteSlotSize.minutes30,
          onDateTap: taps.add,
          onDateLongPress: detector == null ? holds.add : null,
          dayDetectorBuilder: detector,
          onPageChange: (date, _) => pages.add(date),
          eventArranger: arranger,
          eventTileBuilder: (date, events, bounds, start, end) {
            final id = events.single.event!;
            tiles[id] = bounds;
            final box = ColoredBox(key: ValueKey(id), color: Colors.blue);
            return moveLayer ? _MoveProbe(log: moves, child: box) : box;
          },
        ),
      ),
    ),
  );

  Offset emptySpot(WidgetTester tester) =>
      tester.getTopLeft(find.byType(DayView<String>)) + const Offset(250, 460);

  testWidgets('V1 day geometry subtracts startHour and timeline gutter', (
    tester,
  ) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    // 400 - timeline 50 - line offset 5 - vertical offset 10 = 335.
    expect(tiles['first'], const Rect.fromLTWH(0, 120, 335, 120));
    expect(
      tester.getRect(find.byKey(const ValueKey('first'))),
      const Rect.fromLTWH(65, 120, 335, 120),
    );
    expect(
      find.byWidgetPredicate((widget) => widget is Draggable),
      findsNothing,
    );
  });

  testWidgets('V2 SideEventArranger lays overlapping events side by side', (
    tester,
  ) async {
    controller.add(event('second', day, 570, 630));
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    final first = tiles['first']!;
    final second = tiles['second']!;
    expect(first.top, 120);
    expect(second.top, 180);
    expect(first.height, 120);
    expect(second.height, 120);
    expect(first.width, 167.5);
    expect(second.width, 167.5);
    expect(first.overlaps(second), isFalse);
    expect([first.left, second.left]..sort(), [0, 167.5]);
  });

  testWidgets('V3 custom long-press move owns the pointer without scrolling', (
    tester,
  ) async {
    await tester.pumpWidget(host(moveLayer: true));
    await tester.pumpAndSettle();
    final scroll = viewKey.currentState!.scrollController;
    final before = scroll.offset;
    final origin = tester.getCenter(find.byKey(const ValueKey('first')));
    final gesture = await tester.startGesture(origin);
    await tester.pump(const Duration(milliseconds: 250));
    await gesture.moveBy(const Offset(0, 60));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(moves.first, 'start');
    expect(moves, contains('move:60.0'));
    expect(moves.last, 'end');
    expect(scroll.offset, before);
    expect(
      holds,
      isEmpty,
      reason: 'Event tiles intercept the detector below them',
    );
  });

  testWidgets('V4 empty-area quick drag scrolls instead of long pressing', (
    tester,
  ) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    final scroll = viewKey.currentState!.scrollController;
    expect(scroll.hasClients, isTrue);
    await tester.dragFrom(emptySpot(tester), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    expect(holds, isEmpty);
    expect(taps, isEmpty);
  });

  testWidgets('V5 default hold reports one slot, not a drag-selection range', (
    tester,
  ) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(emptySpot(tester));
    await tester.pump(const Duration(milliseconds: 600));
    expect(holds, [day.add(const Duration(hours: 11, minutes: 30))]);
    await gesture.moveBy(const Offset(0, 90));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(holds, hasLength(1));
    expect(viewKey.currentState!.scrollController.offset, 0);
    expect(taps, isEmpty);
  });

  testWidgets(
    'V6 custom dayDetectorBuilder replaces the default slot detector',
    (tester) async {
      DateTime? detectedDate;
      Size? detectedSize;
      double? detectedHpm;
      MinuteSlotSize? detectedSlot;
      var customTaps = 0;
      await tester.pumpWidget(
        host(
          detector:
              ({
                required date,
                required height,
                required width,
                required heightPerMinute,
                required minuteSlotSize,
              }) {
                detectedDate = date;
                detectedSize = Size(width, height);
                detectedHpm = heightPerMinute;
                detectedSlot = minuteSlotSize;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => customTaps++,
                  child: SizedBox(width: width, height: height),
                );
              },
        ),
      );
      await tester.pumpAndSettle();
      expect(detectedDate, day);
      expect(detectedSize, const Size(400, 1920));
      expect(detectedHpm, 2);
      expect(detectedSlot, MinuteSlotSize.minutes30);
      await tester.tapAt(emptySpot(tester));
      await tester.pump(const Duration(milliseconds: 100));
      expect(customTaps, 1);
      expect(
        taps,
        isEmpty,
        reason: 'No implicit library tap behind a custom detector',
      );
      expect(find.byType(DefaultPressDetector), findsNothing);
    },
  );

  testWidgets(
    'V7 default tap reports the 30-minute slot without double-tap delay',
    (tester) async {
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      await tester.tapAt(emptySpot(tester));
      await tester.pump(const Duration(milliseconds: 100));
      expect(taps, [day.add(const Duration(hours: 11, minutes: 30))]);
      expect(holds, isEmpty);
    },
  );

  testWidgets(
    'V8 zoom rebuild updates geometry; day changes require jumpToDate',
    (tester) async {
      final tomorrow = day.add(const Duration(days: 1));
      controller.add(event('tomorrow', tomorrow, 540, 600));
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      final state = viewKey.currentState!;
      final scroll = state.scrollController;
      scroll.jumpTo(80);
      await tester.pumpAndSettle();
      await tester.pumpWidget(host(hpm: 3, initialDay: tomorrow));
      await tester.pumpAndSettle();
      expect(viewKey.currentState, same(state));
      expect(
        state.currentDate,
        day,
        reason: 'initialDay is initialization, not navigation',
      );
      expect(state.scrollController, same(scroll));
      expect(scroll.positions, hasLength(1));
      expect(tiles['first'], const Rect.fromLTWH(0, 180, 335, 180));
      scroll.jumpTo(120); // The caller can restore a logical minute after zoom.
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(const ValueKey('first'))).dy, 60);
      state.jumpToDate(tomorrow);
      await tester.pumpAndSettle();
      expect(state.currentDate, tomorrow);
      expect(pages.last, tomorrow);
      expect(find.byKey(const ValueKey('tomorrow')), findsOneWidget);
      expect(tiles['tomorrow'], const Rect.fromLTWH(0, 180, 335, 180));
      expect(scroll.positions, hasLength(1));
      expect(
        scroll.offset,
        0,
        reason: 'keepScrollOffset false resets to startDuration on day change',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'V9 custom arranger receives date/startHour and returns edge insets',
    (tester) async {
      final arranger = _FixedArranger();
      await tester.pumpWidget(host(arranger: arranger));
      await tester.pumpAndSettle();
      expect(arranger.date, day);
      expect(arranger.start, 8);
      expect(arranger.size, const Size(335, 1920));
      expect(arranger.hpm, 2);
      // left/right are insets within the event area; bounds are real coordinates.
      expect(tiles['first'], const Rect.fromLTWH(20, 120, 285, 120));
      expect(
        tester.getRect(find.byKey(const ValueKey('first'))),
        const Rect.fromLTWH(85, 120, 285, 120),
      );
    },
  );
}

class _MoveProbe extends StatelessWidget {
  const _MoveProbe({required this.log, required this.child});
  final List<String> log;
  final Widget child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    gestures: {
      LongPressGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(
              duration: const Duration(milliseconds: 200),
            ),
            (instance) => instance
              ..onLongPressStart = (_) {
                log.add('start');
              }
              ..onLongPressMoveUpdate = (details) {
                log.add('move:${details.offsetFromOrigin.dy}');
              }
              ..onLongPressEnd = (_) {
                log.add('end');
              },
          ),
    },
    child: child,
  );
}

class _FixedArranger extends EventArranger<String> {
  DateTime? date;
  int? start;
  Size? size;
  double? hpm;

  @override
  List<OrganizedCalendarEventData<String>> arrange({
    required List<CalendarEventData<String>> events,
    required double height,
    required double width,
    required double heightPerMinute,
    required int startHour,
    required DateTime calendarViewDate,
  }) {
    date = calendarViewDate;
    start = startHour;
    size = Size(width, height);
    hpm = heightPerMinute;
    final origin = calendarViewDate.add(Duration(hours: startHour));
    return [
      for (final event in events)
        OrganizedCalendarEventData<String>(
          events: [event],
          calendarViewDate: calendarViewDate,
          startDuration: event.startTime!,
          endDuration: event.endTime!,
          top: event.startTime!.difference(origin).inMinutes * heightPerMinute,
          bottom:
              height -
              event.endTime!.difference(origin).inMinutes * heightPerMinute,
          left: 20,
          right: 30,
        ),
    ];
  }
}
