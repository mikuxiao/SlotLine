import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/theme/app_theme.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/core/widgets/ui_scale.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/features/calendar/pages/day_view_page.dart';
import 'package:calendar_app/features/calendar/widgets/back_to_now.dart';
import 'package:calendar_app/features/calendar/widgets/bottom_nav_bar.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/inline_input_bar.dart';
import 'package:calendar_app/features/calendar/widgets/week_strip.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/inline_input_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// D40／§6.3「回今天」药丸：非今天点一下＝换回今天并把当前时刻滚进视口。
/// 回归用户反馈「点到 9 月 30 号的时候，返回今天无法生效」（D55）。

/// currentTimeProvider 每分钟心跳，禁 pumpAndSettle（同 M1/M2 约定）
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

  Future<void> pumpHome(
    WidgetTester tester, {
    double scale = 1.0,
    Size surface = const Size(800, 600),
  }) async {
    if (scale != 1.0) {
      await tester.binding.setSurfaceSize(surface);
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }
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
    await settle(tester);
  }

  /// 拆树才会 dispose 容器，否则 1 分钟心跳定时器留 Pending timers
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  }

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(DayViewPage)));

  DateTime currentDay(WidgetTester tester) =>
      container(tester).read(currentDateProvider);

  void goToDate(WidgetTester tester, DateTime day) =>
      container(tester).read(currentDateProvider.notifier).state = day;

  Future<void> tapBackToToday(WidgetTester tester) async {
    await tester.tap(
      find.descendant(of: find.byType(BackToNow), matching: find.text('回今天')),
    );
    await settle(tester);
  }

  /// 向左滑一屏＝进次日（同 day_swipe_test 的手势口径）
  Future<void> swipe(WidgetTester tester, {required bool forward}) async {
    final rect = tester.getRect(find.byType(CalendarBody));
    final gesture = await tester.startGesture(
      Offset(rect.center.dx, rect.center.dy),
    );
    await tester.pump();
    for (var i = 1; i <= 6; i++) {
      await gesture.moveBy(
        Offset((forward ? -1 : 1) * rect.width * 0.9 / 6, 0),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await settle(tester);
  }

  Future<void> swipeStrip(WidgetTester tester, int cells) async {
    final rect = tester.getRect(
      find.descendant(
        of: find.byType(WeekStrip),
        matching: find.byType(ListView),
      ),
    );
    final cellWidth = tester.getRect(find.byType(WeekCell).first).width;
    final gesture = await tester.startGesture(
      Offset(rect.center.dx, rect.center.dy),
    );
    await tester.pump();
    for (var i = 1; i <= 6; i++) {
      await gesture.moveBy(Offset(cells * cellWidth / 6, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await settle(tester);
  }

  Future<void> expectBackToTodayWorks(WidgetTester tester) async {
    await tapBackToToday(tester);
    expect(
      TimeUtils.isSameDay(currentDay(tester), DateTime.now()),
      isTrue,
      reason: '点「回今天」没换回今天',
    );
    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    // 换回今天滚到「当前时刻 − 2h」（D39/D44），当前时刻线应在视口内
    expect(body.nowLineOutOfView, isFalse);
  }

  testWidgets('改日期（直接换 provider）后点「回今天」＝换回今天', (tester) async {
    await pumpHome(tester);
    final other = today.subtract(const Duration(days: 12)); // 「9 月 30 号」那种
    goToDate(tester, other);
    await settle(tester);
    expect(currentDay(tester), other);

    await expectBackToTodayWorks(tester);
    await unmount(tester);
  });

  testWidgets('周条滑到前一天后点「回今天」＝换回今天（用户复现路径）', (tester) async {
    await pumpHome(tester);
    await swipeStrip(tester, -12);
    expect(
      TimeUtils.isSameDay(currentDay(tester), DateTime.now()),
      isFalse,
      reason: '周条滑动没能换日，用例前提不成立',
    );

    await expectBackToTodayWorks(tester);
    await unmount(tester);
  });

  // 用户实测＝10-12 往回滑到 9-30，跨月。往回滑＝手指向右拖，格索引减小。
  testWidgets('周条跨月滑到 9 月 30 号后点「回今天」＝换回今天（用户实测路径）', (tester) async {
    await pumpHome(tester);
    await swipeStrip(tester, 12);
    final landed = currentDay(tester);
    expect(
      TimeUtils.isSameDay(landed, DateTime.now()),
      isFalse,
      reason: '周条往回滑没能换日，用例前提不成立',
    );

    await expectBackToTodayWorks(tester);
    await unmount(tester);
  });

  testWidgets('时间轴横滑换日后点「回今天」＝换回今天（D51 路径）', (tester) async {
    await prefs.setBool('calendar_app_timelineSwipeDayEnabled', true);
    await pumpHome(tester);
    await swipe(tester, forward: true);
    expect(
      TimeUtils.isSameDay(currentDay(tester), DateTime.now()),
      isFalse,
      reason: '横滑没能换日，用例前提不成立',
    );

    await expectBackToTodayWorks(tester);
    await unmount(tester);
  });

  // 甩动＝惯性滚动，松手时页位置不满一格，库的 automaticAdjustHorizontalScrollToDay
  // 会在停手后再 animateTo 吸附一次；这期间的 onDayChange 不是用户意图。
  testWidgets('时间轴甩动换日（含库的自动吸附）后点「回今天」＝换回今天', (tester) async {
    await prefs.setBool('calendar_app_timelineSwipeDayEnabled', true);
    await pumpHome(tester);
    await tester.fling(find.byType(CalendarBody), const Offset(-300, 0), 1200);
    await settle(tester);
    expect(
      TimeUtils.isSameDay(currentDay(tester), DateTime.now()),
      isFalse,
      reason: '甩动没能换日，用例前提不成立',
    );

    await expectBackToTodayWorks(tester);
    await unmount(tester);
  });

  // 手机实测环境＝font_scale 1.6，整棵 UI 由 UiScale 等比放大
  testWidgets('font_scale 1.6 下周条滑到别的日子，点「回今天」＝换回今天', (tester) async {
    await pumpHome(tester, scale: 1.6, surface: const Size(400, 800));
    await swipeStrip(tester, 12);
    expect(
      TimeUtils.isSameDay(currentDay(tester), DateTime.now()),
      isFalse,
      reason: '周条滑动没能换日，用例前提不成立',
    );

    await expectBackToTodayWorks(tester);
    await unmount(tester);
  });

  for (final scale in <double>[0.9, 1.8]) {
    testWidgets('缩放 $scale：标准返回/完成按钮命中至少48，Scaffold只避让一次键盘与底栏', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final settled = ValueNotifier<int>(0);
      addTearDown(settled.dispose);
      final bodyKey = GlobalKey<CalendarBodyState>();
      final body = Consumer(
        builder: (context, ref, _) {
          final inputOpen = ref.watch(inlineInputProvider) != null;
          return Stack(
            key: const Key('shellBody'),
            fit: StackFit.expand,
            children: <Widget>[
              if (!inputOpen)
                BackToNow(bodyKey: bodyKey, scrollSettled: settled),
              const InlineInputBar(),
            ],
          );
        },
      );
      Future<void> pumpShell(double keyboard) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              sharedPreferencesProvider.overrideWithValue(prefs),
              appDatabaseProvider.overrideWithValue(db),
            ],
            child: MaterialApp(
              theme: AppTheme.light().copyWith(
                visualDensity: VisualDensity.compact,
              ),
              home: MediaQuery(
                data: MediaQueryData(
                  textScaler: TextScaler.linear(scale),
                  viewInsets: EdgeInsets.only(bottom: keyboard),
                  disableAnimations: true,
                ),
                child: UiScale(
                  child: Scaffold(
                    body: body,
                    bottomNavigationBar: BottomNavBar(
                      currentIndex: BottomNavBar.timelineIndex,
                      onTapItem: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await settle(tester);
      }

      await pumpShell(0);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(BackToNow)),
      );
      c.read(currentDateProvider.notifier).state = today.subtract(
        const Duration(days: 12),
      );
      await settle(tester);
      final button = find.byKey(const Key('backToNowButton'));
      final rect = tester.getRect(button);
      final bodyRect = tester.getRect(find.byKey(const Key('shellBody')));
      expect(rect.width, greaterThanOrEqualTo(48 - 0.01));
      expect(rect.height, greaterThanOrEqualTo(48 - 0.01));
      expect(
        bodyRect.bottom - rect.bottom,
        closeTo(AppConstants.inlineBarGap * scale, 0.01),
      );
      expect(
        rect.bottom,
        lessThan(tester.getRect(find.byType(BottomNavBar)).top),
      );
      final filled = tester.widget<FilledButton>(button);
      final context = tester.element(button);
      expect(
        filled.style!.textStyle!.resolve({})!.fontSize,
        Theme.of(context).textTheme.labelMedium!.fontSize,
      );
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.descendant(
                of: find.byType(BackToNow),
                matching: find.byType(AnimatedOpacity),
              ),
            )
            .duration,
        Duration.zero,
      );
      expect(rect.left, greaterThanOrEqualTo(bodyRect.left));
      expect(rect.right, lessThanOrEqualTo(bodyRect.right));
      await tester.tapAt(rect.centerLeft + const Offset(3, 0));
      await settle(tester);
      expect(TimeUtils.isSameDay(c.read(currentDateProvider), today), isTrue);
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.descendant(
                of: find.byType(BackToNow),
                matching: find.byType(AnimatedOpacity),
              ),
            )
            .opacity,
        0,
      );

      final start = DateTime(today.year, today.month, today.day, 9);
      final input = c.read(inlineInputProvider.notifier);
      input.syncSelection(
        SlotSelection(startDateTime: start, durationInMinutes: 60),
      );
      input.setDraft('尺寸测试');
      await settle(tester);
      final noKeyboardBody = tester.getRect(find.byKey(const Key('shellBody')));
      await pumpShell(300);
      final resizedBody = tester.getRect(find.byKey(const Key('shellBody')));
      expect(resizedBody.bottom, closeTo(844 - 300, 0.01));
      expect(resizedBody.bottom, lessThan(noKeyboardBody.bottom));
      final submit = find.byKey(const Key('inlineSubmit'));
      final submitRect = tester.getRect(submit);
      expect(submitRect.width, greaterThanOrEqualTo(48 - 0.01));
      expect(submitRect.height, greaterThanOrEqualTo(48 - 0.01));
      expect(
        resizedBody.bottom - submitRect.bottom,
        closeTo((AppConstants.inlineBarGap + AppConstants.xs) * scale, 0.01),
      );
      final range = tester.renderObject<RenderParagraph>(
        find.byKey(const Key('inlineRangeText')),
      );
      expect(range.didExceedMaxLines, isFalse);
      expect(range.text.toPlainText(), '09:00 – 10:00');
      final boxes = range.getBoxesForSelection(
        TextSelection(
          baseOffset: 0,
          extentOffset: range.text.toPlainText().length,
        ),
      );
      expect(boxes, isNotEmpty);
      for (final box in boxes) {
        expect(box.left, greaterThanOrEqualTo(-0.5));
        expect(box.right, lessThanOrEqualTo(range.size.width + 0.5));
        expect(box.bottom, lessThanOrEqualTo(range.size.height + 0.5));
      }
      final onPressed = tester.widget<TextButton>(submit).onPressed!;
      await tester.tapAt(submitRect.topLeft + const Offset(3, 3));
      onPressed();
      await settle(tester);
      expect(c.read(inlineInputProvider), isNull);
      final events = await c
          .read(eventRepositoryProvider)
          .getEventsForDate(today);
      expect(events, hasLength(1));
      expect(events.single.title, '尺寸测试');
      expect(events.single.startTime, start);
      expect(events.single.endTime.difference(start), const Duration(hours: 1));
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
  }
}
