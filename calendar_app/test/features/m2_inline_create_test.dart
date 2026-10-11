import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/pages/day_view_page.dart';
import 'package:calendar_app/features/calendar/widgets/back_to_now.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/inline_input_card.dart';
import 'package:calendar_app/features/calendar/widgets/week_strip.dart';
import 'package:calendar_app/providers/inline_input_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// M2／T8 验收（§8.1）：点空档出时间块＋内联输入，不弹对话框；
/// Enter／点框外＝落库并立即渲染，空内容＝取消；时长只有半小时／1 小时两档。

/// currentTimeProvider 每分钟心跳，禁 pumpAndSettle（同 M1 约定）
Future<void> settle(WidgetTester tester) async {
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

  /// 空白库：整日无事件，点哪一格都是空档
  Future<void> pumpEmptyHome(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: <Override>[
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWithValue(db),
      ],
      child: const CalendarApp(),
    ));
    await settle(tester);
  }

  /// 拆树让 Riverpod 容器释放，drift 收尾的 Timer(0) 需要推进时钟
  Future<void> unmount(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  }

  Future<void> tapEmptySlot(WidgetTester tester, {double dy = 0}) async {
    final rect = tester.getRect(find.byType(CalendarBody));
    await tester.tapAt(Offset(rect.center.dx, rect.center.dy + dy));
    await settle(tester);
  }

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(DayViewPage)));

  slotOf(WidgetTester tester) =>
      container(tester).read(inlineInputProvider)!.selection;

  /// 当前时间提示「HH:mm – HH:mm」
  String rangeText(WidgetTester tester) =>
      (tester.widget(find.byKey(const Key('inlineRangeText'))) as Text).data!;

  List<int> rangeMinutes(WidgetTester tester) {
    final parts = rangeText(tester).split(' – ');
    int m(String hhmm) {
      final p = hhmm.split(':');
      return int.parse(p.first) * 60 + int.parse(p.last);
    }

    return <int>[m(parts.first), m(parts.last)];
  }

  Future<void> commitByDone(WidgetTester tester) async {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
  }

  testWidgets('点空档 → 时间块＋内联输入，不弹对话框（T8）', (tester) async {
    await pumpEmptyHome(tester);
    await tapEmptySlot(tester);

    expect(find.byType(InlineInputCard), findsOneWidget);
    expect(find.byKey(const Key('inlineRangeText')), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('添加标题'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    // 输入态不出现右下角回当前药丸（§6.3 层级）
    expect(find.byType(BackToNow), findsNothing);

    // 默认档＝30 分钟，起始吸附到 30 分整
    expect(slotOf(tester).durationInMinutes,
        AppConstants.defaultDurationMinutes);
    final range = rangeMinutes(tester);
    expect(range[0] % 30, 0);
    expect(range[1] - range[0], 30);
    // 两个标准档胶囊都在
    expect(find.byKey(const Key('durationChip30分钟')), findsOneWidget);
    expect(find.byKey(const Key('durationChip1小时')), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('输入标题 → 切 1 小时 → Enter 落库并立即渲染（§8.1）', (tester) async {
    await pumpEmptyHome(tester);
    await tapEmptySlot(tester);
    final startMinutes = slotOf(tester).startDateTime
            .difference(today)
            .inMinutes;

    await tester.enterText(find.byType(TextField), '夜跑');
    await settle(tester);
    await tester.tap(find.byKey(const Key('durationChip1小时')));
    await settle(tester);

    expect(slotOf(tester).durationInMinutes, 60);
    expect(rangeMinutes(tester)[1] - rangeMinutes(tester)[0], 60);

    await commitByDone(tester);

    expect(find.byType(InlineInputCard), findsNothing);
    final saved = await DriftEventRepository(db).getEventsForDate(today);
    expect(saved, hasLength(1));
    expect(saved.single.title, '夜跑');
    expect(saved.single.duration, const Duration(hours: 1));
    expect(saved.single.startTime.difference(today).inMinutes, startMinutes);
    // 事件流回推，块立即渲染
    expect(find.text('夜跑'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('空内容收键盘＝取消，不创建', (tester) async {
    await pumpEmptyHome(tester);
    await tapEmptySlot(tester);
    expect(find.byType(InlineInputCard), findsOneWidget);

    await commitByDone(tester);

    expect(find.byType(InlineInputCard), findsNothing);
    // 工具条常驻在层里，无输入态时自己收成空壳
    expect(find.byKey(const Key('inlineRangeText')), findsNothing);
    expect(await DriftEventRepository(db).getEventsForDate(today), isEmpty);
    await unmount(tester);
  });

  testWidgets('点其他空档＝提交当前＋新槽重开，草稿不带过去（§9.3）', (tester) async {
    await pumpEmptyHome(tester);
    await tapEmptySlot(tester);
    await tester.enterText(find.byType(TextField), '读书');
    await settle(tester);

    await tapEmptySlot(tester, dy: -120);

    final saved = await DriftEventRepository(db).getEventsForDate(today);
    expect(saved, hasLength(1));
    expect(saved.single.title, '读书');
    expect(find.byType(InlineInputCard), findsOneWidget);
    expect(container(tester).read(inlineInputProvider)!.draft, isEmpty);
    expect(slotOf(tester).startDateTime, isNot(saved.single.startTime));

    await unmount(tester);
  });

  testWidgets('长按拖选同样接内联输入，时长仍是标准档', (tester) async {
    await pumpEmptyHome(tester);
    final rect = tester.getRect(find.byType(CalendarBody));
    final from = Offset(rect.center.dx, rect.center.dy - 40);

    final gesture = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 600)); // 过长按阈值
    await settle(tester);

    expect(find.byType(InlineInputCard), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    final before = slotOf(tester);

    await gesture.moveBy(const Offset(0, 40));
    await settle(tester);
    await gesture.up();
    await settle(tester);

    final after = slotOf(tester);
    expect(after.startDateTime.isAfter(before.startDateTime), isTrue);
    expect(TimeUtils.minutesOfDay(after.startDateTime) % 30, 0);
    expect(after.durationInMinutes, 30);

    await unmount(tester);
  });

  testWidgets('系统字体放大＝整棵 UI 等比放大，块内字号不单独膨胀', (tester) async {
    const outer = Size(800, 600);
    const scale = 1.6; // 手机实测 font_scale＝1.6
    await tester.binding.setSurfaceSize(outer);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(ProviderScope(
      overrides: <Override>[
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWithValue(db),
      ],
      child: MediaQuery(
        data: const MediaQueryData(size: outer, textScaler: TextScaler.linear(scale)),
        child: const CalendarApp(),
      ),
    ));
    await settle(tester);

    final inner = MediaQuery.of(tester.element(find.byType(DayViewPage)));
    // 子树内部仍锁 noScaling（备案5 档位按 1.0 实算，字号不能单独跑）
    expect(inner.textScaler, TextScaler.noScaling);
    // dp 坐标系等比收缩＝整棵 UI 被放大：几何与文字一起变大，比例不变
    expect(inner.size.width, closeTo(outer.width / scale, 0.5));
    expect(inner.size.height, closeTo(outer.height / scale, 0.5));
    // 物理尺寸＝设计尺寸 × scale（getRect 走全局坐标，含 Transform）
    final strip = tester.getRect(find.byType(WeekStrip));
    expect(strip.width, closeTo(outer.width, 0.5));
    expect(strip.height, closeTo(AppConstants.weekStripHeight * scale, 0.5));

    await unmount(tester);
  });
}
