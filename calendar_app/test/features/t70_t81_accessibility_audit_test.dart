import 'dart:math' as math;

import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/constants/colors.dart';
import 'package:calendar_app/core/theme/app_theme.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/pages/day_view_page.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/cross_day_zones.dart';
import 'package:calendar_app/features/calendar/widgets/drag_overlay.dart';
import 'package:calendar_app/features/calendar/widgets/event_block.dart';
import 'package:calendar_app/features/calendar/widgets/inline_input_bar.dart';
import 'package:calendar_app/features/calendar/widgets/inline_input_card.dart';
import 'package:calendar_app/providers/drag_provider.dart';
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

/// 标准 WCAG 2.x 相对亮度对比度计算（含半透明前景混合）。
double _contrastRatio(Color foreground, Color background) {
  final fg = foreground.a < 1.0
      ? Color.alphaBlend(foreground, background)
      : foreground;
  final l1 = fg.computeLuminance();
  final l2 = background.computeLuminance();
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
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

  for (final scale in [0.9, 1.0, 1.8]) {
    testWidgets('D77/T70：紧凑档（23dp/h）下光标仍在时间轴选区块内且底部无框，热区屏幕命中 ≥48dp（scale=$scale）', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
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

      // 切换至紧凑档（23dp/h）：D76 下点空白槽生成 2 小时（45.6dp）选区
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DayViewPage)),
      );
      container.read(zoomLevelProvider.notifier).state = AppConstants.denseZoom;
      await _settle(tester);

      final rect = tester.getRect(find.byType(CalendarBody));
      await tester.tapAt(rect.center);
      await _settle(tester);

      // 光标与唯一输入框必须位于时间轴 InlineInputCard 内，底部 InlineInputBar 绝不出现第二个输入框
      final field = find.byKey(const Key('inlineTitleField'));
      expect(field, findsOneWidget);
      expect(
        find.descendant(of: find.byType(InlineInputCard), matching: field),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byType(InlineInputBar), matching: find.byType(TextField)),
        findsNothing,
      );

      // 选区块仍保持真实时间几何高度（2h × 0.38 = 45.6dp），不伪造时长
      final cardHeight = tester.getSize(find.byType(InlineInputCard)).height;
      expect(cardHeight, closeTo(120 * AppConstants.denseZoom, 0.5));

      // 输入框热区贴合选区自身可视高度（不溢出侵占相邻时间槽），底部「完成」按钮保持 ≥48dp 命中
      final hitTarget = find.byKey(const Key('inlineTitleHitTarget'));
      expect(hitTarget, findsOneWidget);
      expect(
        tester.getRect(hitTarget).height,
        closeTo(tester.getRect(find.byType(InlineInputCard)).height, 0.5),
      );
      final submitRect = tester.getRect(find.byKey(const Key('inlineSubmit')));
      expect(submitRect.width, greaterThanOrEqualTo(48.0 - 0.01));
      expect(submitRect.height, greaterThanOrEqualTo(48.0 - 0.01));

      // 原位输入并点底部「完成」落库
      await tester.enterText(field, '紧凑档原位创建');
      await _settle(tester);
      await tester.tap(find.byKey(const Key('inlineSubmit')));
      await _settle(tester);

      final saved = await DriftEventRepository(db).getEventsForDate(today);
      expect(saved, hasLength(1));
      expect(saved.single.title, '紧凑档原位创建');
      await unmount(tester);
    });
  }

  testWidgets('T70：选区高 ≥m（如放大至 2.0x）时标题输入保留在原位 InlineInputCard 且命中 ≥48dp', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: const MediaQuery(
          data: MediaQueryData(
            size: Size(412, 915),
            textScaler: TextScaler.linear(0.9),
          ),
          child: CalendarApp(),
        ),
      ),
    );
    await _settle(tester);

    // 30 分钟槽位在 zoom=1.9（114dp/h，仍属 30min 档）下高 57dp ≥ 53.33dp，原位输入
    final container = ProviderScope.containerOf(
      tester.element(find.byType(DayViewPage)),
    );
    container.read(zoomLevelProvider.notifier).state = 1.9;
    await _settle(tester);

    final rect = tester.getRect(find.byType(CalendarBody));
    await tester.tapAt(rect.center);
    await _settle(tester);

    final field = find.byKey(const Key('inlineTitleField'));
    expect(field, findsOneWidget);
    expect(
      find.descendant(of: find.byType(InlineInputCard), matching: field),
      findsOneWidget,
    );
    expect(
      tester.getRect(find.byKey(const Key('inlineTitleHitTarget'))).height,
      greaterThanOrEqualTo(48.0 - 0.5),
    );
    await unmount(tester);
  });

  test('T81：关键文字与背景组合对比度审计（亮/暗主题均 ≥4.5:1）', () {
    // 亮色主题基础文字与刻度、周条无记录日、抽屉分区标题
    expect(
      _contrastRatio(AppColors.textPrimary, AppColors.background),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrastRatio(AppColors.textSecondary, AppColors.background),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrastRatio(AppColors.textSecondary, AppColors.surface),
      greaterThanOrEqualTo(4.5),
    );

    // 暗色主题基础文字与刻度、周条无记录日、抽屉分区标题
    expect(
      _contrastRatio(
        AppColors.textPrimaryDarkTheme,
        AppColors.backgroundDarkTheme,
      ),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrastRatio(
        AppColors.textSecondaryDarkTheme,
        AppColors.backgroundDarkTheme,
      ),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrastRatio(
        AppColors.textSecondaryDarkTheme,
        AppColors.surfaceDarkTheme,
      ),
      greaterThanOrEqualTo(4.5),
    );

    // 亮/暗 8 色板记录块标题与元信息
    for (final argb in AppColors.eventPaletteArgb) {
      final base = Color(argb);
      final lightFill = EventBlockStyle.fill(base, dark: false);
      expect(
        _contrastRatio(TimelineTokens.light.blockTitle, lightFill),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(TimelineTokens.light.blockMeta, lightFill),
        greaterThanOrEqualTo(4.5),
      );

      final darkFill = EventBlockStyle.fill(base, dark: true);
      expect(
        _contrastRatio(TimelineTokens.dark.blockTitle, darkFill),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(TimelineTokens.dark.blockMeta, darkFill),
        greaterThanOrEqualTo(4.5),
      );
    }

    // 跨日热区文字（亮/暗，普通/悬停两档底色）
    for (final alpha in [
      AppConstants.crossDayZoneAlpha,
      AppConstants.crossDayZoneHoverAlpha,
    ]) {
      final lightZoneBg = Color.alphaBlend(
        AppColors.secondary.withValues(alpha: alpha),
        AppColors.background,
      );
      expect(
        _contrastRatio(AppColors.textPrimary, lightZoneBg),
        greaterThanOrEqualTo(4.5),
      );
      final darkZoneBg = Color.alphaBlend(
        AppColors.secondaryDarkTheme.withValues(alpha: alpha),
        AppColors.backgroundDarkTheme,
      );
      expect(
        _contrastRatio(AppColors.textPrimaryDarkTheme, darkZoneBg),
        greaterThanOrEqualTo(4.5),
      );
    }

    // 拖拽时间气泡文字（亮/暗）
    expect(
      _contrastRatio(AppColors.onPrimary, AppColors.textPrimary),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrastRatio(
        AppColors.textPrimaryDarkTheme,
        AppColors.surfaceDarkTheme,
      ),
      greaterThanOrEqualTo(4.5),
    );

    // Material 3 主题容器对比度（亮/暗）
    for (final scheme in [
      AppTheme.light().colorScheme,
      AppTheme.dark().colorScheme,
    ]) {
      expect(
        _contrastRatio(scheme.onPrimaryContainer, scheme.primaryContainer),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(scheme.onSecondaryContainer, scheme.secondaryContainer),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(scheme.onErrorContainer, scheme.errorContainer),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  testWidgets('T81/T74：EventBlock 语义标签、DragOverlay 排除逐帧朗读与减少动效兼容', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    final start = today.add(const Duration(hours: 9));
    final event = Event.create(
      title: '评审会',
      startTime: start,
      endTime: start.add(const Duration(hours: 1)),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(412, 915),
              disableAnimations: true,
            ),
            child: Scaffold(
              body: Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    child: EventBlock(
                      event: event,
                      width: 200,
                      height: 160,
                      heightPerMinute: 1.17,
                      onTap: () {},
                    ),
                  ),
                  Positioned(
                    left: 0,
                    top: 200,
                    child: EventBlock(
                      event: event.copyWith(title: '短项'),
                      width: 200,
                      height: 20,
                      heightPerMinute: 1.17,
                      onTap: () {},
                    ),
                  ),
                  DragOverlay(
                    state: DragState(
                      mode: DragMode.moving,
                      event: event,
                      rect: const Rect.fromLTWH(52, 100, 200, 70),
                      currentStart: start,
                      currentEnd: start.add(const Duration(hours: 1)),
                    ),
                  ),
                  CrossDayZones(
                    state: DragState(
                      mode: DragMode.moving,
                      event: event,
                      rect: const Rect.fromLTWH(52, 100, 200, 70),
                      currentStart: start,
                      currentEnd: start.add(const Duration(hours: 1)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 未选中块与短块均具备独立按钮语义与完整起止时间
    expect(find.bySemanticsLabel('评审会，09:00 至 10:00'), findsOneWidget);
    expect(find.bySemanticsLabel('短项，09:00 至 10:00'), findsOneWidget);
    // 拖拽气泡已排除语义朗读（不逐帧播报）
    expect(find.byKey(const Key('dragBubble')), findsOneWidget);
    expect(find.bySemanticsLabel('09:00 – 10:00'), findsNothing);
    // 跨日热区使用高对比度前景色
    final zoneText = tester.widget<Text>(find.text('前\n一\n天'));
    expect(zoneText.style?.color, AppColors.textPrimary);
    handle.dispose();
  });

  testWidgets('T81：选中事件与新建选区的顶部/底部拉伸条具备明确无障碍语义', (tester) async {
    final handle = tester.ensureSemantics();
    final now = DateTime.now();
    final startMin = ((TimeUtils.minutesOfDay(now) ~/ 30) * 30 - 60).clamp(
      0,
      1380,
    );
    final start = today.add(Duration(minutes: startMin));
    await DriftEventRepository(db).createEvent(
      Event.create(
        title: '评审会',
        startTime: start,
        endTime: start.add(const Duration(hours: 1)),
      ),
    );

    await tester.binding.setSurfaceSize(const Size(412, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: const MaterialApp(home: CalendarApp()),
      ),
    );
    await _settle(tester);

    // 长按原地松手选中事件块 → 出现选中态顶/底拉伸条语义（破局 B）
    final hold = await tester.startGesture(tester.getCenter(find.byType(EventBlock)));
    await tester.pump(
      AppConstants.longPressDragDuration + const Duration(milliseconds: 60),
    );
    await hold.up();
    await _settle(tester);
    expect(find.bySemanticsLabel('拖动调整开始时间'), findsOneWidget);
    expect(find.bySemanticsLabel('拖动调整结束时间'), findsOneWidget);

    // 点空档取消选中后再点空档 → 出现新建选区顶/底拉伸条语义
    final rect = tester.getRect(find.byType(CalendarBody));
    await tester.tapAt(rect.bottomCenter - const Offset(0, 60));
    await _settle(tester);
    await tester.tapAt(rect.bottomCenter - const Offset(0, 60));
    await _settle(tester);
    expect(find.bySemanticsLabel('拖动调整开始时间'), findsOneWidget);
    expect(find.bySemanticsLabel('拖动调整结束时间'), findsOneWidget);

    handle.dispose();
    await unmount(tester);
  });
}
