import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/pages/day_view_page.dart';
import 'package:calendar_app/features/calendar/widgets/back_to_now.dart';
import 'package:calendar_app/features/calendar/widgets/bottom_nav_bar.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/event_block.dart';
import 'package:calendar_app/features/calendar/widgets/inline_input_card.dart';
import 'package:calendar_app/features/calendar/widgets/week_strip.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// M1 验收：日视图渲染（§十六 M1 行的外观项），无常驻 FAB（D37）。

/// currentTimeProvider 每分钟一个心跳，pumpAndSettle 永远等不到空闲；
/// 测试按 100ms 定步长推进，总时长压在 1 分钟以内让心跳不触发。
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late AppDatabase db;
  final today = TimeUtils.dayStartOf(DateTime.now());

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() => db.close());

  Future<void> pumpHome(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = DriftEventRepository(db);
    for (final e in DriftEventRepository.demoEvents(today)) {
      await repo.createEvent(e);
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
        // 走真实 App：备案5 的 TimelineTokens 由 AppTheme 挂到主题扩展上
        child: const CalendarApp(),
      ),
    );
    await settle(tester);
  }

  /// 拆掉整棵树，Riverpod 容器随之释放；drift 的流查询收尾用 Timer(0)，
  /// 不推进时钟就会留下 pending timer，连 tearDown 里的 db.close() 一起卡住。
  Future<void> unmountHome(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  }

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(DayViewPage)));

  testWidgets('骨架：周条＋时间轴＋底部导航，无 AppBar、无常驻 FAB', (tester) async {
    await pumpHome(tester);

    expect(find.byType(WeekStrip), findsOneWidget);
    // D45③ 今天＝日号右侧 4dp 红点（曾经 isToday 传进去没被用）
    expect(find.byKey(const Key('weekTodayDot')), findsOneWidget);
    expect(find.byType(CalendarBody), findsOneWidget);
    expect(find.byType(BottomNavBar), findsOneWidget);
    expect(find.byType(BackToNow), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
    for (final label in <String>['时间轴', '更多']) {
      expect(find.text(label), findsOneWidget);
    }
    for (final removed in <String>['计时', '已完成', '统计', '设置']) {
      expect(find.text(removed), findsNothing);
    }
    await unmountHome(tester);
  });

  testWidgets('备案5 记录块渲染：重叠并排、短块降级（T9/T56）', (tester) async {
    await pumpHome(tester);

    expect(
      find.byType(EventBlock),
      findsNWidgets(DriftEventRepository.demoEvents(today).length),
    );
    expect(find.text('晨会'), findsOneWidget);
    expect(find.text('写代码'), findsOneWidget);
    expect(find.text('与设计对齐'), findsOneWidget); // 与「写代码」重叠 → 并排
    expect(find.text('泡茶'), findsNothing); // 12 分钟＝14dp 色条，不写字（T56）
    await unmountHome(tester);
  });

  testWidgets('点周条日号换日：时间轴跟着改日（D36）', (tester) async {
    await pumpHome(tester);

    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    final before = body.widget.day;
    // 居中格右边那一格＝明天
    final tomorrow = TimeUtils.dayStartOf(before).add(const Duration(days: 1));
    final tomorrowCell = find.descendant(
      of: find.byType(WeekStrip),
      matching: find.text('${tomorrow.day}'),
    );
    expect(tomorrowCell, findsOneWidget);
    await tester.tap(tomorrowCell);
    await settle(tester);

    expect(
      tester.state<CalendarBodyState>(find.byType(CalendarBody)).widget.day,
      isNot(before),
    );
    await unmountHome(tester);
  });

  testWidgets('周条：当前日格居中，横滑吸附到中心格即换日（D47）', (tester) async {
    await pumpHome(tester);

    final strip = tester.getRect(find.byType(WeekStrip));
    final todayCell = find.descendant(
      of: find.byType(WeekStrip),
      matching: find.text('${DateTime.now().day}'),
    );
    // 居中＝格中心与周条中心对齐（旧版只有 9 格，选到周一会被 clamp 到左边缘）
    expect(
      (tester.getCenter(todayCell).dx - strip.center.dx).abs(),
      lessThan(1.0),
    );

    // 密度条要留在格内：ListView 给格子的只是松散高度，不显式撑满行高时
    // 选中底色矮于一行、末行的密度条会溢到框外被裁（D47 真机截图踩到）
    final listRect = tester.getRect(
      find.descendant(
        of: find.byType(WeekStrip),
        matching: find.byType(ListView),
      ),
    );
    final bars = find.byKey(const Key('weekDensityBar')); // 每格一条，取居中那格
    final barRects = <Rect>[
      for (final e in bars.evaluate()) tester.getRect(find.byWidget(e.widget)),
    ];
    final centerBar = barRects.reduce(
      (a, b) =>
          (a.center - strip.center).distance <=
              (b.center - strip.center).distance
          ? a
          : b,
    );
    expect(centerBar.bottom, lessThanOrEqualTo(listRect.bottom));
    expect(centerBar.top, greaterThanOrEqualTo(listRect.top));

    final before = tester
        .state<CalendarBodyState>(find.byType(CalendarBody))
        .widget
        .day;
    // 向左拖三格：分步 move＋pump，松手不带惯性，只看吸附判定
    final cells = find.byType(WeekCell);
    final cellWidth = tester.getRect(cells.first).width;
    final gesture = await tester.startGesture(listRect.center);
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(Offset(-cellWidth / 2, 0));
      await tester.pump();
    }
    await gesture.up();
    await settle(tester);

    final after = container(tester).read(currentDateProvider);
    expect(
      TimeUtils.dayStartOf(after),
      TimeUtils.dayStartOf(before).add(const Duration(days: 3)),
    );
    final afterCell = find.descendant(
      of: find.byType(WeekStrip),
      matching: find.text('${after.day}'),
    );
    expect(
      (tester.getCenter(afterCell).dx -
              tester.getRect(find.byType(WeekStrip)).center.dx)
          .abs(),
      lessThan(1.0),
    );
    await unmountHome(tester);
  });

  testWidgets('缩放0.9时撤销与关闭命中至少48，关闭只移除提示', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 0.9;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpHome(tester);
    final scope = container(tester);
    final event = DriftEventRepository.demoEvents(today).first;
    scope
        .read(undoStackProvider.notifier)
        .push(
          UndoAction(
            before: event,
            after: event.copyWith(title: '更新'),
          ),
        );
    scope
        .read(uiEventBusProvider)
        .emit(const ShowSnackEvent(message: '已更新记录', canUndo: true));
    await settle(tester);
    final snack = find.byType(SnackBar);
    for (final control in [
      find.descendant(of: snack, matching: find.byType(TextButton)),
      find.descendant(of: snack, matching: find.byType(IconButton)),
    ]) {
      final rect = tester.getRect(control);
      expect(rect.width, greaterThanOrEqualTo(48));
      expect(rect.height, greaterThanOrEqualTo(48));
    }
    await tester.tap(
      find.descendant(of: snack, matching: find.byType(IconButton)),
    );
    await settle(tester);
    expect(snack, findsNothing);
    expect(scope.read(undoStackProvider), hasLength(1));
    expect(tester.takeException(), isNull);
    await unmountHome(tester);
  });

  testWidgets('点已存在的记录块不吃掉创建入口，也不弹输入（D47）', (tester) async {
    await pumpHome(tester);

    // 时间轴开局滚到「当前时刻−2h」，「写代码」在 14:00：傍晚跑真实时钟时它在屏外，
    // 直接 tap 会打空、下面两条 findsNothing 假通过，所以先滚进视口再确认能命中
    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    body.jumpToOffset(
      13 * 60 * container(tester).read(heightPerMinuteProvider),
    );
    await settle(tester);

    final blockCenter = tester.getRect(find.text('写代码')).center;
    expect(
      tester.getRect(find.byType(CalendarBody)).contains(blockCenter),
      isTrue,
    );

    await tester.tap(find.text('写代码'));
    await settle(tester);

    expect(find.byType(InlineInputCard), findsNothing);
    expect(find.byKey(const Key('inlineRangeText')), findsNothing);
    await unmountHome(tester);
  });
}
