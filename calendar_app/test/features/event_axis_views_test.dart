import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_axis_models.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/widgets/behavior_chain_view.dart';
import 'package:calendar_app/features/calendar/widgets/period_timeline_view.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  testWidgets('1. 「更多」面板支持三视图切换且保留设置入口', (tester) async {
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

    // 切到时段：可见刻度既有会议，并原地创建一条下午安排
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

    // 切到行为链：未归类日程区应立即可见前两视图的数据
    await switchModeViaMore(tester, 'moreModeChain');
    expect(find.text('刻度既有会议'), findsOneWidget);
    expect(find.text('时段写入任务'), findsOneWidget);

    // 在行为链新增触发点并连续写入动作（建触发点后自动聚焦第 1 条动作输入框）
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

    // 勾选行为链动作完成，切回时段视图应同步可见且同为完成态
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

    // 仓库中也完整保存三条数据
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

    // 切换到明天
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

  testWidgets('5. 暗色主题与 1.6 倍率 / 240dp 窄屏下三视图与更多面板零溢出', (tester) async {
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
}
