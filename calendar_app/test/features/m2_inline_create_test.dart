import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/pages/day_view_page.dart';
import 'package:calendar_app/features/calendar/widgets/back_to_now.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/event_edit_sheet.dart';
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
/// Enter／点框外＝落库并立即渲染，空内容＝取消；默认一小时，小选区不提供微小手柄。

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

  /// 空白库：整日无事件，点哪一格都是空档。
  /// [slowWrites]：真机 drift 在后台 isolate 写库，await 会跨好几帧；内存库同帧就回来，
  /// 不加延迟复现不了「await 期间页面重建」那条时序。
  Future<void> pumpEmptyHome(
    WidgetTester tester, {
    bool slowWrites = false,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
          if (slowWrites)
            eventRepositoryProvider.overrideWithValue(
              _SlowCreateRepository(db),
            ),
        ],
        child: const CalendarApp(),
      ),
    );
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

    // 起始对齐所在 30 分钟槽位顶部；时长等于当前颗粒度（D75，出厂 30 分钟）
    expect(slotOf(tester).durationInMinutes, 30);
    final range = rangeMinutes(tester);
    expect(range[0] % 30, 0);
    expect(range[1] - range[0], 30);
    expect(find.byKey(const Key('durationChip1小时')), findsNothing);

    await unmount(tester);
  });

  for (final minutes in [120, -90]) {
    testWidgets('空白长按平移 $minutes 分钟保留当前颗粒度时长并按新起点保存', (tester) async {
      await pumpEmptyHome(tester);
      final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
      body.jumpToOffset(300 * body.heightPerMinute);
      await settle(tester);
      final origin = tester.getRect(find.byType(CalendarBody)).center;
      final beforeOffset = body.scrollOffset;
      final gesture = await tester.startGesture(origin);
      await tester.pump(const Duration(milliseconds: 600));
      final anchor = slotOf(tester).startDateTime;
      await gesture.moveBy(Offset(0, minutes * body.heightPerMinute));
      await tester.pump();
      await gesture.up();
      await settle(tester);
      final selection = slotOf(tester);
      expect(selection.durationInMinutes, 30);
      expect(selection.startDateTime, anchor.add(Duration(minutes: minutes)));
      expect(body.scrollOffset, closeTo(beforeOffset, 1));
      await tester.enterText(find.byType(TextField), '拖选范围');
      await commitByDone(tester);
      final saved = await DriftEventRepository(db).getEventsForDate(today);
      expect(saved.single.duration.inMinutes, 30);
      expect(saved.single.startTime, selection.startDateTime);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
  }

  testWidgets('输入标题 → Enter 落库并立即渲染，默认等于当前颗粒度（§8.1／D75）', (tester) async {
    await pumpEmptyHome(tester, slowWrites: true);
    await tapEmptySlot(tester);
    final startMinutes = slotOf(tester).startDateTime
        .difference(today)
        .inMinutes;

    await tester.enterText(find.byType(TextField), '夜跑');
    await settle(tester);

    expect(rangeMinutes(tester)[1] - rangeMinutes(tester)[0], 30);

    await commitByDone(tester);

    expect(find.byType(InlineInputCard), findsNothing);
    // 模拟器实测回归：卡片拆树前那一帧回推选区，曾把输入态复活、底部工具条残留
    expect(find.byKey(const Key('inlineRangeText')), findsNothing);
    expect(container(tester).read(inlineInputProvider), isNull);
    final saved = await DriftEventRepository(db).getEventsForDate(today);
    expect(saved, hasLength(1));
    expect(saved.single.title, '夜跑');
    expect(saved.single.duration, const Duration(minutes: 30));
    expect(saved.single.startTime.difference(today).inMinutes, startMinutes);
    // 事件流回推，块立即渲染
    expect(find.text('夜跑'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('点工具条「完成」＝落库，工具条与输入块一起收起', (tester) async {
    await pumpEmptyHome(tester, slowWrites: true);
    await tapEmptySlot(tester);
    await tester.enterText(find.byType(TextField), '写周报');
    await settle(tester);

    await tester.tap(find.byKey(const Key('inlineSubmit')));
    await settle(tester);

    expect(find.byType(InlineInputCard), findsNothing);
    expect(find.byKey(const Key('inlineRangeText')), findsNothing);
    expect(container(tester).read(inlineInputProvider), isNull);
    expect(find.byType(BackToNow), findsOneWidget);
    final saved = await DriftEventRepository(db).getEventsForDate(today);
    expect(saved.single.title, '写周报');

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

  testWidgets('长按拖选同样接内联输入，拖拽只平移选区、时长保持默认档', (tester) async {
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

  for (final scale in [0.9, 1.8]) {
    testWidgets('缩放 $scale：选区无中间拖动图标，统一提供紧致居中顶/底拉伸条并可拉长落库', (tester) async {
      const size = Size(800, 1000);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appDatabaseProvider.overrideWithValue(db),
          ],
          child: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
            ),
            child: const CalendarApp(),
          ),
        ),
      );
      await settle(tester);
      final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
      body.jumpToOffset(300 * body.heightPerMinute);
      await settle(tester);
      await tapEmptySlot(tester);
      final before = slotOf(tester);
      expect(before.durationInMinutes, 30);
      expect(find.byKey(const Key('inlineMoveGrip')), findsNothing);
      final topHandle = find.byKey(const Key('inlineResizeTop'));
      final bottomHandle = find.byKey(const Key('inlineResizeBottom'));
      expect(topHandle, findsOneWidget);
      expect(bottomHandle, findsOneWidget);
      final topRect = tester.getRect(topHandle);
      final bottomRect = tester.getRect(bottomHandle);
      expect(
        topRect.width,
        lessThanOrEqualTo(AppConstants.resizeHandleHitWidth * scale + 0.5),
      );
      expect(
        bottomRect.width,
        lessThanOrEqualTo(AppConstants.resizeHandleHitWidth * scale + 0.5),
      );
      expect(
        topRect.height,
        lessThanOrEqualTo(
          (AppConstants.resizeHandleOutward +
                  AppConstants.resizeHandleMaxInward) *
              scale +
              0.5,
        ),
      );
      expect(
        bottomRect.height,
        lessThanOrEqualTo(
          (AppConstants.resizeHandleOutward +
                  AppConstants.resizeHandleMaxInward) *
              scale +
              0.5,
        ),
      );
      expect(topRect.overlaps(bottomRect), isFalse);

      final drag = await tester.startGesture(bottomRect.center);
      await drag.moveBy(Offset(0, 30 * body.heightPerMinute * scale));
      await settle(tester);
      await drag.up();
      await settle(tester);
      expect(slotOf(tester).durationInMinutes, 60);

      await tester.enterText(find.byType(TextField), '短选区拉伸草稿');
      await commitByDone(tester);
      final saved = (await DriftEventRepository(db).getEventsForDate(today))
          .single;
      expect(saved.startTime, before.startDateTime);
      expect(saved.duration.inMinutes, 60);
      expect(saved.title, '短选区拉伸草稿');
      await tester.tap(find.byKey(const Key('drawerMenu')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('dayRecords')));
      await settle(tester);
      final edit = find.byKey(Key('edit-${saved.id}'));
      await tester.ensureVisible(edit);
      await settle(tester);
      await tester.tap(edit);
      await settle(tester);
      expect(
        tester.widget<EventEditSheet>(find.byType(EventEditSheet)).event.id,
        saved.id,
      );
      expect(find.byKey(const Key('eventEditStartTime')), findsOneWidget);
      expect(find.byKey(const Key('eventEditEndTime')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
  }

  testWidgets('双指缩放保持焦点时刻、不误建选区，松手恢复滚动', (tester) async {
    await pumpEmptyHome(tester);
    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    body.jumpToOffset(300);
    await settle(tester);
    final rect = tester.getRect(find.byType(CalendarBody));
    final center = rect.center;
    final initial = body.heightPerMinute;
    final minute = (body.scrollOffset + rect.height / 2) / initial;
    final first = await tester.startGesture(
      center - const Offset(0, 50),
      pointer: 1,
    );
    final second = await tester.startGesture(
      center + const Offset(0, 50),
      pointer: 2,
    );
    await tester.pump();
    await first.moveBy(const Offset(0, -20));
    await tester.pump();
    await second.moveBy(const Offset(0, 20));
    await settle(tester);
    expect(body.heightPerMinute, closeTo(initial * 1.4, 0.01));
    expect(
      (body.scrollOffset + rect.height / 2) / body.heightPerMinute,
      closeTo(minute, 1),
    );
    await second.up();
    await first.up();
    await settle(tester);
    expect(find.byType(InlineInputCard), findsNothing);
    final offset = body.scrollOffset;
    await tester.dragFrom(center, const Offset(0, -80));
    await settle(tester);
    expect(body.scrollOffset, greaterThan(offset));
    await unmount(tester);
  });

  testWidgets('系统字体放大＝整棵 UI 等比放大，块内字号不单独膨胀', (tester) async {
    const outer = Size(800, 600);
    const scale = 1.6; // 手机实测 font_scale＝1.6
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

    final inner = MediaQuery.of(tester.element(find.byType(DayViewPage)));
    // 子树内部仍锁 noScaling（备案5 档位按 1.0 实算，字号不能单独跑）
    expect(inner.textScaler, TextScaler.noScaling);
    // dp 坐标系等比收缩＝整棵 UI 被放大：几何与文字一起变大，比例不变
    expect(inner.size.width, closeTo(outer.width / scale, 0.5));
    expect(inner.size.height, closeTo(outer.height / scale, 0.5));
    // 物理尺寸＝设计尺寸 × scale（getRect 走全局坐标，含 Transform）
    final strip = tester.getRect(find.byType(WeekStrip));
    expect(strip.width, closeTo(outer.width, 0.5));
    expect(
      strip.height,
      closeTo(tester.getSize(find.byType(WeekStrip)).height * scale, 0.5),
    );

    await unmount(tester);
  });

  testWidgets('D75：点空白槽只在当前颗粒度格内创建，不覆盖后续已有事件（15:30 格不盖 16:00 运动）', (
    tester,
  ) async {
    final repo = DriftEventRepository(db);
    await repo.createEvent(
      Event.create(
        title: '运动',
        startTime: today.add(const Duration(hours: 16)),
        endTime: today.add(const Duration(hours: 17)),
      ),
    );
    await pumpEmptyHome(tester);

    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    body.jumpToOffset(14 * 60 * body.heightPerMinute);
    await settle(tester);

    // 点击 15:30–16:00 空白槽，只创建 15:30–16:00（30 分钟），绝不覆盖 16:00「运动」
    final bodyRect = tester.getRect(find.byType(CalendarBody));
    final y1540 =
        bodyRect.top + (15 * 60 + 40) * body.heightPerMinute - body.scrollOffset;
    await tester.tapAt(Offset(bodyRect.center.dx, y1540));
    await settle(tester);

    final selection = slotOf(tester);
    expect(selection.startDateTime, today.add(const Duration(hours: 15, minutes: 30)));
    expect(selection.durationInMinutes, 30);
    final cardRect = tester.getRect(find.byType(InlineInputCard));
    expect(cardRect.height, closeTo(30 * body.heightPerMinute, 1.0));

    await unmount(tester);
  });

  testWidgets('选区顶底条热区紧凑居中，直接点击紧邻下方 30 分钟空白槽可顺畅提交并新建', (tester) async {
    await pumpEmptyHome(tester);

    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    body.jumpToOffset(11 * 60 * body.heightPerMinute);
    await settle(tester);

    final bodyRect = tester.getRect(find.byType(CalendarBody));
    double yForMinute(int minute) =>
        bodyRect.top + minute * body.heightPerMinute - body.scrollOffset;

    // 1. 点击 13:30–14:00 空白槽开框并填写标题
    await tester.tapAt(Offset(bodyRect.center.dx, yForMinute(13 * 60 + 45)));
    await settle(tester);
    expect(
      slotOf(tester).startDateTime,
      today.add(const Duration(hours: 13, minutes: 30)),
    );
    expect(slotOf(tester).durationInMinutes, 30);

    await tester.enterText(find.byType(TextField), '午后整理');
    await settle(tester);

    // 2. 点击紧邻下方的 14:00–14:30 左侧空白槽（不被底部拉伸条拦截）
    await tester.tapAt(
      Offset(
        bodyRect.left + AppConstants.timeAxisWidth + 24,
        yForMinute(14 * 60 + 15),
      ),
    );
    await settle(tester);

    var saved = await DriftEventRepository(db).getEventsForDate(today);
    expect(saved, hasLength(1));
    expect(saved.single.title, '午后整理');
    expect(
      saved.single.startTime,
      today.add(const Duration(hours: 13, minutes: 30)),
    );
    expect(slotOf(tester).startDateTime, today.add(const Duration(hours: 14)));
    expect(slotOf(tester).durationInMinutes, 30);

    // 3. 再次填写并直接点击紧邻下方 14:30–15:00 中央区域（+15min > 10dp outward），同样顺畅切换
    await tester.enterText(find.byType(TextField), '再建一段');
    await settle(tester);
    await tester.tapAt(Offset(bodyRect.center.dx, yForMinute(14 * 60 + 45)));
    await settle(tester);

    saved = await DriftEventRepository(db).getEventsForDate(today);
    expect(saved, hasLength(2));
    expect(
      slotOf(tester).startDateTime,
      today.add(const Duration(hours: 14, minutes: 30)),
    );
    expect(slotOf(tester).durationInMinutes, 30);

    await unmount(tester);
  });
}

class _SlowCreateRepository extends DriftEventRepository {
  _SlowCreateRepository(super.db);

  @override
  Future<void> createEvent(Event event) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return super.createEvent(event);
  }
}
