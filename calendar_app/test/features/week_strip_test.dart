import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/theme/app_theme.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/core/widgets/ui_scale.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/features/calendar/pages/day_view_page.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/week_strip.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// D56（用户口径「动的时候滑到了哪个日期，下面的时间轴就是哪个日期的」）：
/// 周条不是等松手才换日，而是拖着走的每一格实时换日；程序化的居中动画不逐个换。

Future<void> settle(WidgetTester tester) async {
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

  Future<void> pumpHome(WidgetTester tester, {double scale = 1}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: const CalendarApp(),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  }

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(DayViewPage)));

  testWidgets('拖着周条走：中心格过一格就换日，时间轴同步（D56）', (tester) async {
    await pumpHome(tester);
    final strip = tester.getRect(
      find.descendant(
        of: find.byType(WeekStrip),
        matching: find.byType(ListView),
      ),
    );
    final cellWidth = tester.getRect(find.byType(WeekCell).first).width;
    expect(
      TimeUtils.dayStartOf(container(tester).read(currentDateProvider)),
      today,
    );

    final gesture = await tester.startGesture(strip.center);
    // 分步拖两格：第一段被 touch slop（18dp）吃掉，剩下的才进滚动偏移
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(Offset(-cellWidth / 2, 0));
      await tester.pump();
    }

    // 手指还没抬＝已经换成后天
    final during = container(tester).read(currentDateProvider);
    expect(TimeUtils.dayStartOf(during), today.add(const Duration(days: 2)));
    expect(
      tester.state<CalendarBodyState>(find.byType(CalendarBody)).widget.day,
      TimeUtils.dayStartOf(during),
    );

    await gesture.up();
    await settle(tester);
    // 松手吸附到中心格＝还是后天，且那一格回到正中
    expect(
      TimeUtils.dayStartOf(container(tester).read(currentDateProvider)),
      today.add(const Duration(days: 2)),
    );
    final cell = find.descendant(
      of: find.byType(WeekStrip),
      matching: find.text('${during.day}'),
    );
    expect(
      (tester.getCenter(cell).dx -
              tester.getRect(find.byType(WeekStrip)).center.dx)
          .abs(),
      lessThan(1.0),
    );
    await unmount(tester);
  });

  testWidgets('外部换日的居中动画不逐个换日（回今天一步到位，D55/D56）', (tester) async {
    await pumpHome(tester);
    final c = container(tester);
    c.read(currentDateProvider.notifier).state = today.subtract(
      const Duration(days: 12),
    );
    await settle(tester);

    // 居中动画要从 9-30 一路滑到 10-12，途中扫过 11 格；扫过的格不算用户滑动
    var strayWrites = 0;
    final sub = c.listen(currentDateProvider, (_, next) {
      if (!TimeUtils.isSameDay(next, DateTime.now())) strayWrites++;
    });
    c.read(currentDateProvider.notifier).state = today;
    await settle(tester);
    sub.close();

    expect(strayWrites, 0, reason: '程序化居中动画把途中扫过的日期写回了');
    expect(TimeUtils.dayStartOf(c.read(currentDateProvider)), today);
    await unmount(tester);
  });

  Future<void> pumpStrip(
    WidgetTester tester,
    double scale, {
    bool largeTheme = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final theme = AppTheme.light();
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          visibleDayCountsProvider.overrideWith((ref) => Stream.value({})),
        ],
        child: MaterialApp(
          theme: largeTheme
              ? theme.copyWith(
                  textTheme: theme.textTheme.copyWith(
                    labelMedium: theme.textTheme.labelMedium!.copyWith(
                      fontSize: 24,
                    ),
                    titleSmall: theme.textTheme.titleSmall!.copyWith(
                      fontSize: 24,
                    ),
                    titleMedium: theme.textTheme.titleMedium!.copyWith(
                      fontSize: 28,
                    ),
                  ),
                )
              : theme,
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: const UiScale(
              child: Scaffold(
                body: Align(alignment: Alignment.topCenter, child: WeekStrip()),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Finder selectedCell() =>
      find.byWidgetPredicate((widget) => widget is WeekCell && widget.selected);
  Finder dateRow() => find.descendant(
    of: find.byType(WeekStrip),
    matching: find.byType(ListView),
  );

  for (final scale in <double>[0.9, 1.8]) {
    testWidgets('缩放 $scale：抽屉入口独占月份带、不遮日期，48dp边缘可点', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpHome(tester, scale: scale);
      final menu = find.byKey(const Key('drawerMenu'));
      final hit = tester.getRect(menu);
      final strip = tester.getRect(find.byType(WeekStrip));
      final row = tester.getRect(dateRow());
      final context = tester.element(find.byType(WeekStrip));
      expect(
        UiScale.minTouchTargetOf(context),
        closeTo(scale < 1 ? 48 / scale : 48, 0.001),
      );
      expect(hit.width, greaterThanOrEqualTo(48 - 0.01));
      expect(hit.height, greaterThanOrEqualTo(48 - 0.01));
      expect(
        hit.top,
        closeTo(strip.top + AppConstants.weekMonthTopPad * scale, 0.01),
      );
      expect(hit.bottom, lessThanOrEqualTo(row.top + 0.01));
      expect(
        hit.height,
        closeTo(WeekStrip.monthRowHeightOf(context) * scale, 0.01),
      );
      final month = tester.getRect(find.text('${today.month}月'));
      expect(hit.right, lessThanOrEqualTo(month.left));
      final c = container(tester);
      await tester.tapAt(hit.centerLeft + const Offset(3, 0));
      await settle(tester);
      expect(
        tester.state<ScaffoldState>(find.byType(Scaffold)).isDrawerOpen,
        isTrue,
      );
      expect(TimeUtils.dayStartOf(c.read(currentDateProvider)), today);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });

    testWidgets('缩放 $scale：月份、日期命中和中文全称完整，动态格宽保持居中与拖动换日', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await pumpStrip(tester, scale, largeTheme: true);
        final context = tester.element(find.byType(WeekStrip));
        final minimum = UiScale.minTouchTargetOf(context);
        final c = ProviderScope.containerOf(context);
        final strip = tester.getRect(find.byType(WeekStrip));
        final row = tester.getRect(dateRow());
        final cell = tester.getRect(selectedCell());
        expect(UiScale.factorOf(context), scale);
        expect(
          WeekStrip.monthRowHeightOf(context),
          greaterThanOrEqualTo(minimum),
        );
        expect(
          row.top - strip.top,
          closeTo(
            (AppConstants.weekMonthTopPad +
                    WeekStrip.monthRowHeightOf(context)) *
                scale,
            0.01,
          ),
        );
        expect(row.height, greaterThanOrEqualTo(minimum * scale - 0.01));
        expect(cell.width, greaterThan(AppConstants.weekCellWidth * scale));
        expect(cell.width, greaterThanOrEqualTo(48));
        expect(cell.center.dx, closeTo(strip.center.dx, 0.01));
        final texts = find.descendant(
          of: selectedCell(),
          matching: find.byType(Text),
        );
        for (final element in texts.evaluate()) {
          final paragraph = element.renderObject! as RenderParagraph;
          expect(paragraph.didExceedMaxLines, isFalse);
          expect(
            paragraph.size.width + 0.01,
            greaterThanOrEqualTo(
              paragraph.getMaxIntrinsicWidth(double.infinity),
            ),
          );
          final rect = tester.getRect(find.byWidget(element.widget));
          expect(rect.top, greaterThanOrEqualTo(cell.top));
          expect(rect.bottom, lessThanOrEqualTo(cell.bottom));
        }
        final data = tester.getSemantics(selectedCell()).getSemanticsData();
        expect(data.flagsCollection.isSelected.toBoolOrNull(), isTrue);
        expect(
          data.label,
          contains('${today.year}年${today.month}月${today.day}日'),
        );
        expect(data.label, contains(TimeUtils.weekdayFull(today)));
        final gesture = await tester.startGesture(row.center);
        for (var i = 0; i < 4; i++) {
          await gesture.moveBy(Offset(-cell.width / 2, 0));
          await tester.pump();
        }
        final during = c.read(currentDateProvider);
        expect(
          TimeUtils.dayStartOf(during),
          today.add(const Duration(days: 2)),
        );
        await gesture.up();
        await settle(tester);
        expect(
          tester.getCenter(selectedCell()).dx,
          closeTo(strip.center.dx, 0.5),
        );
        var writes = 0;
        final sub = c.listen(currentDateProvider, (_, next) => writes++);
        c.read(currentDateProvider.notifier).state = today.subtract(
          const Duration(days: 12),
        );
        await settle(tester);
        expect(writes, 1);
        expect(
          tester.getCenter(selectedCell()).dx,
          closeTo(strip.center.dx, 0.5),
        );
        sub.close();
        final target = find.byWidgetPredicate(
          (widget) =>
              widget is WeekCell &&
              TimeUtils.isSameDay(
                widget.date,
                today.subtract(const Duration(days: 11)),
              ),
        );
        await tester.tapAt(
          tester.getRect(target).bottomLeft + const Offset(2, -2),
        );
        await settle(tester);
        expect(
          TimeUtils.dayStartOf(c.read(currentDateProvider)),
          today.subtract(const Duration(days: 11)),
        );
        expect(
          tester.getCenter(selectedCell()).dx,
          closeTo(strip.center.dx, 0.5),
        );
        expect(tester.takeException(), isNull);
        await unmount(tester);
      } finally {
        semantics.dispose();
      }
    });
  }

  testWidgets('UiScale变化通知已有依赖，周条格宽变化不写回日期并重新居中', (tester) async {
    final factors = <double>[];
    final probe = Builder(
      builder: (context) {
        factors.add(UiScale.factorOf(context));
        return const Scaffold(
          body: Align(alignment: Alignment.topCenter, child: WeekStrip()),
        );
      },
    );
    Future<void> pumpScale(double scale) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            visibleDayCountsProvider.overrideWith((ref) => Stream.value({})),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: UiScale(child: probe),
            ),
          ),
        ),
      );
      await settle(tester);
    }

    await pumpScale(0.9);
    final c = ProviderScope.containerOf(tester.element(find.byType(WeekStrip)));
    var writes = 0;
    final sub = c.listen(currentDateProvider, (_, next) => writes++);
    await pumpScale(1.8);
    expect(factors, <double>[0.9, 1.8]);
    expect(writes, 0);
    expect(TimeUtils.dayStartOf(c.read(currentDateProvider)), today);
    expect(
      tester.getCenter(selectedCell()).dx,
      closeTo(tester.getCenter(dateRow()).dx, 0.5),
    );
    sub.close();
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('统一四档整数字阶与单字体等宽数字：几号16 > xx月14 > 周几12，事件元信息12、刻度11', (
    tester,
  ) async {
    await pumpStrip(tester, 1.0);
    final month = tester.widget<Text>(
      find.descendant(
        of: find.byType(WeekStrip),
        matching: find.text('${today.month}月'),
      ),
    );
    final weekday = tester.widget<Text>(
      find.descendant(
        of: selectedCell(),
        matching: find.text(TimeUtils.weekdayFull(today)),
      ),
    );
    final dayNumber = tester.widget<Text>(
      find.descendant(
        of: selectedCell(),
        matching: find.text('${today.day}'),
      ),
    );

    expect(dayNumber.style?.fontSize, 16);
    expect(month.style?.fontSize, 14);
    expect(weekday.style?.fontSize, 12);
    expect(AppTextStyles.blockTitle.fontSize, 14);
    expect(AppTextStyles.blockTitleSmall.fontSize, 12);
    expect(AppTextStyles.blockMetaBold.fontSize, 12);
    expect(AppTextStyles.blockMeta.fontSize, 12);
    expect(AppTextStyles.axisTick.fontSize, 11);
    expect(AppTextStyles.axisCapsule.fontSize, 11);
    expect(AppTextStyles.axisTick.fontFamily, isNull);
    expect(AppTextStyles.axisCapsule.fontFamily, isNull);
    expect(dayNumber.style?.fontFeatures, AppTextStyles.tabularFigures);
    expect(month.style?.fontFeatures, AppTextStyles.tabularFigures);
    expect(AppTextStyles.blockMeta.fontFeatures, AppTextStyles.tabularFigures);
    expect(
      AppTextStyles.blockMetaBold.fontFeatures,
      AppTextStyles.tabularFigures,
    );
    expect(AppTextStyles.axisTick.fontFeatures, AppTextStyles.tabularFigures);

    await unmount(tester);
  });

  for (final scale in <double>[0.9, 1.8]) {
    testWidgets('缩放 $scale：日期栏右上角收起按键独占月份右侧且可一键收起/展开', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpHome(tester, scale: scale);

      final collapseBtn = find.byKey(const Key('collapseWeekStripBtn'));
      expect(collapseBtn, findsOneWidget);
      final hit = tester.getRect(collapseBtn);
      final strip = tester.getRect(find.byType(WeekStrip));
      final row = tester.getRect(dateRow());
      final month = tester.getRect(find.text('${today.month}月'));

      expect(hit.width, greaterThanOrEqualTo(48 - 0.01));
      expect(hit.height, greaterThanOrEqualTo(48 - 0.01));
      expect(hit.top, closeTo(strip.top + AppConstants.weekMonthTopPad * scale, 0.01));
      expect(hit.bottom, lessThanOrEqualTo(row.top + 0.01));
      expect(hit.left, greaterThanOrEqualTo(month.right));

      await tester.tap(collapseBtn);
      await settle(tester);
      expect(find.byType(WeekStrip), findsNothing);
      expect(find.byKey(const Key('compactDateBar')), findsOneWidget);

      final expandBtn = find.byKey(const Key('expandWeekStripBtn'));
      expect(expandBtn, findsOneWidget);
      await tester.tap(expandBtn);
      await settle(tester);
      expect(find.byType(WeekStrip), findsOneWidget);
      expect(find.byKey(const Key('collapseWeekStripBtn')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
  }
}
