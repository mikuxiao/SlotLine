import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/colors.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_axis_models.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/pages/item_editor_page.dart';
import 'package:calendar_app/features/calendar/widgets/behavior_chain_view.dart';
import 'package:calendar_app/features/calendar/widgets/bottom_nav_bar.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/file_shelf_view.dart';
import 'package:calendar_app/features/calendar/widgets/period_timeline_view.dart';
import 'package:calendar_app/features/calendar/widgets/week_strip.dart';
import 'package:calendar_app/providers/event_axis_provider.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/file_shelf_provider.dart';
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

  Future<void> openChainDeck(WidgetTester tester) async {
    final emptyBtn = find.byKey(const Key('chainEmptyOpenDeckBtn'));
    final filterChip = find.byKey(const Key('activeDeckFilterChip'));
    if (emptyBtn.evaluate().isNotEmpty) {
      await tester.tap(emptyBtn);
    } else if (filterChip.evaluate().isNotEmpty) {
      await tester.tap(filterChip);
    } else {
      await tester.timedDrag(
        find.byKey(const Key('swipeDeckContentGesture')),
        const Offset(240, 0),
        const Duration(milliseconds: 250),
      );
    }
    await _settle(tester);
    expect(
      find.byKey(const ValueKey<String>('nodeCategoryDeckPanel')),
      findsOneWidget,
    );
  }

  Future<void> addTriggerViaLeftDeck(
    WidgetTester tester,
    String title, {
    bool closeDeck = true,
  }) async {
    await openChainDeck(tester);
    await tester.tap(find.byKey(const Key('nodeDeckAddBtn')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('chainNodeNameInput')),
      title,
    );
    await tester.tap(find.byKey(const Key('chainNodeSaveBtn')));
    await _settle(tester);
    if (closeDeck) {
      await tester.tapAt(const Offset(390, 80));
      await _settle(tester);
    }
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
      find.byKey(const ValueKey<String>('periodEmpty-period-afternoon-0')),
    );
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('periodInlineInput')),
      '时段写入任务',
    );
    await tester.tap(find.byKey(const Key('periodQuickAddConfirmBtn')));
    await _settle(tester);
    expect(find.text('时段写入任务'), findsOneWidget);

    await switchModeViaMore(tester, 'moreModeChain');
    // 未归入触发点的日程不再挂在行为主轴上，而是收拢至右侧「待归入日程」并展示角标
    expect(find.text('未归入触发点'), findsNothing);
    expect(find.text('刻度既有会议'), findsNothing);
    expect(find.text('时段写入任务'), findsNothing);
    expect(find.byKey(const Key('rightDrawerBadge')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('rightDrawerBadge')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('rightDrawerButton')));
    await _settle(tester);
    expect(find.text('待归入日程'), findsOneWidget);
    expect(find.text('刻度既有会议'), findsOneWidget);
    expect(find.text('时段写入任务'), findsOneWidget);
    // 时段速记未设显式时刻，右侧栏内不展示伪造时间
    final untimedSlotTask = (await repo.getEventsForDate(today))
        .firstWhere((e) => e.title == '时段写入任务');
    expect(
      find.descendant(
        of: find.byKey(ValueKey<String>('rightDrawerUnboundCard-${untimedSlotTask.id}')),
        matching: find.text(TimeUtils.hhmm(untimedSlotTask.startTime)),
      ),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('closeRightDrawer')));
    await _settle(tester);

    await addTriggerViaLeftDeck(tester, '起床后');
    expect(find.text('起床后'), findsOneWidget);

    final createdNode = container
        .read(eventAxisProvider.notifier)
        .resolveDay(today)
        .nodes
        .first;
    await tester.tap(find.byKey(ValueKey<String>('addAction-${createdNode.id}')));
    await _settle(tester);
    expect(find.byKey(const Key('chainActionInput')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('chainActionInput')),
      '行为链动作',
    );
    await tester.tap(find.byKey(const Key('chainQuickAddConfirmBtn')));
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

    await addTriggerViaLeftDeck(tester, '睡前');
    expect(find.text('睡前'), findsOneWidget);

    final tomorrow = today.add(const Duration(days: 1));
    container.read(currentDateProvider.notifier).state = tomorrow;
    await _settle(tester);

    expect(find.text('睡前'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('4. 左侧行为节点面板支持模板库保存自定义模板并替换当天骨架', (tester) async {
    await pumpApp(tester);
    await switchModeViaMore(tester, 'moreModeChain');

    await addTriggerViaLeftDeck(tester, '起床后', closeDeck: false);
    await tester.tap(find.byKey(const Key('nodeDeckTemplatesBtn')));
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
    expect(find.byKey(const Key('chainGlobalProgressBar')), findsNothing);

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

    await tester.tap(find.byKey(const Key('chainEmptyOpenDeckBtn')));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await tester.tapAt(const Offset(12, 40));
    await _settle(tester);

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

    await tester.tap(find.byKey(const Key('moreToggleMiniCal')));
    await _settle(tester);
    expect(find.byType(TableCalendar<int>), findsNothing);

    await tester.tap(find.byKey(const Key('moreToggleMiniCal')));
    await _settle(tester);
    expect(find.byType(TableCalendar<int>), findsOneWidget);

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

    await tester.tap(find.byKey(const Key('collapseWeekStripBtn')));
    await _settle(tester);
    expect(find.byType(WeekStrip), findsNothing);
    expect(find.byKey(const Key('compactDateBar')), findsOneWidget);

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

  testWidgets('8. 时段默认无时间无时长，零跳变虚线新建与单击原位改字，Slidable 右滑切换完成态', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    final repo = container.read(eventRepositoryProvider);
    await switchModeViaMore(tester, 'moreModePeriod');

    final emptySlotFinder = find.byKey(
      const ValueKey<String>('periodEmpty-period-morning-0'),
    );
    final emptySlotRect = tester.getRect(emptySlotFinder);
    await tester.tap(emptySlotFinder);
    await _settle(tester);
    final editingSlotRect = tester.getRect(
      find.ancestor(
        of: find.byKey(const Key('periodInlineInput')),
        matching: find.byType(AnimatedContainer),
      ).first,
    );
    expect(editingSlotRect.width, closeTo(emptySlotRect.width, 0.5));
    expect(editingSlotRect.height, closeTo(emptySlotRect.height, 0.5));

    await tester.enterText(
      find.byKey(const Key('periodInlineInput')),
      '纯时段速记',
    );
    await tester.tap(find.byKey(const Key('periodQuickAddConfirmBtn')));
    await _settle(tester);

    final untimedEv = (await repo.getEventsForDate(today))
        .firstWhere((e) => e.title == '纯时段速记');
    final savedCardRect = tester.getRect(
      find.byKey(ValueKey<String>('periodItem-${untimedEv.id}')),
    );
    expect(savedCardRect.width, closeTo(emptySlotRect.width, 0.5));
    expect(savedCardRect.height, greaterThanOrEqualTo(emptySlotRect.height - 0.5));
    final axis = container.read(eventAxisProvider.notifier);
    expect(axis.hasExplicitTime(untimedEv.id), isFalse);
    expect(axis.explicitDurationOf(untimedEv.id), isNull);

    // 单击已有卡片直接打开方案 4 全屏编辑页改名并保存
    await tester.tap(find.byKey(ValueKey<String>('periodItem-${untimedEv.id}')));
    await _settle(tester);
    expect(find.byType(ItemEditorPage), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('eventEditTitle')),
      '改写后速记',
    );
    await tester.tap(find.byKey(const Key('eventEditSave')));
    await _settle(tester);
    expect(find.byType(ItemEditorPage), findsNothing);
    expect(find.text('改写后速记'), findsOneWidget);

    // 右滑切换为已完成，再右滑切换回未完成
    await tester.timedDrag(
      find.byKey(ValueKey<String>('periodSwipe-${untimedEv.id}')),
      const Offset(260, 0),
      const Duration(milliseconds: 300),
    );
    await _settle(tester);
    expect(axis.isDone(untimedEv.id), isTrue);

    await tester.timedDrag(
      find.byKey(ValueKey<String>('periodSwipe-${untimedEv.id}')),
      const Offset(260, 0),
      const Duration(milliseconds: 300),
    );
    await _settle(tester);
    expect(axis.isDone(untimedEv.id), isFalse);

    await unmount(tester);
  });

  testWidgets('9. 底部导航栏左滑与右滑均可在「时间轴」与「文件栏」间切换（跳过「更多」）', (tester) async {
    final container = await pumpApp(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);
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

    // 1) 左滑：时间轴 -> 文件栏（不弹“更多”，不切三视图）
    await flingNav(-600);
    expect(container.read(mainNavTabProvider), MainNavTab.files);
    expect(find.byType(FileShelfView), findsOneWidget);
    expect(
      tester.widget<BottomNavBar>(find.byType(BottomNavBar)).currentIndex,
      BottomNavBar.filesIndex,
    );
    expect(
      container.read(timelineViewModeProvider),
      TimelineViewMode.timeline,
    );
    expect(find.byKey(const ValueKey<String>('moreMenuPanel')), findsNothing);

    // 2) 右滑：文件栏 -> 时间轴
    await flingNav(600);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);
    expect(find.byType(FileShelfView), findsNothing);
    expect(
      tester.widget<BottomNavBar>(find.byType(BottomNavBar)).currentIndex,
      BottomNavBar.timelineIndex,
    );

    // 3) 慢速右滑：时间轴 -> 文件栏
    await tester.timedDrag(
      find.byType(BottomNavBar),
      const Offset(45, 0),
      const Duration(milliseconds: 500),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.files);
    expect(find.byType(FileShelfView), findsOneWidget);

    // 4) 慢速左滑：文件栏 -> 时间轴
    await tester.timedDrag(
      find.byType(BottomNavBar),
      const Offset(-45, 0),
      const Duration(milliseconds: 500),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);
    expect(find.byType(FileShelfView), findsNothing);
    expect(
      container.read(timelineViewModeProvider),
      TimelineViewMode.timeline,
    );

    await unmount(tester);
  });

  testWidgets('10. 行为链去掉进度条与右滑完成，添加动作固定底部，6色色盘与同色选中边框一致', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    final repo = container.read(eventRepositoryProvider);
    await switchModeViaMore(tester, 'moreModeChain');

    // 页面内不再显示触发点增删改、模板入口与水平分段进度条
    expect(find.byKey(const Key('chainAddTriggerBtn')), findsNothing);
    expect(find.byKey(const Key('openChainTemplatesBtn')), findsNothing);
    expect(find.byKey(const Key('chainGlobalProgressBar')), findsNothing);
    expect(find.text('插入触发点'), findsNothing);
    expect(AppColors.eventPaletteArgb.length, 6);

    await addTriggerViaLeftDeck(tester, '起床后');
    final node = container
        .read(eventAxisProvider.notifier)
        .resolveDay(today)
        .nodes
        .first;

    // 每个触发点底部常驻虚线「添加动作…」入口，位于该触发点待办区底部
    final addActionFinder = find.byKey(ValueKey<String>('addAction-${node.id}'));
    expect(addActionFinder, findsOneWidget);

    await tester.tap(addActionFinder);
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('chainActionInput')),
      '喝温水',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);
    expect(find.text('喝温水'), findsOneWidget);
    expect(find.byType(Slidable), findsNothing);

    // 回车连写保持输入框激活，点确认或空白自动销毁空条目
    expect(find.byKey(const Key('chainActionInput')), findsOneWidget);
    await tester.tap(find.byKey(const Key('chainQuickAddConfirmBtn')));
    await _settle(tester);
    expect(find.byKey(const Key('chainActionInput')), findsNothing);

    final created = (await repo.getEventsForDate(today))
        .firstWhere((e) => e.title == '喝温水');
    expect(created.color, AppColors.eventPaletteArgb[0]);
    // 确认新建后「添加动作…」依然位于「喝温水」的下方（节点底部）
    expect(
      tester.getRect(addActionFinder).top,
      greaterThan(tester.getRect(find.text('喝温水')).bottom),
    );

    // 单击已有待办直接打开方案 4 全屏编辑页修改并保存
    await tester.tap(find.byKey(ValueKey<String>('chainActionTap-${created.id}')));
    await _settle(tester);
    expect(find.byType(ItemEditorPage), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('eventEditTitle')),
      '喝温水并拉伸',
    );
    await tester.tap(find.byKey(const Key('eventEditSave')));
    await _settle(tester);
    expect(find.byType(ItemEditorPage), findsNothing);

    final updated = (await repo.getEventsForDate(today))
        .firstWhere((e) => e.id == created.id);
    expect(updated.title, '喝温水并拉伸');
    expect(updated.color, AppColors.eventPaletteArgb[0]);
    expect(find.text('喝温水并拉伸'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('11. 贯穿细线行为链纵向展开全部触发点，「下一步」高亮，长按进入多选与批量移动整理模式', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    final repo = container.read(eventRepositoryProvider);
    final axis = container.read(eventAxisProvider.notifier);

    final node1 = axis.addTrigger(today, '晨间准备');
    final node2 = axis.addTrigger(today, '进入工作');
    final ev1 = Event.create(
      title: '洗漱',
      startTime: today.add(const Duration(hours: 8)),
      endTime: today.add(const Duration(hours: 8, minutes: 30)),
    );
    final ev2 = Event.create(
      title: '列今日清单',
      startTime: today.add(const Duration(hours: 9)),
      endTime: today.add(const Duration(hours: 9, minutes: 30)),
    );
    final ev3 = Event.create(
      title: '看邮件',
      startTime: today.add(const Duration(hours: 9, minutes: 30)),
      endTime: today.add(const Duration(hours: 10)),
    );
    await repo.createEvent(ev1);
    await repo.createEvent(ev2);
    await repo.createEvent(ev3);
    axis.bindEventToNode(today, node1.id, ev1.id);
    axis.bindEventToNode(today, node2.id, ev2.id);
    axis.bindEventToNode(today, node2.id, ev3.id);

    await switchModeViaMore(tester, 'moreModeChain');
    expect(find.text('晨间准备'), findsOneWidget);
    expect(find.text('进入工作'), findsOneWidget);
    expect(find.text('洗漱'), findsOneWidget);
    expect(find.text('列今日清单'), findsOneWidget);
    expect(find.byKey(Key('chainNextBadge-${ev1.id}')), findsOneWidget);

    // 勾选「洗漱」，「下一步」自动推进到「列今日清单」
    await tester.tap(find.byKey(ValueKey<String>('chainCheck-${ev1.id}')));
    await _settle(tester);
    expect(find.byKey(Key('chainNextBadge-${ev2.id}')), findsOneWidget);

    // 长按待办进入整理模式（多选 + 拖把 + 批量移动）
    await tester.longPress(
      find.byKey(ValueKey<String>('chainActionTap-${ev2.id}')),
    );
    await _settle(tester);
    expect(find.byKey(const Key('chainBatchTopBar')), findsOneWidget);
    expect(find.byKey(const Key('chainBatchActionBar')), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('chainDragHandle-${ev2.id}')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('chainBatchMoveBtn')));
    await _settle(tester);
    await tester.tap(find.byKey(ValueKey<String>('batchMoveTarget-${node1.id}')));
    await _settle(tester);

    final resolved = axis.resolveDay(today);
    final updatedNode1 = resolved.nodes.firstWhere((n) => n.id == node1.id);
    final updatedNode2 = resolved.nodes.firstWhere((n) => n.id == node2.id);
    expect(updatedNode1.eventIds, contains(ev2.id));
    expect(updatedNode2.eventIds, isNot(contains(ev2.id)));

    await unmount(tester);
  });

  testWidgets('12. 底部导航栏右侧「文件栏」独立入口保留右下角按钮，点「时间轴」切回并保留行为链于「更多」', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    expect(find.byKey(const ValueKey<String>('nav-文件栏')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('nav-文件栏')));
    await _settle(tester);

    expect(container.read(mainNavTabProvider), MainNavTab.files);
    expect(find.byType(FileShelfView), findsOneWidget);
    expect(find.byType(BehaviorChainView), findsNothing);
    expect(find.byKey(const Key('rightDrawerButton')), findsOneWidget);
    expect(
      tester.widget<BottomNavBar>(find.byType(BottomNavBar)).currentIndex,
      BottomNavBar.filesIndex,
    );

    await tester.tap(find.byKey(const ValueKey<String>('nav-时间轴')));
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);
    expect(find.byType(FileShelfView), findsNothing);

    await switchModeViaMore(tester, 'moreModeChain');
    expect(find.byType(BehaviorChainView), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('13. 分类面板支持右拖把重排顺序、编辑态右滑归档与恢复及面板直接上色', (tester) async {
    final container = await pumpApp(tester);
    final axis = container.read(eventAxisProvider.notifier);

    // 1) 时刻轴（时段视图）
    await switchModeViaMore(tester, 'moreModePeriod');
    await tester.timedDrag(
      find.byKey(const Key('swipeDeckContentGesture')),
      const Offset(240, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(
      find.byKey(const ValueKey<String>('nodeCategoryDeckPanel')),
      findsOneWidget,
    );
    // 常态无拖把与卡片 Slidable
    expect(find.byKey(const Key('nodeDeckReorderList')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('deckArchiveSwipe-period-morning')),
      findsNothing,
    );

    // 点击顶部编辑按钮进入编辑态
    await tester.tap(find.byKey(const Key('nodeDeckManageBtn')));
    await _settle(tester);
    expect(find.byKey(const Key('nodeDeckReorderList')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('deckUp-period-afternoon')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('deckDown-period-afternoon')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('deckDragHandle-period-morning')),
      findsOneWidget,
    );

    // 拖动右侧拖把把「上午」拖到「下午」之后
    final periodDragLoc = tester.getCenter(
      find.byKey(const ValueKey<String>('deckDragHandle-period-morning')),
    );
    final periodDrag = await tester.startGesture(periodDragLoc);
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 7; i++) {
      await periodDrag.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(milliseconds: 80));
    await periodDrag.up();
    await _settle(tester);
    expect(
      container
          .read(eventAxisProvider)
          .activePeriodSlots
          .map((s) => s.id)
          .toList(),
      <String>['period-afternoon', 'period-morning', 'period-evening'],
    );

    // 面板直接展开 6 色色盘上色
    await tester.tap(
      find.byKey(const ValueKey<String>('deckColorBtn-period-morning')),
    );
    await _settle(tester);
    expect(
      find.byKey(const ValueKey<String>('deckColorPalette-period-morning')),
      findsOneWidget,
    );
    final targetColor = AppColors.eventPaletteArgb[3];
    await tester.tap(
      find.byKey(
        ValueKey<String>('deckColorSwatch-period-morning-$targetColor'),
      ),
    );
    await _settle(tester);
    expect(
      container
          .read(eventAxisProvider)
          .periodSlots
          .firstWhere((s) => s.id == 'period-morning')
          .colorArgb,
      targetColor,
    );

    // 编辑态右滑归档「下午」，然后尝试归档全部时保留至少 1 个
    await tester.timedDrag(
      find.byKey(const ValueKey<String>('deckArchiveSwipe-period-afternoon')),
      const Offset(260, 0),
      const Duration(milliseconds: 300),
    );
    await _settle(tester);
    expect(
      container
          .read(eventAxisProvider)
          .activePeriodSlots
          .map((s) => s.id),
      isNot(contains('period-afternoon')),
    );
    expect(find.byKey(const Key('nodeDeckArchivedToggle')), findsOneWidget);
    expect(find.text('已归档 (1)'), findsOneWidget);

    await tester.timedDrag(
      find.byKey(const ValueKey<String>('deckArchiveSwipe-period-evening')),
      const Offset(260, 0),
      const Duration(milliseconds: 300),
    );
    await _settle(tester);
    await tester.timedDrag(
      find.byKey(const ValueKey<String>('deckArchiveSwipe-period-morning')),
      const Offset(260, 0),
      const Duration(milliseconds: 300),
    );
    await _settle(tester);
    // 至少保留 1 个活跃时段
    expect(
      container.read(eventAxisProvider).activePeriodSlots.length,
      1,
    );

    // 展开已归档区并恢复「下午」
    final archivedToggle = find.byKey(const Key('nodeDeckArchivedToggle'));
    await tester.ensureVisible(archivedToggle);
    await tester.tap(archivedToggle);
    await _settle(tester);
    await tester.tap(
      find.byKey(const ValueKey<String>('deckUnarchive-period-afternoon')),
    );
    await _settle(tester);
    expect(
      container
          .read(eventAxisProvider)
          .activePeriodSlots
          .map((s) => s.id),
      contains('period-afternoon'),
    );

    // 关闭时段面板并切到「行为链」测试事件轴分类
    await tester.tapAt(const Offset(390, 80));
    await _settle(tester);
    final node1 = axis.addTrigger(today, '晨起节点');
    final node2 = axis.addTrigger(today, '午休节点');
    await switchModeViaMore(tester, 'moreModeChain');
    await openChainDeck(tester);
    await tester.tap(find.byKey(const Key('nodeDeckManageBtn')));
    await _settle(tester);

    // 拖把重排触发点
    final nodeDragLoc = tester.getCenter(
      find.byKey(ValueKey<String>('deckDragHandle-${node1.id}')),
    );
    final nodeDrag = await tester.startGesture(nodeDragLoc);
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 7; i++) {
      await nodeDrag.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(milliseconds: 80));
    await nodeDrag.up();
    await _settle(tester);
    expect(
      axis.resolveDay(today).activeNodes.map((n) => n.id).toList(),
      <String>[node2.id, node1.id],
    );

    // 面板直接给触发点上色
    await tester.tap(
      find.byKey(ValueKey<String>('deckColorBtn-${node1.id}')),
    );
    await _settle(tester);
    final nodeColor = AppColors.eventPaletteArgb[2];
    await tester.tap(
      find.byKey(ValueKey<String>('deckColorSwatch-${node1.id}-$nodeColor')),
    );
    await _settle(tester);
    expect(
      axis
          .resolveDay(today)
          .nodes
          .firstWhere((n) => n.id == node1.id)
          .colorArgb,
      nodeColor,
    );

    // 编辑态右滑归档触发点，主轴隐藏，恢复后主轴复现
    await tester.timedDrag(
      find.byKey(ValueKey<String>('deckArchiveSwipe-${node1.id}')),
      const Offset(260, 0),
      const Duration(milliseconds: 300),
    );
    await _settle(tester);
    expect(
      axis.resolveDay(today).activeNodes.map((n) => n.id),
      isNot(contains(node1.id)),
    );

    final chainArchivedToggle = find.byKey(const Key('nodeDeckArchivedToggle'));
    await tester.ensureVisible(chainArchivedToggle);
    await tester.tap(chainArchivedToggle);
    await _settle(tester);
    await tester.tap(
      find.byKey(ValueKey<String>('deckUnarchive-${node1.id}')),
    );
    await _settle(tester);
    expect(
      axis.resolveDay(today).activeNodes.map((n) => n.id),
      contains(node1.id),
    );

    await unmount(tester);
  });

  testWidgets('14. 240dp 窄屏 1.6 倍率暗色主题下分类面板编辑态、色盘与已归档区零溢出', (
    tester,
  ) async {
    await pumpApp(tester, width: 240, scale: 1.6, themeMode: 'dark');
    await switchModeViaMore(tester, 'moreModePeriod');

    await tester.timedDrag(
      find.byKey(const Key('swipeDeckContentGesture')),
      const Offset(180, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('nodeDeckManageBtn')));
    await _settle(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(
      find.byKey(const ValueKey<String>('deckColorBtn-period-morning')),
    );
    await _settle(tester);
    expect(tester.takeException(), isNull);

    await tester.timedDrag(
      find.byKey(const ValueKey<String>('deckArchiveSwipe-period-afternoon')),
      const Offset(180, 0),
      const Duration(milliseconds: 300),
    );
    await _settle(tester);
    expect(tester.takeException(), isNull);
    // 等待撤销浮动提示条收起，避免遮挡底部已归档折叠开关
    await tester.pump(const Duration(seconds: 4));
    await _settle(tester);

    final archivedToggle = find.byKey(const Key('nodeDeckArchivedToggle'));
    await tester.ensureVisible(archivedToggle);
    await tester.tap(archivedToggle);
    await _settle(tester);
    expect(
      find.byKey(const ValueKey<String>('deckArchivedCard-period-afternoon')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await unmount(tester);
  });

  testWidgets('15. 跨日继承触发点骨架（只读派生日）点击「添加动作…」可正常唤起输入框并提交绑定', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    final axis = container.read(eventAxisProvider.notifier);
    final yesterday = today.subtract(const Duration(days: 1));
    axis.addTrigger(yesterday, '起床后');

    await switchModeViaMore(tester, 'moreModeChain');
    expect(find.byType(BehaviorChainView), findsOneWidget);

    // 确认 today 未写入持久化且两次 resolveDay 返回确定性 ID
    final firstResolve = axis.resolveDay(today);
    final secondResolve = axis.resolveDay(today);
    expect(firstResolve.inheritedFromDateKey, isNotNull);
    expect(firstResolve.activeNodes, hasLength(1));
    expect(
      firstResolve.activeNodes.first.id,
      secondResolve.activeNodes.first.id,
    );

    final inheritedNodeId = firstResolve.activeNodes.first.id;
    await tester.tap(find.byKey(ValueKey<String>('addAction-$inheritedNodeId')));
    await _settle(tester);

    final inputFinder = find.byKey(const Key('chainActionInput'));
    expect(inputFinder, findsOneWidget);
    final editable = tester.widget<EditableText>(
      find.descendant(of: inputFinder, matching: find.byType(EditableText)),
    );
    expect(editable.focusNode.hasFocus, isTrue);

    await tester.enterText(inputFinder, '喝一杯温水');
    await tester.tap(find.byKey(const Key('chainQuickAddConfirmBtn')));
    await _settle(tester);

    expect(find.text('喝一杯温水'), findsOneWidget);
    expect(
      axis.resolveDay(today).activeNodes.first.eventIds,
      hasLength(1),
    );

    await unmount(tester);
  });

  testWidgets('16. 时段/文件栏内容空白区与顶部标题栏支持左/右滑切换「时间轴 ⇄ 文件栏」且不冲突', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    // 1) 时段视图：右滑仍正常呼出左侧分类面板
    await switchModeViaMore(tester, 'moreModePeriod');
    await tester.timedDrag(
      find.byKey(const Key('swipeDeckContentGesture')),
      const Offset(240, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(
      find.byKey(const ValueKey<String>('nodeCategoryDeckPanel')),
      findsOneWidget,
    );
    await tester.tapAt(const Offset(390, 200));
    await _settle(tester);
    expect(
      find.byKey(const ValueKey<String>('nodeCategoryDeckPanel')),
      findsNothing,
    );

    // 2) 时段内容区左滑 -> 文件栏；文件栏内容区右滑 -> 时间轴
    await tester.timedDrag(
      find.byKey(const Key('swipeDeckContentGesture')),
      const Offset(-140, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.files);
    expect(find.byType(FileShelfView), findsOneWidget);

    await tester.timedDrag(
      find.byKey(const Key('fileShelfScroll')),
      const Offset(140, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);
    expect(find.byType(PeriodTimelineView), findsOneWidget);

    // 3) 顶部 WeekStrip 月份栏左滑 -> 文件栏；文件栏顶栏右滑 -> 时间轴
    await tester.timedDrag(
      find.byKey(const Key('weekStripHeaderSwipeArea')),
      const Offset(-100, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.files);
    expect(find.byType(FileShelfView), findsOneWidget);

    await tester.timedDrag(
      find.byKey(const Key('fileShelfHeaderSwipeArea')),
      const Offset(100, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);

    // 4) 收起周条后，精简日期栏顶栏左滑 -> 文件栏
    await tester.tap(find.byKey(const Key('collapseWeekStripBtn')));
    await _settle(tester);
    expect(find.byKey(const Key('compactDateHeaderSwipeArea')), findsOneWidget);
    await tester.timedDrag(
      find.byKey(const Key('compactDateHeaderSwipeArea')),
      const Offset(-100, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.files);

    await unmount(tester);
  });

  testWidgets('17. 左侧行为节点浮窗展开动画中左侧圆角实时跟手同步，无延迟直角跳变', (
    tester,
  ) async {
    await pumpApp(tester);
    await switchModeViaMore(tester, 'moreModeChain');

    await tester.tap(find.byKey(const Key('chainEmptyOpenDeckBtn')));

    final panelFinder = find.byKey(
      const ValueKey<String>('nodeCategoryDeckPanel'),
    );
    var sawDetachedIntermediateFrame = false;

    for (var frame = 0; frame < 35; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (panelFinder.evaluate().isEmpty) continue;

      final material = tester.widget<Material>(panelFinder);
      expect(material.animationDuration, Duration.zero);

      final expectedShape = material.shape! as RoundedRectangleBorder;
      final expectedRadius = expectedShape.borderRadius.resolve(
        TextDirection.ltr,
      );

      final physicalShape = tester.widget<PhysicalShape>(
        find
            .descendant(
              of: panelFinder,
              matching: find.byType(PhysicalShape),
            )
            .first,
      );
      final clipper = physicalShape.clipper as ShapeBorderClipper;
      final actualShape = clipper.shape as RoundedRectangleBorder;
      final actualRadius = actualShape.borderRadius.resolve(TextDirection.ltr);

      expect(actualRadius.topLeft.x, closeTo(expectedRadius.topLeft.x, 0.01));
      expect(
        actualRadius.bottomLeft.x,
        closeTo(expectedRadius.bottomLeft.x, 0.01),
      );
      expect(actualRadius.topRight.x, closeTo(expectedRadius.topRight.x, 0.01));
      expect(
        actualRadius.bottomRight.x,
        closeTo(expectedRadius.bottomRight.x, 0.01),
      );

      final dx = tester.getTopLeft(panelFinder).dx;
      if (dx >= 6.0) {
        if (dx < 11.8) {
          sawDetachedIntermediateFrame = true;
        }
        expect(actualRadius.topLeft.x, greaterThanOrEqualTo(20.0));
        expect(actualRadius.bottomLeft.x, greaterThanOrEqualTo(20.0));
      }
    }

    expect(sawDetachedIntermediateFrame, isTrue);

    final finalPhysical = tester.widget<PhysicalShape>(
      find
          .descendant(
            of: panelFinder,
            matching: find.byType(PhysicalShape),
          )
          .first,
    );
    final finalRadius =
        ((finalPhysical.clipper as ShapeBorderClipper).shape
                as RoundedRectangleBorder)
            .borderRadius
            .resolve(TextDirection.ltr);
    expect(finalRadius.topLeft.x, closeTo(24.0, 0.01));
    expect(finalRadius.bottomLeft.x, closeTo(24.0, 0.01));
    expect(finalRadius.topRight.x, closeTo(24.0, 0.01));
    expect(finalRadius.bottomRight.x, closeTo(24.0, 0.01));

    await unmount(tester);
  });

  testWidgets('18. 行为链未归入日程移入右侧栏，支持 A+B 分情况归入、撤销与角标联动', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    final repo = container.read(eventRepositoryProvider);
    final axis = container.read(eventAxisProvider.notifier);

    final ev1 = Event.create(
      title: '显式定时评审',
      startTime: today.add(const Duration(hours: 10)),
      endTime: today.add(const Duration(hours: 11)),
    );
    final ev2 = Event.create(
      title: '无时间速记一',
      startTime: today.add(const Duration(hours: 14)),
      endTime: today.add(const Duration(hours: 15)),
    );
    final ev3 = Event.create(
      title: '无时间速记二',
      startTime: today.add(const Duration(hours: 16)),
      endTime: today.add(const Duration(hours: 17)),
    );
    await repo.createEvent(ev1);
    await repo.createEvent(ev2);
    await repo.createEvent(ev3);
    axis.setExplicitTime(ev1.id, true);
    axis.setEventDone(ev1.id, true);

    await switchModeViaMore(tester, 'moreModeChain');

    // 主轴不再显示「未归入触发点」，左侧面板也不再显示「未归入日程」
    expect(find.text('未归入触发点'), findsNothing);
    await openChainDeck(tester);
    expect(find.text('未归入日程'), findsNothing);
    await tester.tapAt(const Offset(390, 80));
    await _settle(tester);

    // 角标显示 3 条待归入
    expect(
      find.descendant(
        of: find.byKey(const Key('rightDrawerBadge')),
        matching: find.text('3'),
      ),
      findsOneWidget,
    );

    // 0 触发点时打开右侧栏：展示新建触发点引导，然后创建第 1 个触发点
    await tester.tap(find.byKey(const Key('rightDrawerButton')));
    await _settle(tester);
    expect(find.byKey(const Key('rightDrawerNoNodesGuide')), findsOneWidget);
    expect(find.text('10:00'), findsOneWidget);
    expect(find.text('14:00'), findsNothing);

    await tester.tap(find.byKey(const Key('rightDrawerCreateFirstNodeBtn')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('chainNodeNameInput')),
      '晨间流程',
    );
    await tester.tap(find.byKey(const Key('chainNodeSaveBtn')));
    await _settle(tester);

    // 单触发点（单分类）自动进入直入提示：点击卡片 1 步直接归入
    expect(find.byKey(const Key('rightDrawerSingleTargetHint')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey<String>('rightDrawerUnboundCard-${ev1.id}')));
    await _settle(tester);

    expect(
      find.byKey(ValueKey<String>('rightDrawerUnboundCard-${ev1.id}')),
      findsNothing,
    );
    expect(
      axis.resolveDay(today).activeNodes.first.eventIds,
      contains(ev1.id),
    );

    // 点击撤销：仅移出节点并恢复到待归入，保留原有完成态与显式时刻
    await tester.tap(find.byKey(const Key('rightDrawerUndoBtn')));
    await _settle(tester);
    expect(
      find.byKey(ValueKey<String>('rightDrawerUnboundCard-${ev1.id}')),
      findsOneWidget,
    );
    expect(axis.isDone(ev1.id), isTrue);
    expect(axis.hasExplicitTime(ev1.id), isTrue);

    // 新建第 2 个触发点进入多分类场景（默认取消锁定或先验证 A 模式）
    final node2 = axis.addTrigger(today, '工作推进');
    await _settle(tester);
    final node1 = axis.resolveDay(today).activeNodes.first;
    expect(find.byKey(const Key('rightDrawerMultiTargetCard')), findsOneWidget);

    // A 模式：未锁定目标时，点击卡片原地展开触发点胶囊，点选后归入
    await tester.tap(find.byKey(ValueKey<String>('rightDrawerUnboundCard-${ev1.id}')));
    await _settle(tester);
    expect(
      find.byKey(ValueKey<String>('rightDrawerInlineChooser-${ev1.id}')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(ValueKey<String>('rightDrawerInlineBind-${ev1.id}-${node1.id}')),
    );
    await _settle(tester);
    expect(
      find.byKey(ValueKey<String>('rightDrawerUnboundCard-${ev1.id}')),
      findsNothing,
    );

    // B 模式：顶部点选锁定「工作推进」，连点其余两条直接归入
    await tester.tap(
      find.byKey(ValueKey<String>('rightDrawerTargetChip-${node2.id}')),
    );
    await _settle(tester);
    await tester.tap(find.byKey(ValueKey<String>('rightDrawerUnboundCard-${ev2.id}')));
    await _settle(tester);
    expect(
      find.byKey(ValueKey<String>('rightDrawerUnboundCard-${ev2.id}')),
      findsNothing,
    );

    // 再次点击顶部已选目标取消锁定，恢复 A 模式展开选择
    await tester.tap(
      find.byKey(ValueKey<String>('rightDrawerTargetChip-${node2.id}')),
    );
    await _settle(tester);
    await tester.tap(find.byKey(ValueKey<String>('rightDrawerUnboundCard-${ev3.id}')));
    await _settle(tester);
    expect(
      find.byKey(ValueKey<String>('rightDrawerInlineChooser-${ev3.id}')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(ValueKey<String>('rightDrawerInlineBind-${ev3.id}-${node2.id}')),
    );
    await _settle(tester);

    // 全部归入后右侧栏显示完成空态，关闭后角标消失且主轴展示已归入的动作
    expect(find.byKey(const Key('rightDrawerAllAssignedEmpty')), findsOneWidget);
    await tester.tap(find.byKey(const Key('closeRightDrawer')));
    await _settle(tester);
    expect(find.byKey(const Key('rightDrawerBadge')), findsNothing);
    expect(find.text('显式定时评审'), findsOneWidget);
    expect(find.text('无时间速记一'), findsOneWidget);
    expect(find.text('无时间速记二'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('19. 240dp 窄屏 1.6 倍率暗色主题下行为链右侧栏与展开选择胶囊零溢出', (
    tester,
  ) async {
    final container = await pumpApp(
      tester,
      width: 240,
      scale: 1.6,
      themeMode: 'dark',
    );
    final repo = container.read(eventRepositoryProvider);
    final axis = container.read(eventAxisProvider.notifier);

    axis.addTrigger(today, '很长的早间触发点名称');
    axis.addTrigger(today, '下午深度学习节点');
    final ev = Event.create(
      title: '在窄屏大字号下检查待归入日程与展开标签是否溢出',
      startTime: today.add(const Duration(hours: 11)),
      endTime: today.add(const Duration(hours: 12)),
    );
    await repo.createEvent(ev);
    axis.setExplicitTime(ev.id, true);

    await switchModeViaMore(tester, 'moreModeChain');
    await tester.tap(find.byKey(const Key('rightDrawerButton')));
    await _settle(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(ValueKey<String>('rightDrawerUnboundCard-${ev.id}')));
    await _settle(tester);
    expect(
      find.byKey(ValueKey<String>('rightDrawerInlineChooser-${ev.id}')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await unmount(tester);
  });

  testWidgets('20. 默认 24h 时间轴内容区（空白区/事件块/短距慢滑）支持左滑切至文件栏，周条与双指缩放不冲突', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    final repo = container.read(eventRepositoryProvider);
    final seeded = Event.create(
      title: '晨间会议',
      startTime: today.add(const Duration(hours: 9)),
      endTime: today.add(const Duration(hours: 10)),
    );
    await repo.createEvent(seeded);
    await _settle(tester);

    final bodyState = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    bodyState.jumpToOffset(9 * 60 * bodyState.heightPerMinute - 40);
    await _settle(tester);
    expect(find.text('晨间会议'), findsOneWidget);

    // 1) 24h 时间轴空白区快速/普通左滑 -> 文件栏，文件栏右滑 -> 24h 时间轴
    await tester.timedDrag(
      find.byType(CalendarBody),
      const Offset(-140, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.files);
    expect(find.byType(FileShelfView), findsOneWidget);

    await tester.timedDrag(
      find.byKey(const Key('fileShelfScroll')),
      const Offset(140, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);
    expect(find.byType(CalendarBody), findsOneWidget);

    // 2) 短距慢速左滑（64dp / 450ms）也可可靠切换至文件栏
    await tester.timedDrag(
      find.byType(CalendarBody),
      const Offset(-64, 0),
      const Duration(milliseconds: 450),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.files);

    await tester.timedDrag(
      find.byKey(const Key('fileShelfScroll')),
      const Offset(140, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);

    // 3) 从事件块上左滑也可切至文件栏
    final eventFinder = find.text('晨间会议');
    expect(eventFinder, findsOneWidget);
    await tester.timedDrag(
      eventFinder,
      const Offset(-140, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.files);

    await tester.timedDrag(
      find.byKey(const Key('fileShelfScroll')),
      const Offset(140, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);

    // 4) 顶部 WeekStrip 日期格横滑仍只切日，不误切文件栏
    final beforeDay = container.read(currentDateProvider);
    await tester.timedDrag(
      find.byKey(ValueKey<int>(beforeDay.difference(DateTime(2000, 1, 1)).inDays)),
      const Offset(-90, 0),
      const Duration(milliseconds: 250),
    );
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);
    expect(container.read(currentDateProvider), isNot(beforeDay));

    // 5) 双指横向张开/捏合缩放时间轴时不误触发切换文件栏
    final bodyCenter = tester.getCenter(find.byType(CalendarBody));
    final p1 = await tester.startGesture(bodyCenter - const Offset(20, 0));
    final p2 = await tester.startGesture(bodyCenter + const Offset(20, 0));
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 6; i++) {
      await p1.moveBy(const Offset(-15, 0));
      await p2.moveBy(const Offset(-10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await p1.up();
    await p2.up();
    await _settle(tester);
    expect(container.read(mainNavTabProvider), MainNavTab.timeline);
    expect(find.byType(CalendarBody), findsOneWidget);

    await unmount(tester);
  });
}
