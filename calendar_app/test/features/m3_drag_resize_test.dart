import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/event_block.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// M3／T11 边缘拉伸（§11.3／§12.2）：
/// 一小时块不提供微小边缘热区；列表操作条只改动对应端点，松手吸附落库并可撤销。

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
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

  Future<List<Event>> saved(WidgetTester tester) =>
      DriftEventRepository(db).getEventsForDate(today);

  String bubbleText(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(
          of: find.byKey(const Key('dragBubble')),
          matching: find.byType(Text),
        ),
      )
      .data!;

  /// 未选中时无边缘拉伸条；长按原地松手后出现顶部/底部拉伸条（破局 B），按下即起拖。
  Future<TestGesture> grabEdge(
    WidgetTester tester, {
    required bool top,
    required double deltaY,
  }) async {
    expect(find.byKey(const Key('blockResizeTop')), findsNothing);
    expect(find.byKey(const Key('blockResizeBottom')), findsNothing);
    final hold = await tester.startGesture(tester.getCenter(find.byType(EventBlock)));
    await tester.pump(
      AppConstants.longPressDragDuration + const Duration(milliseconds: 60),
    );
    await hold.up();
    await settle(tester);
    final handle = find.byKey(
      Key(top ? 'blockResizeTop' : 'blockResizeBottom'),
    );
    expect(handle, findsOneWidget);
    final handleRect = tester.getRect(handle);
    // 取靠内侧 5dp 处的边缘条中心，保证事件贴在视口 00:00 顶边时落点仍在 CalendarBody 内。
    final grabPoint = Offset(
      handleRect.center.dx,
      top ? handleRect.bottom - 5 : handleRect.top + 5,
    );
    final gesture = await tester.startGesture(grabPoint);
    await tester.pump();
    expect(
      bubbleText(tester),
      '${TimeUtils.hhmm(baseStart)} – ${TimeUtils.hhmm(baseEnd)}',
    );
    await gesture.moveBy(Offset(0, deltaY));
    await tester.pump(const Duration(milliseconds: 50));
    return gesture;
  }

  testWidgets('拉底边 30 分钟＝只改结束时间、先写库再给撤销（§11.3）', (tester) async {
    await seed();
    await pumpHome(tester);
    final hourPx =
        tester.getSize(find.byType(EventBlock)).height + AppConstants.blockGap;

    final gesture = await grabEdge(tester, top: false, deltaY: hourPx / 2);

    final newEnd = baseEnd.add(const Duration(minutes: 30));
    expect(
      bubbleText(tester),
      '${TimeUtils.hhmm(baseStart)} – ${TimeUtils.hhmm(newEnd)}',
    );

    await gesture.up();
    await settle(tester);

    final after = await saved(tester);
    expect(after.single.startTime, baseStart);
    expect(after.single.endTime, newEnd);
    expect(find.byKey(const Key('snackUndo')), findsOneWidget);

    await tester.tap(find.byKey(const Key('snackUndo')));
    await settle(tester);
    final undone = await saved(tester);
    expect(undone.single.startTime, baseStart);
    expect(undone.single.endTime, baseEnd);
    await unmount(tester);
  });

  testWidgets('拉顶边往下越过结束＝钳到结束前一个粒度，结束不动（§11.3）', (tester) async {
    await seed();
    await pumpHome(tester);
    final hourPx =
        tester.getSize(find.byType(EventBlock)).height + AppConstants.blockGap;

    final gesture = await grabEdge(tester, top: true, deltaY: hourPx);
    // 往下拖一小时：raw start 会越过结束，必须钳回「结束 − 5min」再向下取整
    final clampedStart = baseEnd.subtract(const Duration(minutes: 30));
    expect(
      bubbleText(tester),
      '${TimeUtils.hhmm(clampedStart)} – ${TimeUtils.hhmm(baseEnd)}',
    );

    await gesture.up();
    await settle(tester);

    final after = await saved(tester);
    expect(after.single.startTime, clampedStart);
    expect(after.single.endTime, baseEnd);
    await unmount(tester);
  });

  testWidgets('拉底边进入底部边缘热区：时间轴向下滚动，结束时间随滚动继续延后并落库', (tester) async {
    final noonStart = today.add(const Duration(hours: 12));
    final noonEnd = noonStart.add(const Duration(hours: 1));
    await DriftEventRepository(
      db,
    ).createEvent(Event.create(title: '午间拉伸', startTime: noonStart, endTime: noonEnd));
    await pumpHome(tester);

    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    body.jumpToOffset(10.5 * 60 * body.heightPerMinute);
    await settle(tester);

    final hold = await tester.startGesture(tester.getCenter(find.byType(EventBlock)));
    await tester.pump(
      AppConstants.longPressDragDuration + const Duration(milliseconds: 60),
    );
    await hold.up();
    await settle(tester);
    final bodyRect = tester.getRect(find.byType(CalendarBody));
    final beforeScroll = body.scrollOffset;
    final bottomRect = tester.getRect(find.byKey(const Key('blockResizeBottom')));
    final gesture = await tester.startGesture(
      Offset(bottomRect.center.dx, bottomRect.top + 5),
    );
    await tester.pump();

    await gesture.moveTo(Offset(bodyRect.center.dx, bodyRect.bottom - 8));
    await tester.pump(const Duration(milliseconds: 20));
    final initialBubble = bubbleText(tester);

    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }

    expect(body.scrollOffset, greaterThan(beforeScroll + 100));
    expect(bubbleText(tester), isNot(initialBubble));

    await gesture.up();
    await settle(tester);
    final after = await saved(tester);
    expect(after.single.startTime, noonStart);
    expect(
      after.single.endTime.isAfter(noonEnd.add(const Duration(hours: 3))),
      isTrue,
    );
    await unmount(tester);
  });

  testWidgets('拉顶边进入顶部边缘热区：时间轴向上滚动，开始时间随滚动继续提前并落库', (tester) async {
    final noonStart = today.add(const Duration(hours: 12));
    final noonEnd = noonStart.add(const Duration(hours: 1));
    await DriftEventRepository(
      db,
    ).createEvent(Event.create(title: '午间拉伸', startTime: noonStart, endTime: noonEnd));
    await pumpHome(tester);

    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    body.jumpToOffset(11.5 * 60 * body.heightPerMinute);
    await settle(tester);

    final hold = await tester.startGesture(tester.getCenter(find.byType(EventBlock)));
    await tester.pump(
      AppConstants.longPressDragDuration + const Duration(milliseconds: 60),
    );
    await hold.up();
    await settle(tester);
    final bodyRect = tester.getRect(find.byType(CalendarBody));
    final beforeScroll = body.scrollOffset;
    final topRect = tester.getRect(find.byKey(const Key('blockResizeTop')));
    final gesture = await tester.startGesture(
      Offset(topRect.center.dx, topRect.bottom - 5),
    );
    await tester.pump();

    await gesture.moveTo(Offset(bodyRect.center.dx, bodyRect.top + 8));
    await tester.pump(const Duration(milliseconds: 20));
    final initialBubble = bubbleText(tester);

    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }

    expect(body.scrollOffset, lessThan(beforeScroll - 100));
    expect(bubbleText(tester), isNot(initialBubble));

    await gesture.up();
    await settle(tester);
    final after = await saved(tester);
    expect(
      after.single.startTime.isBefore(noonStart.subtract(const Duration(hours: 2))),
      isTrue,
    );
    expect(after.single.endTime, noonEnd);
    await unmount(tester);
  });
}
