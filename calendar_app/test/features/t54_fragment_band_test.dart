import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/theme/app_theme.dart';
import 'package:calendar_app/core/utils/fragment_utils.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/event_block.dart';
import 'package:calendar_app/features/calendar/widgets/fragment_band.dart';
import 'package:calendar_app/features/calendar/widgets/inline_input_card.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// T54／D41／§11.4b 验收：
/// 相邻 ≥2 条短记录（每条 <20min）收起成无文字分段色带，
/// 带本体不交互，通过辅助列表展开/收起；仅内存态，不写库。

/// currentTimeProvider 每分钟心跳，禁 pumpAndSettle（同 M1/M2 约定）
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

  // 落在「当前时刻 −1h」且踩在 30 分钟格上：打开页面即视口内
  final startMinutes = ((TimeUtils.minutesOfDay(now) ~/ 30) * 30 - 60).clamp(
    0,
    1380,
  );
  final baseStart = today.add(Duration(minutes: startMinutes));

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() => db.close());

  /// 三条首尾相接的 10 分钟记录（10:00–10:30 形状）
  Future<void> seedFragments() async {
    final repo = DriftEventRepository(db);
    for (var i = 0; i < 3; i++) {
      final start = baseStart.add(Duration(minutes: i * 10));
      await repo.createEvent(
        Event.create(
          title: '碎片$i',
          startTime: start,
          endTime: start.add(const Duration(minutes: 10)),
        ),
      );
    }
  }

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

  double barHeight(WidgetTester tester) =>
      tester.getSize(find.byKey(const Key('fragBandBar'))).height;

  testWidgets('连续短记录收起成 12dp 色带：带内不写字、逐条不渲染（D41）', (tester) async {
    await seedFragments();
    await pumpHome(tester);

    expect(find.byType(FragmentBandView), findsOneWidget);
    expect(barHeight(tester), 12);
    expect(find.byType(EventBlock), findsNothing);
    // 无文字：不带任何标题/时长文本
    expect(
      find.descendant(
        of: find.byType(FragmentBandView),
        matching: find.byType(Text),
      ),
      findsNothing,
    );
    await unmount(tester);
  });

  testWidgets('色带不接小热区，辅助列表展开/收起且不写库', (tester) async {
    await seedFragments();
    await pumpHome(tester);

    await tester.tapAt(tester.getCenter(find.byKey(const Key('fragBandBar'))));
    await settle(tester);
    expect(find.byType(FragmentBandView), findsOneWidget);
    expect(find.byType(EventBlock), findsNothing);
    expect(find.byType(InlineInputCard), findsNothing);
    final band = buildFragmentBands(
      await DriftEventRepository(db).getEventsForDate(today),
    ).single;
    await tester.tap(find.byKey(const Key('drawerMenu')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('dayRecords')));
    await settle(tester);
    final toggle = find.byKey(Key('toggle-${band.id}'));
    await tester.ensureVisible(toggle);
    await settle(tester);
    await tester.tap(toggle);
    await settle(tester);
    expect(find.byType(FragmentBandView), findsNothing);
    expect(find.byType(EventBlock), findsNWidgets(3));
    expect(find.text('收起碎片记录'), findsOneWidget);
    expect(find.byType(InlineInputCard), findsNothing);

    await tester.tap(toggle);
    await settle(tester);
    expect(find.text('展开碎片记录'), findsOneWidget);
    expect(find.byType(FragmentBandView), findsOneWidget);
    expect(find.byType(EventBlock), findsNothing);

    // 展开/收起只动内存态，不写库
    final saved = await DriftEventRepository(db).getEventsForDate(today);
    expect(saved, hasLength(3));
    expect(
      saved.every((e) => e.duration == const Duration(minutes: 10)),
      isTrue,
    );
    await unmount(tester);
  });

  testWidgets('色带与长记录时间重叠＝按 §11.4 并排缩窄，互不压住（场景 7）', (tester) async {
    final repo = DriftEventRepository(db);
    // 两条相邻短记录（0–20min）合成色带；长记录 10–70min 与第二条重叠
    for (var i = 0; i < 2; i++) {
      final start = baseStart.add(Duration(minutes: i * 10));
      await repo.createEvent(
        Event.create(
          title: '碎片$i',
          startTime: start,
          endTime: start.add(const Duration(minutes: 10)),
        ),
      );
    }
    await repo.createEvent(
      Event.create(
        title: '长记录',
        startTime: baseStart.add(const Duration(minutes: 10)),
        endTime: baseStart.add(const Duration(minutes: 70)),
      ),
    );
    await pumpHome(tester);

    expect(find.byType(FragmentBandView), findsOneWidget);
    expect(find.byType(EventBlock), findsOneWidget);

    final bandRect = tester.getRect(find.byKey(const Key('fragBandBar')));
    final blockRect = tester.getRect(find.byType(EventBlock));
    expect(bandRect.overlaps(blockRect), isFalse);

    // 两列布局：日区被一分为二，色带只剩日宽六成以内
    final dayWidth =
        tester.getSize(find.byType(CalendarBody)).width -
        AppConstants.timeAxisWidth;
    expect(bandRect.width, lessThan(dayWidth * 0.6));
    await unmount(tester);
  });

  testWidgets('23dp 档色带压到 8dp，70dp 档 12dp（D41／§9.2）', (tester) async {
    final at = DateTime(2026, 11, 18, 9);
    final band = FragmentBand(<Event>[
      for (var i = 0; i < 3; i++)
        Event(
          id: 'f$i',
          title: 'f$i',
          startTime: at.add(Duration(minutes: i * 10)),
          endTime: at.add(Duration(minutes: i * 10 + 10)),
          color: 0xFF4A90D9,
          createdAt: at,
          updatedAt: at,
        ),
    ]);

    Widget frame(double heightPerMinute) => MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 300,
            height: 200,
            child: FragmentBandView(
              band: band,
              width: 300,
              heightPerMinute: heightPerMinute,
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(frame(23 / 60));
    expect(barHeight(tester), 8);

    await tester.pumpWidget(frame(70 / 60));
    expect(barHeight(tester), 12);
  });
}
