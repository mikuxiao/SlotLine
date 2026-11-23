import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/event_block.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// M4 跨日拖放验收（§8.4／§11.5／§12.2）：拖拽中左右 40dp 热区，悬停 300ms 切 ±1 天、
/// 可连续不设上限；离开热区取消计时；松手按最后日期保存，时分与时长不变；
/// 换日时纵向滚动不动；拉伸不出热区。

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// 短步进：跨日计时 300ms 一跳，长步进会多跳
Future<void> frames(WidgetTester tester, int count) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  late AppDatabase db;
  late SharedPreferences prefs;
  final today = TimeUtils.dayStartOf(DateTime.now());
  final now = DateTime.now();

  final startMinutes = ((TimeUtils.minutesOfDay(now) ~/ 30) * 30 - 60).clamp(
    0,
    1380,
  );
  final baseStart = today.add(Duration(minutes: startMinutes));
  final baseEnd = baseStart.add(const Duration(hours: 1));

  DateTime shifted(DateTime t, int days) =>
      DateTime(t.year, t.month, t.day + days, t.hour, t.minute);
  DateTime dayAt(int days) =>
      DateTime(today.year, today.month, today.day + days);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() => db.close());

  Future<void> seed() => DriftEventRepository(db).createEvent(
    Event.create(title: '晨跑', startTime: baseStart, endTime: baseEnd),
  );

  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: const CalendarApp(),
      ),
    );
    await settle(tester);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  }

  Future<List<Event>> savedOn(DateTime day) =>
      DriftEventRepository(db).getEventsForDate(day);

  DateTime currentDay(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(CalendarBody)))
          .read(currentDateProvider);

  double screenWidth(WidgetTester tester) =>
      tester.getSize(find.byType(CalendarBody)).width;

  Future<(TestGesture, Offset)> pressBlock(WidgetTester tester) async {
    final center = tester.getCenter(find.byType(EventBlock));
    final gesture = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 300));
    return (gesture, center);
  }

  String bubbleText(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(
          of: find.byKey(const Key('dragBubble')),
          matching: find.byType(Text),
        ),
      )
      .data!;

  testWidgets('悬停右区 300ms＝后一天，松手落库到次日同时分，撤销回原日（§8.4）', (tester) async {
    await seed();
    await pumpHome(tester);
    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    final beforeY = body.scrollOffset;
    final (gesture, center) = await pressBlock(tester);
    expect(find.byKey(const Key('crossDayZoneRight')), findsOneWidget);
    expect(find.byKey(const Key('crossDayZoneLeft')), findsOneWidget);

    await gesture.moveTo(Offset(screenWidth(tester) - 10, center.dy));
    await frames(tester, 17); // 340ms：只跳一次
    expect(currentDay(tester), dayAt(1));
    expect(bubbleText(tester), startsWith(TimeUtils.monthDay(dayAt(1))));
    // 换日只翻横向：手指下的时刻不跳（§8.4「事件跟手不跳回」）
    expect((body.scrollOffset - beforeY).abs(), lessThan(1.0));

    // 拖回中间（离开热区＝停计时），原日的块已卸载也要能松手落库
    await gesture.moveTo(center);
    await frames(tester, 20);
    expect(currentDay(tester), dayAt(1));
    await gesture.up();
    await settle(tester);

    expect(await savedOn(today), isEmpty);
    final moved = (await savedOn(dayAt(1))).single;
    expect(moved.startTime, shifted(baseStart, 1));
    expect(moved.duration, const Duration(hours: 1));
    expect(
      find.text(
        '已移到 ${TimeUtils.monthDay(dayAt(1))} ${TimeUtils.hhmm(baseStart)}',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('crossDayZoneRight')), findsNothing);

    await tester.tap(find.byKey(const Key('snackUndo')));
    await settle(tester);
    expect((await savedOn(today)).single.startTime, baseStart);
    await unmount(tester);
  });

  testWidgets('不满 300ms 就离开热区＝不切日（§12.2 crossDayHover→moving）', (tester) async {
    await seed();
    await pumpHome(tester);
    final (gesture, center) = await pressBlock(tester);

    await gesture.moveTo(Offset(screenWidth(tester) - 10, center.dy));
    await frames(tester, 10); // 200ms
    await gesture.moveTo(center);
    await frames(tester, 30);
    expect(currentDay(tester), today);

    await gesture.up();
    await settle(tester);
    expect((await savedOn(today)).single.startTime, baseStart);
    await unmount(tester);
  });

  testWidgets('连续悬停每 300ms 再 +1 天，不设上限', (tester) async {
    await seed();
    await pumpHome(tester);
    final (gesture, center) = await pressBlock(tester);

    await gesture.moveTo(Offset(screenWidth(tester) - 10, center.dy));
    await frames(tester, 32); // 640ms：两跳
    expect(currentDay(tester), dayAt(2));
    await gesture.moveTo(center);
    await frames(tester, 5);
    await gesture.up();
    await settle(tester);

    expect((await savedOn(dayAt(2))).single.startTime, shifted(baseStart, 2));
    await unmount(tester);
  });

  testWidgets('悬停左区＝前一天', (tester) async {
    await seed();
    await pumpHome(tester);
    final (gesture, center) = await pressBlock(tester);

    await gesture.moveTo(Offset(10, center.dy));
    await frames(tester, 17);
    expect(currentDay(tester), dayAt(-1));
    await gesture.moveTo(center);
    await frames(tester, 5);
    await gesture.up();
    await settle(tester);

    expect((await savedOn(dayAt(-1))).single.startTime, shifted(baseStart, -1));
    await unmount(tester);
  });

  testWidgets('长按（非握把）起拖同样能跨日：源块卸载后由页面续上松手', (tester) async {
    await seed();
    await pumpHome(tester);
    final rect = tester.getRect(find.byType(EventBlock));
    // 一小时块没有内部握把/边缘热区，块本体长按仍需续接跨日手势
    final point = Offset(rect.left + rect.width / 5, rect.center.dy);
    final gesture = await tester.startGesture(point);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('crossDayZoneRight')), findsOneWidget);

    await gesture.moveTo(Offset(screenWidth(tester) - 10, point.dy));
    await frames(tester, 17);
    expect(currentDay(tester), dayAt(1));
    await gesture.moveTo(point);
    await frames(tester, 5);
    await gesture.up();
    await settle(tester);

    expect((await savedOn(dayAt(1))).single.startTime, shifted(baseStart, 1));
    expect(find.byKey(const Key('dragBubble')), findsNothing);
    await unmount(tester);
  });

  testWidgets('边缘拉伸不出跨日热区，拖到屏边也不切日', (tester) async {
    await seed();
    await pumpHome(tester);
    expect(find.byKey(const Key('blockResizeBottom')), findsNothing);
    final event = (await savedOn(today)).single;
    await tester.tap(find.byKey(const Key('drawerMenu')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('dayRecords')));
    await settle(tester);
    final record = find.byKey(Key('record-${event.id}'));
    await tester.ensureVisible(record);
    await tester.tap(record);
    await settle(tester);
    final handle = tester.getCenter(
      find.byKey(const Key('actionResizeBottom')),
    );
    final gesture = await tester.startGesture(handle);
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('dragBubble')), findsOneWidget);
    expect(find.byKey(const Key('crossDayZoneRight')), findsNothing);

    await gesture.moveTo(Offset(screenWidth(tester) - 10, handle.dy + 30));
    await frames(tester, 20);
    expect(currentDay(tester), today);
    await gesture.up();
    await settle(tester);
    await unmount(tester);
  });
}
