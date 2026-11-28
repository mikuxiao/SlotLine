import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/theme/app_theme.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/core/widgets/ui_scale.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/pages/day_view_page.dart';
import 'package:calendar_app/features/calendar/pages/item_editor_page.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/event_action_bar.dart';
import 'package:calendar_app/features/calendar/widgets/event_block.dart';
import 'package:calendar_app/features/calendar/widgets/inline_input_card.dart';
import 'package:calendar_app/features/calendar/widgets/side_drawer.dart';
import 'package:calendar_app/providers/drag_provider.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late AppDatabase db;
  late SharedPreferences prefs;
  final today = TimeUtils.dayStartOf(DateTime.now());
  final start = today.add(const Duration(hours: 9));
  const size = Size(800, 1000);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  });
  tearDown(() => db.close());

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(DayViewPage)));
  DragState drag(WidgetTester tester) =>
      container(tester).read(dragStateProvider);
  Finder block(String id) => find.byWidgetPredicate(
    (widget) =>
        widget is EventBlock && widget.draggable && widget.event.id == id,
  );

  Future<void> unmount(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  }

  Future<Event> pumpHome(
    WidgetTester tester,
    double scale, {
    bool narrow = false,
  }) async {
    final repo = DriftEventRepository(db);
    final event = Event.create(
      title: '短记录',
      startTime: start,
      endTime: start.add(const Duration(minutes: 10)),
    );
    await repo.createEvent(event);
    // 20 分钟不合并为碎片带；三列并排，在窄视口内不足一个触控目标。
    if (narrow) {
      for (var i = 0; i < 2; i++) {
        await repo.createEvent(
          Event.create(
            title: '邻块$i',
            startTime: start,
            endTime: start.add(const Duration(minutes: 20)),
          ),
        );
      }
    }
    final viewport = narrow && scale == 1.8 ? const Size(320, 1000) : size;
    await tester.binding.setSurfaceSize(viewport);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => unmount(tester));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: MediaQuery(
          data: MediaQueryData(
            size: viewport,
            textScaler: TextScaler.linear(scale),
          ),
          child: const CalendarApp(),
        ),
      ),
    );
    await settle(tester);
    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    body.jumpToOffset(8 * 60 * body.heightPerMinute);
    await settle(tester);
    return event;
  }

  Future<void> select(WidgetTester tester, Event event) async {
    await tester.tap(find.byKey(const Key('drawerMenu')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('dayRecords')));
    await settle(tester);
    final record = find.byKey(Key('record-${event.id}'));
    await tester.ensureVisible(record);
    await settle(tester);
    await tester.tap(record);
    await settle(tester);
    expect(find.byType(SideDrawer), findsNothing);
    expect(
      tester.widget<EventActionBar>(find.byType(EventActionBar)).event.id,
      event.id,
    );
    expect(find.byType(ItemEditorPage), findsNothing);
  }

  for (final scale in [0.9, 1.8]) {
    testWidgets('$scale：未选中事件块无内部握把与内嵌热区，且点按不穿透到邻块与底层', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(() => unmount(tester));
      var selected = 0;
      var behind = 0;
      var neighbor = 0;
      final event = Event.create(
        title: '边界',
        startTime: start,
        endTime: start.add(const Duration(hours: 1)),
      );
      Future<void> frame(double widthFactor, double heightFactor) async {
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
              child: MaterialApp(
                theme: AppTheme.light(),
                builder: (context, child) => UiScale(child: child!),
                home: Scaffold(
                  body: Builder(
                    builder: (context) {
                      final m = UiScale.minTouchTargetOf(context);
                      return Stack(
                        children: [
                          Positioned.fill(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => behind++,
                              child: const SizedBox.expand(),
                            ),
                          ),
                          Positioned(
                            left: 40 + m * widthFactor,
                            top: 80,
                            width: m,
                            height: m * heightFactor,
                            child: GestureDetector(
                              key: const Key('neighbor'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () => neighbor++,
                            ),
                          ),
                          Positioned(
                            left: 40,
                            top: 80,
                            width: m * widthFactor,
                            height: m * heightFactor,
                            child: EventBlock(
                              event: event,
                              width: m * widthFactor,
                              height: m * heightFactor,
                              heightPerMinute: 70 / 60,
                              onTap: () => selected++,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await settle(tester);
        expect(
          tester.takeException(),
          isNull,
          reason: '宽=$widthFactor m、高=$heightFactor m 不应产生布局溢出',
        );
      }

      var expectedTaps = 0;
      for (final dimensions in [
        (0.99, 3.0),
        (2.0, 0.99),
        (2.0, 1.0),
        (2.0, 2.99),
        (1.0, 3.0),
      ]) {
        await frame(dimensions.$1, dimensions.$2);
        expect(find.byKey(const Key('blockGrip')), findsNothing);
        expect(find.byKey(const Key('blockResizeTop')), findsNothing);
        expect(find.byKey(const Key('blockResizeBottom')), findsNothing);
        final rect = tester.getRect(find.byType(EventBlock));
        await tester.tapAt(Offset(rect.right - 0.2, rect.center.dy));
        await settle(tester);
        expectedTaps++;
        expect(selected, expectedTaps);
        expect(behind, 0);
        expect(neighbor, 0);
      }
      await tester.tap(find.byKey(const Key('neighbor')));
      await settle(tester);
      expect(neighbor, 1);
      expect(behind, 0);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });

    testWidgets('$scale：短窄块不穿透到邻块/空档，选中后顶底条与精简操作条目标均达标', (tester) async {
      final event = await pumpHome(tester, scale, narrow: true);
      final source = block(event.id);
      final target = UiScale.minTouchTargetOf(tester.element(source));
      if (scale == 1.8) {
        expect(tester.getSize(source).width, lessThan(target));
      }
      expect(tester.getSize(source).height, lessThan(target));
      expect(find.byKey(const Key('blockGrip')), findsNothing);
      expect(find.byKey(const Key('blockResizeTop')), findsNothing);
      expect(find.byKey(const Key('blockResizeBottom')), findsNothing);
      expect(find.byType(EventActionBar), findsNothing);

      // 长按短窄块原地松手直接选中（破局 B），不打开编辑页或新建框
      final hold = await tester.startGesture(tester.getRect(source).center);
      await tester.pump(
        AppConstants.longPressDragDuration + const Duration(milliseconds: 60),
      );
      await hold.up();
      await settle(tester);
      expect(
        tester.widget<EventActionBar>(find.byType(EventActionBar)).event.id,
        event.id,
      );
      expect(find.byType(InlineInputCard), findsNothing);
      expect(find.byType(ItemEditorPage), findsNothing);

      // 选中后取消，再验证通过抽屉列表选中也同步一致
      await tester.tap(find.byKey(const Key('closeEventActions')));
      await settle(tester);
      expect(find.byType(EventActionBar), findsNothing);

      await select(tester, event);

      // 时间轴顶/底拉伸条居中紧致、互不重叠，不吞并相邻时段
      final resizeRects = <Rect>[];
      for (final key in ['blockResizeTop', 'blockResizeBottom']) {
        final finder = find.byKey(Key(key));
        final rect = tester.getRect(finder);
        expect(
          rect.width,
          lessThanOrEqualTo(AppConstants.resizeHandleHitWidth * scale + 0.5),
        );
        expect(rect.width, greaterThanOrEqualTo(44.0 * scale - 0.5));
        expect(
          rect.height,
          lessThanOrEqualTo(
            (AppConstants.resizeHandleOutward +
                    AppConstants.resizeHandleMaxInward) *
                scale +
                0.5,
          ),
        );
        expect(
          rect.height,
          greaterThanOrEqualTo(AppConstants.resizeHandleOutward * scale - 0.5),
        );
        for (final other in resizeRects) {
          expect(rect.overlaps(other), isFalse);
        }
        resizeRects.add(rect);
      }

      // 精简操作条三键（编辑/删除/取消）互不重叠且触控尺寸 ≥48dp
      final barTargets = <Rect>[];
      for (final key in [
        'editSelectedEvent',
        'deleteSelectedEvent',
        'closeEventActions',
      ]) {
        final finder = find.byKey(Key(key));
        final rect = tester.getRect(finder);
        expect(rect.width, greaterThanOrEqualTo(48 - 0.01));
        expect(rect.height, greaterThanOrEqualTo(48 - 0.01));
        expect(
          tester.getSize(finder).width,
          greaterThanOrEqualTo(target - 0.01),
        );
        expect(
          tester.getSize(finder).height,
          greaterThanOrEqualTo(target - 0.01),
        );
        for (final other in barTargets) {
          expect(rect.overlaps(other), isFalse);
        }
        barTargets.add(rect);
      }
      await tester.tap(find.byKey(const Key('editSelectedEvent')));
      await settle(tester);
      expect(
        tester.widget<ItemEditorPage>(find.byType(ItemEditorPage)).event!.id,
        event.id,
      );
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });

    for (final mode in [
      DragMode.moving,
      DragMode.resizingTop,
      DragMode.resizingBottom,
    ]) {
      testWidgets('$scale：短块 $mode 锚定真实几何、增量不跳，取消不落库', (tester) async {
        final event = await pumpHome(tester, scale);
        await select(tester, event);
        final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
        final beforeOffset = body.scrollOffset;
        final source = tester.getRect(block(event.id));
        final TestGesture gesture;
        if (mode == DragMode.moving) {
          gesture = await tester.startGesture(tester.getCenter(block(event.id)));
          await tester.pump(const Duration(milliseconds: 250));
        } else {
          final key = mode == DragMode.resizingTop
              ? 'blockResizeTop'
              : 'blockResizeBottom';
          gesture = await tester.startGesture(
            tester.getCenter(find.byKey(Key(key))),
          );
          await tester.pump();
        }
        expect(drag(tester).mode, mode);
        expect(drag(tester).currentStart, event.startTime);
        expect(drag(tester).currentEnd, event.endTime);
        final origin = drag(tester).rect;
        expect(origin.left, closeTo(source.left / scale, 0.1));
        expect(origin.top, closeTo(source.top / scale, 0.1));
        expect(origin.width, closeTo(source.width / scale, 0.1));
        // 高度在取消后核对，避免几何回归遮住增量/取消路径的断言。
        // 顶边/移动往前 30 分钟，底边往后 30 分钟，均从按下点累计。
        final sign = mode == DragMode.resizingBottom ? 1 : -1;
        final delta = sign * 30 * body.heightPerMinute;
        await gesture.moveBy(Offset(0, delta * scale / 2));
        await tester.pump();
        await gesture.moveBy(Offset(0, delta * scale / 2));
        await tester.pump();
        expect(
          drag(tester).currentStart,
          mode == DragMode.resizingBottom
              ? event.startTime
              : event.startTime.subtract(const Duration(minutes: 30)),
        );
        expect(drag(tester).currentEnd, switch (mode) {
          DragMode.resizingTop => event.endTime,
          // 09:10 + 30 分钟吸附到 09:30；浮层仍按原始增量跟手。
          DragMode.resizingBottom => event.startTime.add(
            const Duration(minutes: 30),
          ),
          _ => event.endTime.subtract(const Duration(minutes: 30)),
        });
        expect(
          drag(tester).rect.top,
          closeTo(
            origin.top + (mode == DragMode.resizingBottom ? 0 : delta),
            0.1,
          ),
        );
        expect(
          drag(tester).rect.bottom,
          closeTo(
            origin.bottom + (mode == DragMode.resizingTop ? 0 : delta),
            0.1,
          ),
        );
        expect(body.scrollOffset, closeTo(beforeOffset, 0.1));
        await gesture.cancel();
        await settle(tester);
        expect(drag(tester).isActive, isFalse);
        final saved = (await DriftEventRepository(db).getEventsForDate(today))
            .single;
        expect(saved.startTime, event.startTime);
        expect(saved.endTime, event.endTime);
        expect(find.byKey(const Key('snackUndo')), findsNothing);
        expect(origin.height, closeTo(source.height / scale, 0.1));
        expect(tester.takeException(), isNull);
        await unmount(tester);
      });
    }
  }

  testWidgets('单击直接进全屏编辑页，长按原地松手亮拖手与操作条并支持编辑与删除撤销', (tester) async {
    final event = await pumpHome(tester, 1);
    final bodyRect = tester.getRect(find.byType(CalendarBody));
    final repo = DriftEventRepository(db);

    // 1. 单击事件块：一步直达全屏编辑页，修改标题并保存可撤销
    await tester.tap(block(event.id));
    await settle(tester);
    expect(find.byType(ItemEditorPage), findsOneWidget);
    await tester.enterText(find.byKey(const Key('eventEditTitle')), '原位更新标题');
    await tester.tap(find.byKey(const Key('eventEditSave')));
    await settle(tester);
    expect(find.byType(ItemEditorPage), findsNothing);
    expect((await repo.getEventsForDate(today)).single.title, '原位更新标题');
    expect(find.byKey(const Key('snackUndo')), findsOneWidget);
    await tester.tap(find.byKey(const Key('snackUndo')));
    await settle(tester);
    expect((await repo.getEventsForDate(today)).single.title, event.title);

    // 2. 长按原地松手：进入选中态，亮出顶/底拖手与操作条，不弹出原位输入框
    final hold = await tester.startGesture(tester.getCenter(block(event.id)));
    await tester.pump(
      AppConstants.longPressDragDuration + const Duration(milliseconds: 60),
    );
    await hold.up();
    await settle(tester);
    expect(find.byKey(const Key('blockResizeTop')), findsOneWidget);
    expect(find.byKey(const Key('blockResizeBottom')), findsOneWidget);
    expect(find.byType(EventActionBar), findsOneWidget);
    expect(find.byType(ItemEditorPage), findsNothing);
    expect(find.byKey(const Key('selectedEventTitleField')), findsNothing);

    // 3. 点空白取消选中
    await tester.tapAt(bodyRect.bottomCenter - const Offset(0, 80));
    await settle(tester);
    expect(find.byType(EventActionBar), findsNothing);
    expect(find.byKey(const Key('blockResizeTop')), findsNothing);

    // 4. 再次长按选中并通过操作条「编辑详情」打开全屏页后取消，再点操作条删除键可撤销
    final holdAgain = await tester.startGesture(
      tester.getCenter(block(event.id)),
    );
    await tester.pump(
      AppConstants.longPressDragDuration + const Duration(milliseconds: 60),
    );
    await holdAgain.up();
    await settle(tester);
    expect(find.byType(EventActionBar), findsOneWidget);
    await tester.tap(find.byKey(const Key('editSelectedEvent')));
    await settle(tester);
    expect(
      tester.widget<ItemEditorPage>(find.byType(ItemEditorPage)).event!.id,
      event.id,
    );
    await tester.tap(find.byKey(const Key('eventEditCancel')));
    await settle(tester);
    expect(find.byType(ItemEditorPage), findsNothing);

    // 5. 点精简操作条删除键 → 落库删除并用 Snackbar 撤销恢复
    await tester.tap(find.byKey(const Key('deleteSelectedEvent')));
    await settle(tester);
    expect(await repo.getEventsForDate(today), isEmpty);
    expect(find.byKey(const Key('snackUndo')), findsOneWidget);

    await tester.tap(find.byKey(const Key('snackUndo')));
    await settle(tester);
    expect((await repo.getEventsForDate(today)).single.id, event.id);
    await unmount(tester);
  });

  testWidgets('短块长按跨日后继续跟手并落库，撤销回原日', (tester) async {
    final event = await pumpHome(tester, 1);
    await select(tester, event);
    final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
    final origin = tester.getCenter(block(event.id));
    final gesture = await tester.startGesture(origin);
    await tester.pump(const Duration(milliseconds: 250));
    await gesture.moveTo(Offset(size.width - 10, origin.dy));
    for (var i = 0; i < 17; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    final tomorrow = today.add(const Duration(days: 1));
    expect(container(tester).read(currentDateProvider), tomorrow);
    expect(drag(tester).dayShift, 1);
    expect(block(event.id), findsNothing);
    await gesture.moveTo(origin - Offset(0, body.heightPerMinute * 30));
    await tester.pump();
    final movedStart = event.startTime.add(
      const Duration(hours: 23, minutes: 30),
    );
    expect(drag(tester).currentStart, movedStart);
    await gesture.up();
    await settle(tester);
    final repo = DriftEventRepository(db);
    expect(await repo.getEventsForDate(today), isEmpty);
    final moved = (await repo.getEventsForDate(tomorrow)).single;
    expect(moved.startTime, movedStart);
    expect(moved.duration, event.duration);
    final undoButton = tester.getRect(find.byKey(const Key('snackUndo')));
    final actions = tester.getRect(find.byType(EventActionBar));
    expect(undoButton.bottom, lessThanOrEqualTo(actions.top));
    expect(
      find.byKey(const Key('editSelectedEvent')).hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('snackUndo')));
    await settle(tester);
    expect(
      (await repo.getEventsForDate(today)).single.startTime,
      event.startTime,
    );
    expect(await repo.getEventsForDate(tomorrow), isEmpty);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });
}
