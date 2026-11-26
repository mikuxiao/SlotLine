import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_axis_models.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/widgets/behavior_chain_view.dart';
import 'package:calendar_app/features/calendar/widgets/bottom_nav_bar.dart';
import 'package:calendar_app/features/calendar/widgets/inline_input_card.dart';
import 'package:calendar_app/features/calendar/widgets/period_timeline_view.dart';
import 'package:calendar_app/features/calendar/widgets/week_strip.dart';
import 'package:calendar_app/providers/event_axis_provider.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:table_calendar/table_calendar.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late AppDatabase db;
  late SharedPreferences prefs;
  final today = TimeUtils.dayStartOf(DateTime.now());

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() => db.close());

  Future<void> unmount(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  }

  Future<ProviderContainer> pumpApp(
    WidgetTester tester, {
    double width = 412,
    double scale = 1.0,
    String themeMode = 'light',
  }) async {
    await prefs.setString('calendar_app_themeMode', themeMode);
    await tester.binding.setSurfaceSize(Size(width, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer(
      overrides: <Override>[
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWithValue(db),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: MediaQueryData(
            size: Size(width, 915),
            textScaler: TextScaler.linear(scale),
          ),
          child: const CalendarApp(),
        ),
      ),
    );
    await _settle(tester);
    return container;
  }

  Future<void> switchModeViaMore(
    WidgetTester tester,
    String modeKey,
  ) async {
    await tester.tap(find.byKey(const ValueKey<String>('nav-更多')));
    await _settle(tester);
    expect(find.byKey(const ValueKey<String>('moreMenuPanel')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey<String>(modeKey)));
    await _settle(tester);
  }

  testWidgets('1. 「更多」面板 3 列小方块支持三视图切换且保留设置入口', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.byKey(const ValueKey<String>('nav-更多')));
    await _settle(tester);

    expect(find.byKey(const ValueKey<String>('moreModeTimeline')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('moreModePeriod')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('moreModeChain')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('moreMenuSettings')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('moreModePeriod')));
    await _settle(tester);
    expect(find.byType(PeriodTimelineView), findsOneWidget);

    await switchModeViaMore(tester, 'moreModeChain');
    expect(find.byType(BehaviorChainView), findsOneWidget);

    await switchModeViaMore(tester, 'moreModeTimeline');
    expect(find.byType(PeriodTimelineView), findsNothing);
    expect(find.byType(BehaviorChainView), findsNothing);

    await unmount(tester);
  });

  testWidgets('2. 刻度时间轴 / 时段 / 行为链三视图数据完全互通', (tester) async {
    final container = await pumpApp(tester);
    final repo = DriftEventRepository(db);
    await repo.createEvent(
      Event.create(
        title: '刻度既有会议',
        startTime: today.add(const Duration(hours: 10)),
        endTime: today.add(const Duration(hours: 11)),
      ),
    );
    await _settle(tester);

    await switchModeViaMore(tester, 'moreModePeriod');
    expect(find.text('刻度既有会议'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('periodEmpty-afternoon-0')),
    );
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('periodInlineInput')),
      '时段写入任务',
    );
    await tester.tap(find.byKey(const Key('periodInlineDone')));
    await _settle(tester);
    expect(find.text('时段写入任务'), findsOneWidget);

    await switchModeViaMore(tester, 'moreModeChain');
    expect(find.text('刻度既有会议'), findsOneWidget);
    expect(find.text('时段写入任务'), findsOneWidget);

    await tester.tap(find.byKey(const Key('chainAddTriggerBtn')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('quickTrigger-起床后')));
    await _settle(tester);

    expect(find.text('起床后'), findsOneWidget);
    expect(find.byKey(const Key('chainActionInput')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('chainActionInput')),
      '行为链动作',
    );
    await tester.tap(find.byKey(const Key('chainInlineDoneBtn')));
    await _settle(tester);
    expect(find.text('行为链动作'), findsOneWidget);

    final createdEv = (await repo.getEventsForDate(today))
        .firstWhere((e) => e.title == '行为链动作');
    await tester.tap(
      find.byKey(ValueKey<String>('chainCheck-${createdEv.id}')),
    );
    await _settle(tester);

    await switchModeViaMore(tester, 'moreModePeriod');
    expect(find.text('行为链动作'), findsOneWidget);
    final checkText = tester.widget<Text>(find.text('行为链动作'));
    expect(checkText.style?.decoration, TextDecoration.lineThrough);

    final allInRepo = await container
        .read(eventRepositoryProvider)
        .getEventsForDate(today);
    expect(
      allInRepo.map((e) => e.title),
      containsAll(<String>['刻度既有会议', '时段写入任务', '行为链动作']),
    );

    await unmount(tester);
  });

  testWidgets('3. 跨日骨架默认沿用昨日触发点', (tester) async {
    final container = await pumpApp(tester);
    await switchModeViaMore(tester, 'moreModeChain');

    await tester.tap(find.byKey(const Key('chainAddTriggerBtn')));
    await _settle(tester);
    final quickBed = find.byKey(const ValueKey<String>('quickTrigger-睡前'));
    await tester.ensureVisible(quickBed);
    await _settle(tester);
    await tester.tap(quickBed);
    await _settle(tester);
    await tester.tap(find.byKey(const Key('chainInlineDoneBtn')));
    await _settle(tester);

    final tomorrow = today.add(const Duration(days: 1));
    container.read(currentDateProvider.notifier).state = tomorrow;
    await _settle(tester);

    expect(find.byKey(const Key('inheritedBanner')), findsOneWidget);
    expect(
      find.textContaining('已默认沿用 ${TimeUtils.monthDay(today)} 的触发点骨架'),
      findsOneWidget,
    );
    expect(find.text('睡前'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('4. 专属模板库支持保存自定义模板并替换当天骨架', (tester) async {
    await pumpApp(tester);
    await switchModeViaMore(tester, 'moreModeChain');

    await tester.tap(find.byKey(const Key('chainAddTriggerBtn')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('quickTrigger-起床后')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('chainInlineDoneBtn')));
    await _settle(tester);

    await tester.tap(find.byKey(const Key('openChainTemplatesBtn')));
    await _settle(tester);

    await tester.enterText(
      find.byKey(const Key('newTemplateNameInput')),
      '我的日常流',
    );
    await tester.tap(find.byKey(const Key('saveTemplateBtn')));
    await _settle(tester);
    expect(find.text('我的日常流'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('applyReplace-tpl-weekend')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await _settle(tester);
    await tester.tap(
      find.byKey(const ValueKey<String>('applyReplace-tpl-weekend')),
    );
    await _settle(tester);

    for (final title in EventAxisState.builtinTemplates[1].triggers) {
      expect(find.text(title), findsOneWidget);
    }

    await unmount(tester);
  });

  testWidgets('5. 暗色主题与 1.6 倍率 / 240dp 窄屏下三视图与更多面板（含 TableCalendar）零溢出', (
    tester,
  ) async {
    await pumpApp(tester, width: 240, scale: 1.6, themeMode: 'dark');

    await tester.tap(find.byKey(const ValueKey<String>('nav-更多')));
    await _settle(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey<String>('moreModePeriod')));
    await _settle(tester);
    expect(tester.takeException(), isNull);

    await switchModeViaMore(tester, 'moreModeChain');
    expect(tester.takeException(), isNull);

    await unmount(tester);
  });

  testWidgets('6. 「更多」TableCalendar 小日历支持收起/展开与点哪跳哪，且可隐藏/展开顶部日期栏', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    final targetDay = DateTime(today.year, today.month, today.day == 15 ? 16 : 15);

    await tester.tap(find.byKey(const ValueKey<String>('nav-更多')));
    await _settle(tester);

    expect(find.byType(TableCalendar<int>), findsOneWidget);

    // 收起小日历后再展开
    await tester.tap(find.byKey(const Key('moreToggleMiniCal')));
    await _settle(tester);
    expect(find.byType(TableCalendar<int>), findsNothing);

    await tester.tap(find.byKey(const Key('moreToggleMiniCal')));
    await _settle(tester);
    expect(find.byType(TableCalendar<int>), findsOneWidget);

    // 切换隐藏顶部日期栏
    final toggleStrip = find.byKey(const Key('moreToggleWeekStrip'));
    await tester.ensureVisible(toggleStrip);
    await _settle(tester);
    await tester.tap(toggleStrip);
    await _settle(tester);
    expect(find.byType(WeekStrip), findsNothing);
    expect(find.byKey(const Key('compactDateBar')), findsOneWidget);

    // 点击月历里的目标日期直接跳转并关闭面板（确保滚动的是外层纵向列表，而非 TableCalendar 的 PageView）
    await tester.ensureVisible(find.byType(TableCalendar<int>));
    await _settle(tester);
    final dayFinder = find.byKey(
      ValueKey<String>(
        'moreCalDay-${targetDay.year}-${targetDay.month}-${targetDay.day}',
      ),
    );
    await tester.tap(dayFinder);
    await _settle(tester);

    expect(find.byKey(const ValueKey<String>('moreMenuPanel')), findsNothing);
    expect(
      TimeUtils.isSameDay(container.read(currentDateProvider), targetDay),
      isTrue,
    );

    // 点击精简日期栏展开按钮恢复周条
    await tester.tap(find.byKey(const Key('expandWeekStripBtn')));
    await _settle(tester);
    expect(find.byType(WeekStrip), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('7. 时段与行为链 3 个页面均具备右下角按钮与非今日「回今天」', (tester) async {
    final container = await pumpApp(tester);
    final otherDay = today.add(const Duration(days: 2));

    for (final modeKey in <String>['moreModePeriod', 'moreModeChain']) {
      container.read(currentDateProvider.notifier).state = otherDay;
      await _settle(tester);
      await switchModeViaMore(tester, modeKey);

      expect(find.byKey(const Key('rightDrawerButton')), findsOneWidget);
      expect(find.byKey(const Key('backToNowButton')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('backToNowButton')),
          matching: find.text('回今天'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('backToNowButton')));
      await _settle(tester);
      expect(
        TimeUtils.isSameDay(container.read(currentDateProvider), today),
        isTrue,
      );
    }

    await unmount(tester);
  });

  testWidgets('8. 时段默认无时间无时长，±1/5/20 步进器精确调时长，Slidable 右滑只拖卡片不拖时间', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    final repo = container.read(eventRepositoryProvider);
    await switchModeViaMore(tester, 'moreModePeriod');

    // A. 默认无时间、无时长创建「纯时段速记」，且空白占位卡片、编辑卡片与已建卡片宽/高对齐一致
    final emptySlotFinder = find.byKey(
      const ValueKey<String>('periodEmpty-morning-0'),
    );
    final emptySlotRect = tester.getRect(emptySlotFinder);
    await tester.tap(emptySlotFinder);
    await _settle(tester);
    final editingCardRect = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('periodNew-morning-0')),
        matching: find.byType(InlineEventCardFrame),
      ),
    );
    expect(editingCardRect.width, closeTo(emptySlotRect.width, 0.5));
    expect(editingCardRect.height, closeTo(emptySlotRect.height, 0.5));
    expect(
      find.descendant(
        of: find.byKey(const Key('periodDurValue')),
        matching: find.text('未设时长'),
      ),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const Key('periodInlineInput')),
      '纯时段速记',
    );
    await tester.tap(find.byKey(const Key('periodInlineDone')));
    await _settle(tester);

    final untimedEv = (await repo.getEventsForDate(today))
        .firstWhere((e) => e.title == '纯时段速记');
    final savedCardRect = tester.getRect(
      find.byKey(ValueKey<String>('periodItem-${untimedEv.id}')),
    );
    expect(savedCardRect.width, closeTo(emptySlotRect.width, 0.5));
    expect(savedCardRect.height, closeTo(emptySlotRect.height, 0.5));
    final axis = container.read(eventAxisProvider.notifier);
    expect(axis.hasExplicitTime(untimedEv.id), isFalse);
    expect(axis.explicitDurationOf(untimedEv.id), isNull);
    expect(find.text('1小时'), findsNothing);
    expect(find.text('09:00'), findsNothing);

    // B. 手动选时刻 09:00 + ±1/5/20 步进器设 25 分钟 + 备注「带笔记本」
    await tester.tap(
      find.byKey(const ValueKey<String>('periodEmpty-morning-0')),
    );
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('periodInlineInput')),
      '带时间会议',
    );
    await tester.tap(find.byKey(const ValueKey<String>('periodTime-9')));
    await _settle(tester);

    Future<void> tapStep(int delta) async {
      final f = find.byKey(ValueKey<String>('periodDurStep-$delta'));
      await tester.ensureVisible(f);
      await _settle(tester);
      await tester.tap(f);
      await _settle(tester);
    }

    await tapStep(20);
    await tapStep(5);
    await tapStep(1);
    expect(
      find.descendant(
        of: find.byKey(const Key('periodDurValue')),
        matching: find.text('26分钟'),
      ),
      findsOneWidget,
    );
    await tapStep(-1);
    expect(
      find.descendant(
        of: find.byKey(const Key('periodDurValue')),
        matching: find.text('25分钟'),
      ),
      findsOneWidget,
    );

    // 测试清零回未设时长后再重新设为 25 分钟
    await tester.tap(find.byKey(const Key('periodDurClear')));
    await _settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const Key('periodDurValue')),
        matching: find.text('未设时长'),
      ),
      findsOneWidget,
    );
    await tapStep(20);
    await tapStep(5);

    await tester.enterText(
      find.byKey(const Key('periodNotesInput')),
      '带笔记本',
    );
    await tester.tap(find.byKey(const Key('periodInlineDone')));
    await _settle(tester);

    final timedEv = (await repo.getEventsForDate(today))
        .firstWhere((e) => e.title == '带时间会议');
    expect(axis.hasExplicitTime(timedEv.id), isTrue);
    expect(axis.explicitDurationOf(timedEv.id), 25);
    expect(timedEv.startTime.hour, 9);
    expect(timedEv.duration.inMinutes, 25);
    expect(timedEv.notes, '带笔记本');
    expect(find.text('09:00'), findsOneWidget);
    expect(find.text('带笔记本'), findsOneWidget);
    expect(find.text('25分钟'), findsOneWidget);

    // C. Slidable 仅包裹日程块，左侧「09:00」不在 Slidable 子树内，拖动不拖走时间
    expect(
      find.descendant(
        of: find.byType(Slidable),
        matching: find.text('09:00'),
      ),
      findsNothing,
    );

    // D. 右滑超过阈值切换为已完成，再右滑切换回未完成（timedDrag 模拟真实手指多帧滑动）
    await tester.timedDrag(
      find.byKey(ValueKey<String>('periodSwipe-${timedEv.id}')),
      const Offset(260, 0),
      const Duration(milliseconds: 300),
    );
    await _settle(tester);
    expect(axis.isDone(timedEv.id), isTrue);

    await tester.timedDrag(
      find.byKey(ValueKey<String>('periodSwipe-${timedEv.id}')),
      const Offset(260, 0),
      const Duration(milliseconds: 300),
    );
    await _settle(tester);
    expect(axis.isDone(timedEv.id), isFalse);

    await unmount(tester);
  });

  testWidgets('9. 左滑底部导航栏按顺序循环切换三视图', (tester) async {
    final container = await pumpApp(tester);
    expect(
      container.read(timelineViewModeProvider),
      TimelineViewMode.timeline,
    );

    Future<void> flingNav(double vx) async {
      await tester.fling(
        find.byType(BottomNavBar),
        Offset(vx > 0 ? 120 : -120, 0),
        vx.abs(),
      );
      await _settle(tester);
    }

    await flingNav(-600);
    expect(container.read(timelineViewModeProvider), TimelineViewMode.period);
    expect(find.byType(PeriodTimelineView), findsOneWidget);

    await flingNav(-600);
    expect(container.read(timelineViewModeProvider), TimelineViewMode.chain);
    expect(find.byType(BehaviorChainView), findsOneWidget);

    await flingNav(-600);
    expect(
      container.read(timelineViewModeProvider),
      TimelineViewMode.timeline,
    );

    await flingNav(600);
    expect(container.read(timelineViewModeProvider), TimelineViewMode.chain);

    await unmount(tester);
  });
}
