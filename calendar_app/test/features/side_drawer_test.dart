import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/pages/day_view_page.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/event_action_bar.dart';
import 'package:calendar_app/features/calendar/widgets/event_block.dart';
import 'package:calendar_app/features/calendar/widgets/event_edit_sheet.dart';
import 'package:calendar_app/features/calendar/widgets/side_drawer.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// D52 侧边栏：左上角入口拉出全屏高度抽屉，抽屉内的密度／主题改动即时生效。

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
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

  /// 两条 1 小时的块，分别落在 08:00／14:00（用 jumpToOffset 决定谁进视口）
  Future<void> seed() async {
    final repo = DriftEventRepository(db);
    for (final hour in <int>[8, 14]) {
      await repo.createEvent(
        Event.create(
          title: 'H$hour',
          startTime: today.add(Duration(hours: hour)),
          endTime: today.add(Duration(hours: hour + 1)),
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

  Future<void> openDrawer(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('drawerMenu')));
    await settle(tester);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  }

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(DayViewPage)));

  /// 把视口滚到 08:00，块一定在屏幕内（不依赖用例运行的真实时钟）
  Future<void> scrollToEight(WidgetTester tester) async {
    final state = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    state.jumpToOffset(8 * 60 * state.heightPerMinute);
    await settle(tester);
  }

  double tallestBlockHeight(WidgetTester tester) => tester
      .widgetList<EventBlock>(find.byType(EventBlock))
      .map((w) => w.height)
      .fold(0.0, (a, b) => a > b ? a : b);

  testWidgets('左上角入口＝拉出全屏高度抽屉，日期头与「回到今天」就位（D52）', (tester) async {
    await seed();
    await pumpHome(tester);
    expect(find.byType(SideDrawer), findsNothing);

    await openDrawer(tester);

    expect(find.byType(SideDrawer), findsOneWidget);
    // 全屏高度：抽屉从屏幕顶（y=0，含状态栏）铺到底
    final rect = tester.getRect(find.byType(SideDrawer));
    expect(rect.top, 0);
    expect(
      rect.bottom,
      tester.view.physicalSize.height / tester.view.devicePixelRatio,
    );
    expect(
      find.text('${today.month}月${today.day}日 ${TimeUtils.weekdayFull(today)}'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('drawerToday')));
    await settle(tester);
    expect(find.byType(SideDrawer), findsNothing);
    await unmount(tester);
  });

  testWidgets('当前日记录默认收起，展开后选择关闭抽屉并显示操作条', (tester) async {
    await seed();
    await pumpHome(tester);
    await openDrawer(tester);
    final events = await DriftEventRepository(db).getEventsForDate(today);
    final event = events.first;
    final record = find.byKey(Key('record-${event.id}'));
    expect(record.hitTestable(), findsNothing);
    await tester.tap(find.byKey(const Key('dayRecords')));
    await settle(tester);
    await tester.ensureVisible(record);
    await settle(tester);
    expect(record.hitTestable(), findsOneWidget);
    await tester.tap(record);
    await settle(tester);
    expect(find.byType(SideDrawer), findsNothing);
    expect(
      tester.widget<EventActionBar>(find.byType(EventActionBar)).event.id,
      event.id,
    );
    expect(find.byType(EventEditSheet), findsNothing);
    await tester.tap(find.byKey(const Key('closeEventActions')));
    await settle(tester);
    expect(find.byType(EventActionBar), findsNothing);
    await unmount(tester);
  });

  testWidgets('列表尾部编辑打开对应记录，不误触选择', (tester) async {
    await seed();
    await pumpHome(tester);
    await openDrawer(tester);
    await tester.tap(find.byKey(const Key('dayRecords')));
    await settle(tester);
    final event = (await DriftEventRepository(db).getEventsForDate(today)).last;
    final edit = find.byKey(Key('edit-${event.id}'));
    await tester.ensureVisible(edit);
    await settle(tester);
    await tester.tap(edit);
    await settle(tester);
    expect(find.byType(SideDrawer), findsNothing);
    expect(
      tester.widget<EventEditSheet>(find.byType(EventEditSheet)).event.id,
      event.id,
    );
    expect(find.byType(EventActionBar), findsNothing);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('空日期的记录列表明确显示空态', (tester) async {
    await pumpHome(tester);
    await openDrawer(tester);
    await tester.tap(find.byKey(const Key('dayRecords')));
    await settle(tester);
    expect(find.text('当天暂无记录'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('抽屉切「暗」＝主题立即生效并回写 prefs（D52）', (tester) async {
    await seed();
    await pumpHome(tester);
    await openDrawer(tester);

    await tester.tap(find.text('暗'));
    await settle(tester);

    expect(prefs.getString('calendar_app_themeMode'), 'dark');
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    await unmount(tester);
  });

  testWidgets('抽屉切「紧凑」＝时间轴密度换档并落到 CalendarBody（D52）', (tester) async {
    await seed();
    await pumpHome(tester);
    await scrollToEight(tester);
    final standardHeight = tallestBlockHeight(tester);
    expect(standardHeight, greaterThan(0));

    await openDrawer(tester);
    await tester.tap(find.text('紧凑'));
    await settle(tester);
    await scrollToEight(tester);

    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    expect(container(tester).read(zoomLevelProvider), AppConstants.denseZoom);
    expect(body.heightPerMinute, AppConstants.denseZoom);
    expect(tallestBlockHeight(tester), lessThan(standardHeight));
    // 抽屉不因改密度而关闭
    expect(find.byType(SideDrawer), findsOneWidget);
    await unmount(tester);
  });
}
