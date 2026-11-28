import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/core/widgets/ui_scale.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/pages/day_view_page.dart';
import 'package:calendar_app/features/calendar/widgets/bottom_nav_bar.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/event_action_bar.dart';
import 'package:calendar_app/features/calendar/widgets/event_block.dart';
import 'package:calendar_app/features/calendar/widgets/inline_input_card.dart';
import 'package:calendar_app/features/calendar/widgets/right_drawer.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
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

  Future<void> pumpHome(
    WidgetTester tester, {
    double scale = 1.0,
    Size surface = const Size(412, 915),
  }) async {
    await tester.binding.setSurfaceSize(surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: MediaQuery(
          data: MediaQueryData(
            size: surface,
            textScaler: TextScaler.linear(scale),
          ),
          child: const CalendarApp(),
        ),
      ),
    );
    await _settle(tester);
  }

  Future<void> unmount(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  }

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(DayViewPage)));

  testWidgets('今天默认进入时按钮常驻右下角，点击拉出全屏高度右侧列表并可关闭', (tester) async {
    await pumpHome(tester);

    final button = find.byKey(const Key('rightDrawerButton'));
    expect(find.byType(RightDrawerButton), findsOneWidget);
    expect(button, findsOneWidget);
    final btnRect = tester.getRect(button);
    final navRect = tester.getRect(find.byType(BottomNavBar));
    expect(btnRect.width, greaterThanOrEqualTo(48 - 0.01));
    expect(btnRect.height, greaterThanOrEqualTo(48 - 0.01));
    // 「回今天」隐藏时，按钮贴近右下角、位于底栏之上
    expect(navRect.top - btnRect.bottom, lessThan(24));

    // 点击按钮从右侧拉出独立 endDrawer（全屏高，包含空态基础列表框架）
    await tester.tap(button);
    await _settle(tester);
    final drawer = find.byKey(const Key('rightDrawer'));
    expect(find.byType(RightDrawer), findsOneWidget);
    expect(drawer, findsOneWidget);
    expect(find.text('快捷列表'), findsOneWidget);
    expect(find.text('暂无列表项'), findsOneWidget);
    final drawerRect = tester.getRect(drawer);
    expect(drawerRect.top, 0);
    expect(drawerRect.bottom, 915);
    expect(drawerRect.right, 412);

    // 点关闭按钮收起右侧抽屉
    await tester.tap(find.byKey(const Key('closeRightDrawer')));
    await _settle(tester);
    expect(find.byKey(const Key('rightDrawer')), findsNothing);

    await unmount(tester);
  });

  for (final scale in <double>[0.9, 1.8]) {
    testWidgets('缩放 $scale：切到非今天时按钮自动顶在「回今天」正上方，两者命中均 ≥48dp', (tester) async {
      await pumpHome(tester, scale: scale);

      final c = container(tester);
      c.read(currentDateProvider.notifier).state = today.subtract(
        const Duration(days: 5),
      );
      await _settle(tester);

      final rightBtn = find.byKey(const Key('rightDrawerButton'));
      final backBtn = find.byKey(const Key('backToNowButton'));
      expect(rightBtn, findsOneWidget);
      expect(backBtn, findsOneWidget);

      final rightRect = tester.getRect(rightBtn);
      final backRect = tester.getRect(backBtn);
      final target = UiScale.minTouchTargetOf(tester.element(rightBtn));
      expect(rightRect.width, greaterThanOrEqualTo(48 - 0.01));
      expect(rightRect.height, greaterThanOrEqualTo(48 - 0.01));
      expect(tester.getSize(rightBtn).width, greaterThanOrEqualTo(target - 0.01));
      expect(backRect.width, greaterThanOrEqualTo(48 - 0.01));
      expect(backRect.height, greaterThanOrEqualTo(48 - 0.01));
      expect(rightRect.bottom, lessThan(backRect.top));
      expect(rightRect.right, closeTo(backRect.right, 0.5));
      expect(rightRect.overlaps(backRect), isFalse);
      expect(tester.takeException(), isNull);

      await unmount(tester);
    });
  }

  testWidgets('内联输入态与选中事件操作条态自动收起按钮，退出后恢复显示', (tester) async {
    final now = DateTime.now();
    final startMin = ((TimeUtils.minutesOfDay(now) ~/ 30) * 30 - 60).clamp(
      0,
      1380,
    );
    final start = today.add(Duration(minutes: startMin));
    await DriftEventRepository(db).createEvent(
      Event.create(
        title: '评审',
        startTime: start,
        endTime: start.add(const Duration(hours: 1)),
      ),
    );
    await pumpHome(tester);
    expect(find.byKey(const Key('rightDrawerButton')), findsOneWidget);

    // 1. 长按原地松手选中事件出现操作条 → 右下角按钮收起（破局 B）
    final hold = await tester.startGesture(tester.getCenter(find.byType(EventBlock)));
    await tester.pump(
      AppConstants.longPressDragDuration + const Duration(milliseconds: 60),
    );
    await hold.up();
    await _settle(tester);
    expect(find.byType(EventActionBar), findsOneWidget);
    expect(find.byKey(const Key('rightDrawerButton')), findsNothing);

    // 取消选中 → 按钮恢复
    await tester.tap(find.byKey(const Key('closeEventActions')));
    await _settle(tester);
    expect(find.byKey(const Key('rightDrawerButton')), findsOneWidget);

    // 2. 点空白槽开启内联输入 → 右下角按钮收起
    final bodyRect = tester.getRect(find.byType(CalendarBody));
    await tester.tapAt(bodyRect.bottomCenter - const Offset(0, 60));
    await _settle(tester);
    expect(find.byType(InlineInputCard), findsOneWidget);
    expect(find.byKey(const Key('rightDrawerButton')), findsNothing);

    // 空内容点完成退出输入 → 按钮恢复
    await tester.tap(find.byKey(const Key('inlineSubmit')));
    await _settle(tester);
    expect(find.byKey(const Key('rightDrawerButton')), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('禁用右边缘手势拉抽屉，开启时间轴左右滑设置后左滑仍顺畅切到次日', (tester) async {
    await prefs.setBool('calendar_app_timelineSwipeDayEnabled', true);
    await pumpHome(tester);

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.endDrawerEnableOpenDragGesture, isFalse);

    final bodyRect = tester.getRect(find.byType(CalendarBody));
    final from = Offset(bodyRect.right - 6, bodyRect.center.dy);
    final gesture = await tester.startGesture(from);
    await tester.pump();
    for (var i = 1; i <= 6; i++) {
      await gesture.moveBy(Offset(-bodyRect.width * 0.85 / 6, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await _settle(tester);

    expect(find.byKey(const Key('rightDrawer')), findsNothing);
    expect(
      TimeUtils.dayStartOf(container(tester).read(currentDateProvider)),
      today.add(const Duration(days: 1)),
    );

    await unmount(tester);
  });
}
