import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/pages/day_view_page.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/file_shelf_view.dart';
import 'package:calendar_app/features/calendar/widgets/week_strip.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/file_shelf_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:calendar_app/providers/settings_provider.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// D51 时间轴横滑换日：滑过整日即换日并吸附，纵向位置保持不动，
/// 邻日的记录块在换日后渲染。

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late AppDatabase db;
  late SharedPreferences prefs;
  final today = TimeUtils.dayStartOf(DateTime.now());
  final tomorrow = today.add(const Duration(days: 1));
  final yesterday = today.subtract(const Duration(days: 1));

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() => db.close());

  /// 三天各一条记录，都落在 08:00——测前先显式把视口滚到 08:00，
  /// 不依赖用例运行的真实时钟（初始视口＝当前时刻 −2h，深夜跑会滚到当天末格）。
  Future<void> seedThreeDays() async {
    final repo = DriftEventRepository(db);
    for (final (day, title) in <(DateTime, String)>[
      (yesterday, 'D-1'),
      (today, 'D0'),
      (tomorrow, 'D+1'),
    ]) {
      await repo.createEvent(
        Event.create(
          title: title,
          startTime: day.add(const Duration(hours: 8)),
          endTime: day.add(const Duration(hours: 9)),
        ),
      );
    }
  }

  Future<void> pumpHome(
    WidgetTester tester, {
    bool enableTimelineSwipe = false,
  }) async {
    if (enableTimelineSwipe) {
      await prefs.setBool('calendar_app_timelineSwipeDayEnabled', true);
    }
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

  DateTime currentDay(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(DayViewPage)))
          .read(currentDateProvider);

  double verticalOffset(WidgetTester tester) =>
      tester.state<CalendarBodyState>(find.byType(CalendarBody)).scrollOffset;

  /// 把视口滚到 08:00，让块一定在屏幕内
  Future<void> scrollToEight(WidgetTester tester) async {
    final state = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    state.jumpToOffset(8 * 60 * state.heightPerMinute);
    await settle(tester);
  }

  /// 向左滑一个整屏宽＝进次日；向右滑＝退前一天（每步都是增量位移，共滑 0.9 屏）
  Future<void> swipe(WidgetTester tester, {required bool forward}) async {
    final rect = tester.getRect(find.byType(CalendarBody));
    final dx = (forward ? -1 : 1) * rect.width * 0.9;
    final gesture = await tester.startGesture(
      Offset(rect.center.dx, rect.center.dy),
    );
    await tester.pump();
    for (var i = 1; i <= 6; i++) {
      await gesture.moveBy(Offset(dx / 6, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await settle(tester);
  }

  testWidgets('默认不在时间轴启用左右滑动切换隔天，左滑切文件栏、右滑从文件栏切回时间轴；点击周条仍可切日', (tester) async {
    await seedThreeDays();
    await pumpHome(tester);
    await scrollToEight(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(DayViewPage)),
    );
    expect(currentDay(tester), today);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);
    expect(find.text('D0'), findsOneWidget);

    // 默认未开启时间轴切日时，时间轴左滑不切隔天，而是切换到文件栏
    await swipe(tester, forward: true);
    expect(currentDay(tester), today);
    expect(container.read(mainNavTabProvider), MainNavTab.files);
    expect(find.byType(FileShelfView), findsOneWidget);

    // 在文件栏向右滑切回时间轴
    await tester.timedDrag(
      find.byKey(const Key('fileShelfScroll')),
      const Offset(200, 0),
      const Duration(milliseconds: 250),
    );
    await settle(tester);
    expect(currentDay(tester), today);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);
    expect(find.text('D0'), findsOneWidget);

    // 时间轴向右滑仍停留在时间轴，不切隔天
    await swipe(tester, forward: false);
    expect(currentDay(tester), today);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);
    expect(find.text('D0'), findsOneWidget);

    // 运行期在设置中开启后，时间轴左右滑切换日期，不再切到文件栏
    await container
        .read(settingsProvider.notifier)
        .update((s) => s.setTimelineSwipeDayEnabled(true));
    await settle(tester);

    await swipe(tester, forward: true);
    expect(currentDay(tester), tomorrow);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);
    expect(find.text('D+1'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('开启设置后时间轴左滑＝换到次日，块渲染次日记录，纵向位置不动（D51）', (tester) async {
    await seedThreeDays();
    await pumpHome(tester, enableTimelineSwipe: true);
    await scrollToEight(tester);
    expect(currentDay(tester), today);
    expect(find.text('D0'), findsOneWidget);
    final beforeY = verticalOffset(tester);
    expect(beforeY, greaterThan(0));

    await swipe(tester, forward: true);

    expect(currentDay(tester), tomorrow);
    expect(find.text('D+1'), findsOneWidget);
    expect(find.text('D0'), findsNothing);
    // 滑屏换日不回到 00:00（周条换日才回，§6.3）
    expect((verticalOffset(tester) - beforeY).abs(), lessThan(1));
    await unmount(tester);
  });

  testWidgets('开启设置后连续跨到后两天再返回，日期、日页和记录保持一致', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await seedThreeDays();
    await pumpHome(tester, enableTimelineSwipe: true);
    await scrollToEight(tester);
    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    final beforeY = body.scrollOffset;
    for (final offset in [1, 2, 1, 0]) {
      final expected = today.add(Duration(days: offset));
      await swipe(tester, forward: expected.isAfter(currentDay(tester)));
      expect(currentDay(tester), expected);
      expect(body.plannerKey.currentState!.currentDate, expected);
      expect(body.scrollOffset, closeTo(beforeY, 1));
      if (offset < 2) {
        expect(find.text(offset == 0 ? 'D0' : 'D+1'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }
    await unmount(tester);
  });

  testWidgets('点击周条切到次日、后天再返回，日页与记录同步', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await seedThreeDays();
    await pumpHome(tester);
    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    for (final offset in [1, 2, 1, 0, -1, 1]) {
      final expected = today.add(Duration(days: offset));
      final cell = find.byWidgetPredicate(
        (widget) => widget is WeekCell && widget.date == expected,
      );
      await tester.tap(cell);
      await settle(tester);
      expect(currentDay(tester), expected);
      expect(body.plannerKey.currentState!.currentDate, expected);
      expect(tester.widget<WeekCell>(cell).selected, isTrue);
      expect(
        tester.getCenter(cell).dx,
        closeTo(tester.getCenter(find.byType(WeekStrip)).dx, 1),
      );
      if (offset != 0) {
        expect(body.scrollOffset, closeTo(0, 1));
      }
      await scrollToEight(tester);
      if (offset == 2) {
        expect(find.text('D+1'), findsNothing);
        expect(find.text('D0'), findsNothing);
      } else {
        final title = offset == -1 ? 'D-1' : (offset == 0 ? 'D0' : 'D+1');
        expect(find.text(title), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }
    await unmount(tester);
  });

  testWidgets('开启设置后时间轴右滑＝换到前一天，再左滑能回到今天（D51）', (tester) async {
    await seedThreeDays();
    await pumpHome(tester, enableTimelineSwipe: true);
    await scrollToEight(tester);

    await swipe(tester, forward: false);
    expect(currentDay(tester), yesterday);
    expect(find.text('D-1'), findsOneWidget);

    await swipe(tester, forward: true);
    expect(currentDay(tester), today);
    expect(find.text('D0'), findsOneWidget);
    await unmount(tester);
  });
}
