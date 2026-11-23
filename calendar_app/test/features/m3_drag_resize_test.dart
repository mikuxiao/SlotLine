import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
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

  /// 从辅助列表选择真实一小时块，操作条按下即起拖，不消耗 touch slop。
  Future<TestGesture> grabEdge(
    WidgetTester tester, {
    required bool top,
    required double deltaY,
  }) async {
    expect(find.byKey(const Key('blockResizeTop')), findsNothing);
    expect(find.byKey(const Key('blockResizeBottom')), findsNothing);
    final event = (await saved(tester)).single;
    await tester.tap(find.byKey(const Key('drawerMenu')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('dayRecords')));
    await settle(tester);
    final record = find.byKey(Key('record-${event.id}'));
    await tester.ensureVisible(record);
    await tester.tap(record);
    await settle(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(
        find.byKey(Key(top ? 'actionResizeTop' : 'actionResizeBottom')),
      ),
    );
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
}
