import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/models/settings_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/pages/day_view_page.dart';
import 'package:calendar_app/features/calendar/widgets/bottom_nav_bar.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/settings/pages/settings_page.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/inline_input_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:calendar_app/providers/settings_provider.dart';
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

  Future<void> pumpApp(WidgetTester tester, {double scale = 1.0}) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: MediaQuery(
          data: MediaQueryData(
            size: const Size(412, 915),
            textScaler: TextScaler.linear(scale),
          ),
          child: const CalendarApp(),
        ),
      ),
    );
    await _settle(tester);
  }

  testWidgets('T52：底栏「更多」弹出菜单，跳转设置页后「更多」高亮，点击「时间轴」或返回钮回日视图', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.byType(DayViewPage), findsOneWidget);
    expect(find.byType(SettingsPage), findsNothing);

    // 1. 点“更多”弹出面板并激活“更多”高亮，点关闭钮可收起
    await tester.tap(find.byKey(const ValueKey<String>('nav-更多')));
    await _settle(tester);
    expect(find.byKey(const ValueKey<String>('moreMenuPanel')), findsOneWidget);
    expect(
      tester.widget<BottomNavBar>(find.byType(BottomNavBar)).moreActive,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey<String>('closeMoreMenu')));
    await _settle(tester);
    expect(find.byKey(const ValueKey<String>('moreMenuPanel')), findsNothing);
    expect(
      tester.widget<BottomNavBar>(find.byType(BottomNavBar)).moreActive,
      isFalse,
    );
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey<String>('nav-时间轴')))
          .flagsCollection
          .isSelected
          .name,
      'isTrue',
    );

    // 2. 通过“更多 -> 设置”跳转设置页
    await _openSettings(tester);
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(
      tester.widget<BottomNavBar>(find.byType(BottomNavBar)).currentIndex,
      BottomNavBar.moreIndex,
    );
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey<String>('nav-更多')))
          .flagsCollection
          .isSelected
          .name,
      'isTrue',
    );

    // 3. 在设置页点击“更多”仍弹出菜单并提示“当前正在设置页”
    await tester.tap(find.byKey(const ValueKey<String>('nav-更多')));
    await _settle(tester);
    expect(find.text('当前正在设置页'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('closeMoreMenu')));
    await _settle(tester);

    // 4. 点击“时间轴”返回日视图，再次进入后点击顶部返回按钮也可返回
    await tester.tap(find.byKey(const ValueKey<String>('nav-时间轴')));
    await _settle(tester);
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.byType(DayViewPage), findsOneWidget);

    await _openSettings(tester);
    expect(find.byType(SettingsPage), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('settingsBackButton')));
    await _settle(tester);
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.byType(DayViewPage), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('T17/T70/D75：默认时长支持步进与数值输入，固定粒度改 5 分钟后点空白槽默认创建 5 分钟', (
    tester,
  ) async {
    await pumpApp(tester);
    await _openSettings(tester);

    // 步进减 5 分钟：60 -> 55
    await tester.tap(find.byKey(const Key('settingsDurationMinus')));
    await _settle(tester);
    expect(find.text('默认时长：55 分钟'), findsOneWidget);
    expect(AppSettings.load(prefs).defaultDurationMinutes, 55);

    // 数值输入：非法值拦截，合法值 45 即时回写
    await tester.tap(find.byKey(const Key('settingsDurationInputButton')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('settingsDurationInputField')),
      '3',
    );
    await tester.tap(find.byKey(const Key('settingsDurationInputConfirm')));
    await _settle(tester);
    expect(find.text('请输入 5 到 120 之间的整数'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('settingsDurationInputField')),
      '45',
    );
    await tester.tap(find.byKey(const Key('settingsDurationInputConfirm')));
    await _settle(tester);
    expect(find.text('默认时长：45 分钟'), findsOneWidget);
    expect(AppSettings.load(prefs).defaultDurationMinutes, 45);

    // 切换到固定粒度并改为 5 分钟
    await tester.tap(find.text('固定粒度'));
    await _settle(tester);
    await tester.tap(find.text('5'));
    await _settle(tester);
    expect(AppSettings.load(prefs).snapGranularity, 'fixed');
    expect(AppSettings.load(prefs).fixedSnapMinutes, 5);

    // 返回日视图并点空白槽，按当前 5 分钟颗粒度默认创建 5 分钟选区（D75）
    await tester.tap(find.byKey(const ValueKey<String>('nav-时间轴')));
    await _settle(tester);
    final bodyRect = tester.getRect(find.byType(CalendarBody));
    await tester.tapAt(bodyRect.center);
    await _settle(tester);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DayViewPage)),
    );
    expect(container.read(inlineInputProvider)?.selection.durationInMinutes, 5);
    await unmount(tester);
  });

  testWidgets('T17：吸附粒度、自定义范围、密度档位与主题改后即时持久化并联动', (tester) async {
    await pumpApp(tester);
    await _openSettings(tester);

    // 出厂默认跟随缩放；先切到固定粒度并改 15 分钟
    await tester.tap(find.text('固定粒度'));
    await _settle(tester);
    await tester.tap(find.text('15'));
    await _settle(tester);
    expect(AppSettings.load(prefs).fixedSnapMinutes, 15);

    // 切回跟随缩放，固定粒度选项收起
    await tester.tap(find.text('跟随缩放'));
    await _settle(tester);
    expect(AppSettings.load(prefs).snapGranularity, 'zoom_based');
    expect(find.byKey(const Key('settingsFixedSnap')), findsNothing);

    // 切换自定义时间轴范围并调整起始小时
    await tester.tap(find.text('自定义'));
    await _settle(tester);
    expect(AppSettings.load(prefs).timelineRange, 'custom');
    await tester.tap(find.byKey(const Key('settingsStartHourPlus')));
    await _settle(tester);
    expect(AppSettings.load(prefs).customStartHour, 9);

    // 切换紧凑密度 23dp 并持久化
    await tester.ensureVisible(find.text('紧凑 23dp'));
    await _settle(tester);
    await tester.tap(find.text('紧凑 23dp'));
    await _settle(tester);
    expect(AppSettings.load(prefs).zoomLevel, AppConstants.denseZoom);

    // 默认关闭时间轴左右滑动切换日期；打开后即时持久化并联动 CalendarBody
    expect(AppSettings.load(prefs).timelineSwipeDayEnabled, isFalse);
    final swipeSwitch = find.byKey(const Key('settingsTimelineSwipeDay'));
    await tester.ensureVisible(swipeSwitch);
    await _settle(tester);
    await tester.tap(swipeSwitch);
    await _settle(tester);
    expect(AppSettings.load(prefs).timelineSwipeDayEnabled, isTrue);

    // 切换暗色主题并即时生效
    await tester.ensureVisible(find.text('暗色'));
    await _settle(tester);
    await tester.tap(find.text('暗色'));
    await _settle(tester);
    expect(AppSettings.load(prefs).themeMode, 'dark');
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsPage)),
    );
    expect(container.read(zoomLevelProvider), AppConstants.denseZoom);
    expect(
      container.read(settingsProvider).timelineSwipeDayEnabled,
      isTrue,
    );

    // 返回时间轴确认开关已即时生效到 CalendarBody
    await tester.tap(find.byKey(const ValueKey<String>('nav-时间轴')));
    await _settle(tester);
    expect(
      tester.widget<CalendarBody>(find.byType(CalendarBody)).swipeDayEnabled,
      isTrue,
    );
    await unmount(tester);
  });

  testWidgets('T18（预览/复制）：导出 JSON 展示完整快照包含已建记录', (tester) async {
    final repo = DriftEventRepository(db);
    await repo.createEvent(
      Event.create(
        title: '导出校验事件',
        startTime: today.add(const Duration(hours: 10)),
        endTime: today.add(const Duration(hours: 11)),
      ),
    );

    await pumpApp(tester);
    await _openSettings(tester);

    final exportTile = find.byKey(const Key('settingsExportJson'));
    await tester.scrollUntilVisible(exportTile, 200);
    await _settle(tester);
    await tester.tap(exportTile);
    await _settle(tester);

    final preview = tester.widget<SelectableText>(
      find.byKey(const Key('exportJsonPreview')),
    );
    expect(preview.data, contains('"schemaVersion"'));
    expect(preview.data, contains('导出校验事件'));
    await unmount(tester);
  });

  testWidgets('§20.1：设置页「开源许可」入口可打开标准 LicensePage', (tester) async {
    await pumpApp(tester);
    await _openSettings(tester);

    final licenses = find.byKey(const Key('settingsLicenses'));
    await tester.scrollUntilVisible(licenses, 200);
    await _settle(tester);
    await tester.tap(licenses);
    await _settle(tester);

    expect(find.byType(LicensePage), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('§6.4：自定义时间轴显示范围（09:00–22:00）真实裁剪高度且点击偏移准确', (tester) async {
    await pumpApp(tester);
    await _openSettings(tester);

    // 开启自定义显示范围并将起始小时从 08:00 调整为 09:00
    await tester.tap(find.text('自定义'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('settingsStartHourPlus')));
    await _settle(tester);

    // 返回日视图：验证 CalendarBody 已应用 startHour=9, endHour=22，总高 = 13h
    await tester.tap(find.byKey(const ValueKey<String>('nav-时间轴')));
    await _settle(tester);
    final bodyWidget = tester.widget<CalendarBody>(find.byType(CalendarBody));
    expect(bodyWidget.startHour, 9);
    expect(bodyWidget.endHour, 22);
    final bodyState = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    expect(
      bodyState.dayOffset,
      closeTo(13 * 60 * bodyState.heightPerMinute, 0.5),
    );

    // 滚到顶部（09:00）并点击 15 分钟处，创建的选区起点应为 09:00（而非 00:00）
    bodyState.jumpToOffset(0);
    await _settle(tester);
    final rect = tester.getRect(find.byType(CalendarBody));
    await tester.tapAt(
      Offset(rect.center.dx, rect.top + 15 * bodyState.heightPerMinute),
    );
    await _settle(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(DayViewPage)),
    );
    expect(
      container.read(inlineInputProvider)?.selection.startDateTime,
      today.add(const Duration(hours: 9)),
    );
    await unmount(tester);
  });

  for (final scale in <double>[0.9, 1.8]) {
    testWidgets('T70：设置页关键交互控件在 scale=$scale 下屏幕命中高度 ≥48dp', (
      tester,
    ) async {
      await pumpApp(tester, scale: scale);
      await _openSettings(tester);

      await tester.tap(find.text('固定粒度'));
      await _settle(tester);
      for (final key in const <Key>[
        Key('settingsDurationInputButton'),
        Key('settingsDurationMinus'),
        Key('settingsDurationPlus'),
        Key('settingsSnapMode'),
        Key('settingsFixedSnap'),
        Key('settingsTimelineSwipeDay'),
      ]) {
        final finder = find.byKey(key);
        await tester.scrollUntilVisible(finder, 150);
        await _settle(tester);
        expect(
          tester.getRect(finder).height,
          greaterThanOrEqualTo(48.0 - 0.5),
          reason: '$key 在 scale=$scale 下高度不足 48dp',
        );
      }

      await unmount(tester);
    });
  }
}

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('nav-更多')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey<String>('moreMenuPanel')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey<String>('moreMenuSettings')));
  await tester.pumpAndSettle();
}
