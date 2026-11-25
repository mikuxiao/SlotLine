import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/drag_overlay.dart';
import 'package:calendar_app/features/calendar/widgets/event_block.dart';
import 'package:calendar_app/features/calendar/widgets/inline_input_card.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// M3／T10 验收（§8.2 移动、§8.5 反馈与保存、§11.6 撤销时序）：
/// 长按记录块 200ms 起拖、原块压淡＋浮层副本＋吸附气泡，
/// 松手＝先写库→入撤销栈→弹 Snackbar；未产生位移不写库。

/// currentTimeProvider 每分钟心跳，禁 pumpAndSettle（同 M1/M2 约定）
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late AppDatabase db;
  late SharedPreferences prefs;
  final today = TimeUtils.dayStartOf(DateTime.now());
  final now = DateTime.now();

  // 落在「当前时刻 −1h」且踩在 30 分钟格上：打开页面时一定在视口内
  // （初始滚到 当前时刻 −2h），拖 +1h 也不会正好压在 24:00 上。
  final startMinutes = ((TimeUtils.minutesOfDay(now) ~/ 30) * 30 - 60).clamp(
    0,
    1380,
  );
  final baseStart = today.add(Duration(minutes: startMinutes));
  final baseEnd = baseStart.add(const Duration(hours: 1));

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() => db.close());

  Future<void> seed() => DriftEventRepository(db).createEvent(
    Event.create(title: '晨跑', startTime: baseStart, endTime: baseEnd),
  );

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

  /// 拆树释放容器，drift 收尾的 Timer(0) 要推进时钟才不卡 tearDown
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  }

  Future<List<Event>> saved(WidgetTester tester) =>
      DriftEventRepository(db).getEventsForDate(today);

  /// 起拖手势：按下后过 200ms 阈值即进 moving（§十：不叠定时器）
  Future<TestGesture> pressBlock(WidgetTester tester) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(EventBlock)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    return gesture;
  }

  String bubbleText(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(
          of: find.byKey(const Key('dragBubble')),
          matching: find.byType(Text),
        ),
      )
      .data!;

  testWidgets('长按块＝起拖：浮层＋气泡＋原块压淡，且不弹创建（§8.2）', (tester) async {
    await seed();
    await pumpHome(tester);
    final gesture = await pressBlock(tester);

    expect(find.byType(DragOverlay), findsOneWidget);
    expect(
      bubbleText(tester),
      '${TimeUtils.hhmm(baseStart)} – ${TimeUtils.hhmm(baseEnd)}',
    );
    expect(
      tester
          .widgetList<Opacity>(find.byType(Opacity))
          .any((w) => w.opacity == 0.4),
      isTrue,
    );
    // 长按不再落到库的拖选（回归 D49／T59：块上的手势必须自己接）
    expect(find.byType(InlineInputCard), findsNothing);

    await gesture.up();
    await settle(tester);

    // 零位移＝不写库、不弹 Snackbar（§12.2）
    expect(await saved(tester), hasLength(1));
    expect((await saved(tester)).single.startTime, baseStart);
    expect(find.textContaining('已移到'), findsNothing);
    await unmount(tester);
  });

  testWidgets('上下拖 1 小时 → 吸附落库 → Snackbar 撤销恢复原位（§8.5／§11.6）', (tester) async {
    await seed();
    await pumpHome(tester);
    // 一小时对应多少像素按实测块高取（UiScale 会整体缩放，别按 70dp 硬算）
    final hourPx =
        tester.getSize(find.byType(EventBlock)).height + AppConstants.blockGap;
    final gesture = await pressBlock(tester);

    await gesture.moveBy(Offset(0, hourPx));
    await tester.pump(const Duration(milliseconds: 50));
    final moved = baseStart.add(const Duration(minutes: 60));
    expect(
      bubbleText(tester),
      '${TimeUtils.hhmm(moved)} – ${TimeUtils.hhmm(moved.add(const Duration(hours: 1)))}',
    );

    await gesture.up();
    await settle(tester);

    final after = await saved(tester);
    expect(after.single.startTime, moved);
    expect(after.single.endTime, moved.add(const Duration(hours: 1)));
    // 时长不变（§11.3 moving）
    expect(after.single.duration, const Duration(hours: 1));

    expect(find.byKey(const Key('snackUndo')), findsOneWidget);
    await tester.tap(find.byKey(const Key('snackUndo')));
    await settle(tester);

    final undone = await saved(tester);
    expect(undone.single.startTime, baseStart);
    expect(undone.single.endTime, baseEnd);
    await unmount(tester);
  });

  testWidgets('撤销 Snackbar 持续显示，显式关闭后收起（T77）', (tester) async {
    await seed();
    await pumpHome(tester);
    final hourPx =
        tester.getSize(find.byType(EventBlock)).height + AppConstants.blockGap;
    final gesture = await pressBlock(tester);
    await gesture.moveBy(Offset(0, hourPx));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.up();
    await settle(tester);
    expect(find.byKey(const Key('snackUndo')), findsOneWidget);

    final snack = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snack.persist, isTrue);
    expect(snack.showCloseIcon, isTrue);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const Key('snackUndo')), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.byType(IconButton),
      ),
    );
    await settle(tester);
    expect(find.byKey(const Key('snackUndo')), findsNothing);
    await unmount(tester);
  });

  testWidgets('连续新提示立即替换持久撤销提示，不排队等旧提示关闭', (tester) async {
    await seed();
    await pumpHome(tester);
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(CalendarBody)),
    );
    final bus = scope.read(uiEventBusProvider);
    bus.emit(const ShowSnackEvent(message: '第一条撤销提示', canUndo: true));
    await settle(tester);
    expect(find.text('第一条撤销提示'), findsOneWidget);
    bus.emit(const ShowSnackEvent(message: '第二条撤销提示', canUndo: true));
    await settle(tester);
    expect(find.text('第一条撤销提示'), findsNothing);
    expect(find.text('第二条撤销提示'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.byKey(const Key('snackUndo')), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('一小时块无内部握把与默认拉伸条；长按块本体起拖时时间轴不跟着滚', (tester) async {
    await seed();
    await pumpHome(tester);
    expect(find.byKey(const Key('blockGrip')), findsNothing);
    expect(find.byKey(const Key('blockResizeTop')), findsNothing);
    expect(find.byKey(const Key('blockResizeBottom')), findsNothing);
    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    final beforeY = body.scrollOffset;
    final hourPx =
        tester.getSize(find.byType(EventBlock)).height + AppConstants.blockGap;

    final gesture = await pressBlock(tester);
    expect(find.byKey(const Key('dragBubble')), findsOneWidget);

    await gesture.moveBy(Offset(0, hourPx));
    await tester.pump(const Duration(milliseconds: 50));
    final moved = baseStart.add(const Duration(minutes: 60));
    expect(
      bubbleText(tester),
      '${TimeUtils.hhmm(moved)} – ${TimeUtils.hhmm(moved.add(const Duration(hours: 1)))}',
    );

    await gesture.up();
    await settle(tester);

    expect((await saved(tester)).single.startTime, moved);
    // 拖块期间滚动被锁死，时间轴不应跟着走（切 physics 时 ScrollPosition 会把
    // 启动期的亚像素 overscroll 钳掉，故给 <1dp 容差）
    expect((body.scrollOffset - beforeY).abs(), lessThan(1.0));
    await unmount(tester);
  });

  testWidgets('向下拖过当天末格＝钳回开始时间上限，不越 24:00（§8.6）', (tester) async {
    await seed();
    await pumpHome(tester);
    final gesture = await pressBlock(tester);

    await gesture.moveBy(const Offset(0, 2000));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.up();
    await settle(tester);

    final after = await saved(tester);
    // §8.6：开始时间钳到「当天最后一格」＝24:00 − 粒度 30min → 23:30；
    // 结束时间越过 24:00 允许，自动进位次日期。
    expect(TimeUtils.minutesOfDay(after.single.startTime), 1410);
    expect(
      after.single.endTime,
      today.add(const Duration(days: 1, minutes: 30)),
    );
    await unmount(tester);
  });

  testWidgets('松手后浮层 150ms 滑到吸附点再消失（§8.5）', (tester) async {
    await seed();
    await pumpHome(tester);
    final hourPx =
        tester.getSize(find.byType(EventBlock)).height + AppConstants.blockGap;
    final gesture = await pressBlock(tester);

    // 拖 40 分钟：吸附粒度 30 → 浮层松手时还差 10 分钟才到落点
    await gesture.moveBy(Offset(0, hourPx * 40 / 60));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.up();
    await tester.pump();

    // 落位动画期间副本与气泡仍在，且气泡从手指位置向上滑向吸附点
    final bubbleStart = tester.getTopLeft(find.byKey(const Key('dragBubble')));
    await tester.pump(const Duration(milliseconds: 80));
    final bubbleMid = tester.getTopLeft(find.byKey(const Key('dragBubble')));
    expect(bubbleMid.dy, lessThan(bubbleStart.dy));

    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const Key('dragBubble')), findsNothing);
    // 已按吸附后的 30 分钟落库
    expect(
      (await saved(tester)).single.startTime,
      baseStart.add(const Duration(minutes: 30)),
    );
    await unmount(tester);
  });

  // 手机实测 font_scale＝1.6：UiScale 把整棵 UI 放大，子树 dp＝屏幕 dp ÷ 1.6。
  // 起拖时混用两套坐标（localToGlobal／指针是屏幕，heightPerMinute 是子树 dp）
  // 会让浮层飞到别处、时间跑 1.6 倍快（D54：用户口径＝直接跟手）。
  testWidgets('font_scale 1.6＝浮层压在块上、拖一小时正好 60 分钟（D54）', (tester) async {
    const outer = Size(400, 800);
    const scale = 1.6;
    await seed();
    await tester.binding.setSurfaceSize(outer);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: MediaQuery(
          data: const MediaQueryData(
            size: outer,
            textScaler: TextScaler.linear(scale),
          ),
          child: const CalendarApp(),
        ),
      ),
    );
    await settle(tester);

    final gesture = await pressBlock(tester);
    // 副本被 Transform.scale 1.05 居中放大，四角会外扩，故比中心
    final source = tester.getCenter(find.byType(EventBlock).first);
    final copy = tester.getCenter(find.byType(EventBlock).last);
    expect((copy - source).distance, lessThan(1.5));

    // getSize 给的是布局尺寸（子树 dp，不含 FittedBox 变换），块本体正好 60 分钟高，
    // 故屏幕上一小时＝（块高＋2dp 间隙）× scale
    final hourPx =
        (tester.getSize(find.byType(EventBlock).first).height +
            AppConstants.blockGap) *
        scale;
    await gesture.moveBy(Offset(0, hourPx));
    await tester.pump(const Duration(milliseconds: 50));
    final moved = baseStart.add(const Duration(minutes: 60));
    expect(
      bubbleText(tester),
      '${TimeUtils.hhmm(moved)} – ${TimeUtils.hhmm(moved.add(const Duration(hours: 1)))}',
    );

    await gesture.up();
    await settle(tester);
    expect((await saved(tester)).single.startTime, moved);
    await unmount(tester);
  });

  testWidgets('拖入顶部边缘热区持续悬停：时间轴自动上滚、时间继续提前且浮层不越出视口', (tester) async {
    final noonStart = today.add(const Duration(hours: 12));
    final noonEnd = noonStart.add(const Duration(hours: 1));
    await DriftEventRepository(
      db,
    ).createEvent(Event.create(title: '午间测试', startTime: noonStart, endTime: noonEnd));
    await pumpHome(tester);

    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    body.jumpToOffset(11.5 * 60 * body.heightPerMinute);
    await settle(tester);

    final bodyRect = tester.getRect(find.byType(CalendarBody));
    final beforeScroll = body.scrollOffset;
    final gesture = await pressBlock(tester);

    await gesture.moveTo(Offset(bodyRect.center.dx, bodyRect.top + 8));
    await tester.pump(const Duration(milliseconds: 20));
    final initialBubble = bubbleText(tester);

    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }

    expect(body.scrollOffset, lessThan(beforeScroll - 100));
    expect(find.byKey(const Key('edgeScrollZoneTop')), findsOneWidget);
    expect(bubbleText(tester), isNot(initialBubble));
    final overlayBlock = tester.getRect(find.byType(EventBlock).last);
    final bubbleRect = tester.getRect(find.byKey(const Key('dragBubble')));
    expect(overlayBlock.top, greaterThanOrEqualTo(bodyRect.top - 1.0));
    expect(bubbleRect.top, greaterThanOrEqualTo(bodyRect.top - 1.0));

    await gesture.up();
    await settle(tester);
    final after = await saved(tester);
    expect(after.single.startTime.isBefore(noonStart.subtract(const Duration(hours: 1))), isTrue);
    expect(after.single.duration, const Duration(hours: 1));
    await unmount(tester);
  });

  testWidgets('拖入底部边缘热区持续悬停：时间轴自动下滚且时间继续延后落库', (tester) async {
    final noonStart = today.add(const Duration(hours: 12));
    final noonEnd = noonStart.add(const Duration(hours: 1));
    await DriftEventRepository(
      db,
    ).createEvent(Event.create(title: '午间测试', startTime: noonStart, endTime: noonEnd));
    await pumpHome(tester);

    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    body.jumpToOffset(10.5 * 60 * body.heightPerMinute);
    await settle(tester);

    final bodyRect = tester.getRect(find.byType(CalendarBody));
    final beforeScroll = body.scrollOffset;
    final gesture = await pressBlock(tester);

    await gesture.moveTo(Offset(bodyRect.center.dx, bodyRect.bottom - 8));
    await tester.pump(const Duration(milliseconds: 20));
    final initialBubble = bubbleText(tester);

    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }

    expect(body.scrollOffset, greaterThan(beforeScroll + 100));
    expect(find.byKey(const Key('edgeScrollZoneBottom')), findsOneWidget);
    expect(bubbleText(tester), isNot(initialBubble));

    await gesture.up();
    await settle(tester);
    final after = await saved(tester);
    expect(after.single.startTime.isAfter(noonEnd), isTrue);
    expect(after.single.duration, const Duration(hours: 1));
    await unmount(tester);
  });
}
