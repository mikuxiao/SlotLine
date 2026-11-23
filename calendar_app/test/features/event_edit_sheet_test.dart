import 'dart:async';

import 'package:calendar_app/core/theme/app_theme.dart';
import 'package:calendar_app/core/widgets/ui_scale.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/widgets/event_edit_sheet.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 与日视图共用时也不能等心跳停止，统一用定步推进。
Future<void> _pump(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder _key(String name) => find.byKey(Key(name));

Future<void> _tap(WidgetTester tester, String name) async {
  // 输入框的延迟 caret reveal 先完成，再滚到目标，避免互相覆盖偏移。
  await _pump(tester);
  await tester.ensureVisible(_key(name));
  await _pump(tester);
  await tester.tap(_key(name));
  await _pump(tester);
}

Future<void> _date(WidgetTester tester, String endpoint, DateTime date) async {
  await _tap(tester, 'eventEdit${endpoint}Date');
  final dialog = find.byType(DatePickerDialog);
  expect(
    tester.widget<DatePickerDialog>(dialog).initialEntryMode,
    DatePickerEntryMode.input,
  );
  final locale = MaterialLocalizations.of(tester.element(dialog));
  await tester.enterText(
    find.descendant(of: dialog, matching: find.byType(TextFormField)),
    locale.formatCompactDate(date),
  );
  await _pump(tester);
  final confirm = find.widgetWithText(TextButton, '确定');
  await tester.ensureVisible(confirm);
  await _pump(tester);
  expect(confirm.hitTestable(), findsOneWidget);
  await tester.tap(confirm);
  await _pump(tester);
  expect(dialog, findsNothing);
}

Future<void> _time(
  WidgetTester tester,
  String endpoint,
  int hour,
  int minute,
) async {
  await _tap(tester, 'eventEdit${endpoint}Time');
  final dialog = find.byType(TimePickerDialog);
  expect(
    tester.widget<TimePickerDialog>(dialog).initialEntryMode,
    TimePickerEntryMode.input,
  );
  final fields = find.descendant(of: dialog, matching: find.byType(TextField));
  expect(fields, findsNWidgets(2));
  await tester.enterText(fields.at(0), hour.toString().padLeft(2, '0'));
  await tester.enterText(fields.at(1), minute.toString().padLeft(2, '0'));
  await _pump(tester);
  final confirm = find.widgetWithText(TextButton, '确定');
  await tester.ensureVisible(confirm);
  await _pump(tester);
  expect(confirm.hitTestable(), findsOneWidget);
  await tester.tap(confirm);
  await _pump(tester);
  expect(dialog, findsNothing);
}

String _value(WidgetTester tester, String name) =>
    (tester.widget<ListTile>(_key(name)).subtitle! as Text).data!;

void main() {
  late AppDatabase db;
  late _RecordingRepository repository;
  late SharedPreferences prefs;
  late Event original;
  late ProviderContainer container;
  late FocusNode entryFocus;
  late List<ShowSnackEvent> snacks;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = _RecordingRepository(db);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
    original = Event.create(
      title: '晨会',
      startTime: DateTime(2026, 11, 22, 9, 7),
      endTime: DateTime(2026, 11, 22, 10, 17),
      color: 0xFF123456,
      location: '会议室',
      notes: '保留其他属性',
    );
    await repository.createEvent(original);
    // 与真实入口一样使用持久化快照（Drift 时间戳精度为秒）。
    original = (await repository.getById(original.id))!;
    snacks = [];
  });

  tearDown(() => db.close());

  Future<void> open(
    WidgetTester tester, {
    double scale = 1,
    double keyboard = 0,
    bool reduceMotion = false,
  }) async {
    entryFocus = FocusNode();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          sharedPreferencesProvider.overrideWithValue(prefs),
          eventRepositoryProvider.overrideWithValue(repository),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              viewInsets: EdgeInsets.only(bottom: keyboard),
              disableAnimations: reduceMotion,
            ),
            child: UiScale(child: child!),
          ),
          home: Consumer(
            builder: (context, ref, child) => Scaffold(
              body: Center(
                child: Wrap(
                  children: [
                    ElevatedButton(
                      key: const Key('openEdit'),
                      focusNode: entryFocus,
                      onPressed: () => showEventEditSheet(context, original),
                      child: const Text('编辑入口'),
                    ),
                    TextButton(
                      key: const Key('undoEdit'),
                      onPressed: () => performUndo(ref),
                      child: const Text('撤销'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await _pump(tester);
    container = ProviderScope.containerOf(tester.element(_key('openEdit')));
    final subscription = container.read(uiEventBusProvider).stream.listen((
      event,
    ) {
      if (event is ShowSnackEvent) snacks.add(event);
    });
    addTearDown(() async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(tester);
      await subscription.cancel();
      entryFocus.dispose();
    });
    entryFocus.requestFocus();
    await tester.pump();
    await tester.tap(_key('openEdit'));
    await _pump(tester);
    expect(find.byType(EventEditSheet), findsOneWidget);
  }

  testWidgets('标题 trim 后单次保存，完整 before/after 入栈并可撤销', (tester) async {
    await open(tester);
    await tester.enterText(_key('eventEditTitle'), '  项目评审  ');
    await _tap(tester, 'eventEditSave');

    expect(find.byType(EventEditSheet), findsNothing);
    final saved = (await repository.getById(original.id))!;
    expect(saved, original.copyWith(title: '项目评审'));
    expect(saved.createdAt, original.createdAt);
    expect(repository.updateCalls, 1);
    final action = container.read(undoStackProvider).single;
    expect(action.before, original);
    expect(action.after, saved);
    expect(snacks.single.message, '已更新记录');
    expect(snacks.single.canUndo, isTrue);

    await _tap(tester, 'undoEdit');
    expect(await repository.getById(original.id), original);
    expect(container.read(undoStackProvider), isEmpty);
    expect(repository.restoreCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('相同内容（包括首尾空格）不写库、不入栈、不提示', (tester) async {
    await open(tester);
    await tester.enterText(_key('eventEditTitle'), '  晨会  ');
    await _tap(tester, 'eventEditSave');
    expect(find.byType(EventEditSheet), findsNothing);
    expect(repository.updateCalls, 0);
    expect(container.read(undoStackProvider), isEmpty);
    expect(snacks, isEmpty);
    expect(
      (await repository.getById(original.id))!.updatedAt,
      original.updatedAt,
    );
  });

  testWidgets('开始日期/分钟变化保持当前时长，跨日与非吸附分钟真实落库', (tester) async {
    await open(tester);
    await _date(tester, 'Start', DateTime(2026, 11, 23));
    expect(_value(tester, 'eventEditEndDate'), '2026-11-23');
    expect(_value(tester, 'eventEditEndTime'), '10:17');
    await _time(tester, 'Start', 23, 53);
    expect(_value(tester, 'eventEditEndDate'), '2026-11-24');
    expect(_value(tester, 'eventEditEndTime'), '01:03');

    // 先改结束，再改开始，须保持“当前”78 分钟而非初始70分钟。
    await _time(tester, 'End', 1, 11);
    expect(_value(tester, 'eventEditStartTime'), '23:53');
    await _time(tester, 'Start', 23, 57);
    expect(_value(tester, 'eventEditEndTime'), '01:15');
    await _tap(tester, 'eventEditSave');
    final saved = (await repository.getById(original.id))!;
    expect(saved.startTime, DateTime(2026, 11, 23, 23, 57));
    expect(saved.endTime, DateTime(2026, 11, 24, 1, 15));
    expect(saved.duration, const Duration(minutes: 78));
    expect(repository.updateCalls, 1);
    expect(await repository.getEventsForDate(DateTime(2026, 11, 22)), isEmpty);
  });

  testWidgets('结束独立编辑，小于5分钟与倒序均留在弹层，5分钟合法', (tester) async {
    await open(tester);
    await _date(tester, 'End', DateTime(2026, 11, 21));
    await _tap(tester, 'eventEditSave');
    expect(find.text('结束时间须至少晚于开始时间 5 分钟'), findsOneWidget);
    expect(repository.updateCalls, 0);
    await _date(tester, 'End', DateTime(2026, 11, 22));
    await _time(tester, 'End', 9, 11);
    await _tap(tester, 'eventEditSave');
    expect(find.byType(EventEditSheet), findsOneWidget);
    expect(repository.updateCalls, 0);
    expect(_value(tester, 'eventEditStartTime'), '09:07');
    await _time(tester, 'End', 9, 12);
    await _tap(tester, 'eventEditSave');
    final saved = (await repository.getById(original.id))!;
    expect(saved.startTime, original.startTime);
    expect(saved.endTime, DateTime(2026, 11, 22, 9, 12));
    expect(saved.duration, const Duration(minutes: 5));
    expect(repository.updateCalls, 1);
  });

  testWidgets('空白标题校验与保存失败保留草稿，重试仅成功后入栈提示', (tester) async {
    await open(tester);
    await tester.enterText(_key('eventEditTitle'), '   ');
    await _tap(tester, 'eventEditSave');
    expect(find.text('请输入标题'), findsOneWidget);
    expect(repository.updateCalls, 0);

    await tester.enterText(_key('eventEditTitle'), '失败后重试');
    repository.failUpdate = true;
    await _tap(tester, 'eventEditSave');
    expect(find.text('保存失败，请重试'), findsOneWidget);
    expect(find.byType(EventEditSheet), findsOneWidget);
    expect(
      tester.widget<TextField>(_key('eventEditTitle')).controller!.text,
      '失败后重试',
    );
    expect(container.read(undoStackProvider), isEmpty);
    expect(snacks, isEmpty);
    expect(await repository.getById(original.id), original);

    repository.failUpdate = false;
    await _tap(tester, 'eventEditSave');
    expect((await repository.getById(original.id))!.title, '失败后重试');
    expect(repository.updateCalls, 2);
    expect(container.read(undoStackProvider), hasLength(1));
    expect(snacks, hasLength(1));
  });

  for (final exit in ['取消', '返回', '遮罩']) {
    testWidgets('$exit 丢弃草稿不落库，标准路由恢复入口焦点', (tester) async {
      await open(tester);
      await tester.enterText(_key('eventEditTitle'), '不应保存');
      if (exit == '取消') {
        await _tap(tester, 'eventEditCancel');
      } else if (exit == '返回') {
        await tester.binding.handlePopRoute();
        await _pump(tester);
      } else {
        await tester.tapAt(const Offset(8, 8));
        await _pump(tester);
      }
      expect(find.byType(EventEditSheet), findsNothing);
      expect(await repository.getById(original.id), original);
      expect(repository.updateCalls, 0);
      expect(container.read(undoStackProvider), isEmpty);
      expect(snacks, isEmpty);
      expect(entryFocus.hasFocus, isTrue);
    });
  }

  testWidgets('保存中禁止重复提交、取消、返回、遮罩和下滑退出', (tester) async {
    await open(tester);
    final gate = Completer<void>();
    repository.writeGate = gate;
    await tester.enterText(_key('eventEditTitle'), '慢保存');
    await tester.ensureVisible(_key('eventEditSave'));
    final save = tester.widget<FilledButton>(_key('eventEditSave')).onPressed!;
    save();
    save(); // 同一帧双击，disabled 重建前也不得重复写库。
    await tester.pump();
    expect(repository.updateCalls, 1);
    expect(
      tester.widget<FilledButton>(_key('eventEditSave')).onPressed,
      isNull,
    );
    expect(
      tester.widget<TextButton>(_key('eventEditCancel')).onPressed,
      isNull,
    );
    expect(tester.widget<TextField>(_key('eventEditTitle')).enabled, isFalse);
    expect(container.read(undoStackProvider), isEmpty);
    expect(snacks, isEmpty);
    await tester.binding.handlePopRoute();
    await _pump(tester);
    await tester.tapAt(const Offset(8, 8));
    await _pump(tester);
    await tester.drag(find.text('编辑记录'), const Offset(0, 350));
    await _pump(tester);
    expect(find.byType(EventEditSheet), findsOneWidget);
    expect(await repository.getById(original.id), original);

    gate.complete();
    await _pump(tester);
    expect(find.byType(EventEditSheet), findsNothing);
    expect((await repository.getById(original.id))!.title, '慢保存');
    expect(container.read(undoStackProvider), hasLength(1));
    expect(snacks, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  for (final scale in [0.9, 1.8]) {
    testWidgets('$scale 横屏键盘下日期和时间输入仍可操作', (tester) async {
      await tester.binding.setSurfaceSize(const Size(640, 360));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await open(tester, scale: scale, keyboard: 140);
      await _date(tester, 'Start', DateTime(2026, 11, 23));
      expect(tester.takeException(), isNull);
      await _time(tester, 'Start', 23, 53);
      expect(tester.takeException(), isNull);
      await _tap(tester, 'eventEditSave');
      expect(
        (await repository.getById(original.id))!.startTime,
        DateTime(2026, 11, 23, 23, 53),
      );
    });

    testWidgets('$scale 小屏横屏及键盘可滚动，控件最终命中至少48dp', (tester) async {
      await tester.binding.setSurfaceSize(const Size(640, 360));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await open(tester, scale: scale, keyboard: 140, reduceMotion: true);
      final route =
          ModalRoute.of(tester.element(find.byType(EventEditSheet)))!
              as ModalBottomSheetRoute<void>;
      expect(route.isScrollControlled, isTrue);
      expect(route.useSafeArea, isTrue);
      expect(route.sheetAnimationStyle, AnimationStyle.noAnimation);
      for (final name in [
        'eventEditTitle',
        'eventEditStartDate',
        'eventEditStartTime',
        'eventEditEndDate',
        'eventEditEndTime',
        'eventEditCancel',
        'eventEditSave',
      ]) {
        await tester.ensureVisible(_key(name));
        await _pump(tester);
        final topLeft = tester.getTopLeft(_key(name));
        final bottomRight = tester.getBottomRight(_key(name));
        expect(
          bottomRight.dx - topLeft.dx,
          greaterThanOrEqualTo(48 - 0.01),
          reason: name,
        );
        expect(
          bottomRight.dy - topLeft.dy,
          greaterThanOrEqualTo(48 - 0.01),
          reason: name,
        );
        expect(_key(name).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.ensureVisible(_key('eventEditTitle'));
      await tester.enterText(_key('eventEditTitle'), '横屏保存');
      await _tap(tester, 'eventEditSave');
      expect((await repository.getById(original.id))!.title, '横屏保存');
      expect(tester.takeException(), isNull);
    });
  }
}

class _RecordingRepository extends DriftEventRepository {
  _RecordingRepository(super.db);

  int updateCalls = 0;
  int restoreCalls = 0;
  bool failUpdate = false;
  Completer<void>? writeGate;

  @override
  Future<void> updateEvent(Event event) async {
    updateCalls++;
    if (writeGate != null) await writeGate!.future;
    if (failUpdate) throw StateError('测试写入失败');
    await super.updateEvent(event);
  }

  @override
  Future<void> restore(Event before) async {
    restoreCalls++;
    await super.restore(before);
  }
}
