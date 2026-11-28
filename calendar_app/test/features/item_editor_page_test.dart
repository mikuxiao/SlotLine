import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/constants/colors.dart';
import 'package:calendar_app/core/theme/app_theme.dart';
import 'package:calendar_app/core/utils/media_picker.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/core/widgets/ui_scale.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/models/file_shelf_models.dart';
import 'package:calendar_app/data/models/item_meta_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:calendar_app/features/calendar/pages/item_editor_page.dart';
import 'package:calendar_app/features/calendar/widgets/bottom_nav_bar.dart';
import 'package:calendar_app/features/calendar/widgets/calendar_body.dart';
import 'package:calendar_app/features/calendar/widgets/event_action_bar.dart';
import 'package:calendar_app/features/calendar/widgets/event_block.dart';
import 'package:calendar_app/providers/file_shelf_provider.dart';
import 'package:calendar_app/providers/item_meta_provider.dart';
import 'package:calendar_app/providers/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  late DriftEventRepository repo;
  late SharedPreferences prefs;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = DriftEventRepository(db);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() => db.close());

  Future<void> tapKey(WidgetTester tester, Key key) async {
    await _settle(tester);
    final finder = find.byKey(key);
    await tester.ensureVisible(finder);
    await _settle(tester);
    await tester.tap(finder);
    await _settle(tester);
  }

  Future<void> unmount(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  }

  group('ItemMeta 模型与双向关联持久化', () {
    test('JSON 往返与双向前后置同步、复制、删除恢复', () async {
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(itemMetaProvider.notifier);
      final refA = ItemRef.forEvent('ev-a');
      final refB = ItemRef.forTodo('td-b');

      notifier.saveMeta(
        refA,
        ItemMeta(
          priority: ItemPriority.high,
          repeatRule: RepeatRule.weekdays,
          reminder: ReminderOption.before15m,
          plannedStart: DateTime(2026, 11, 28, 9, 0),
          dueDate: DateTime(2026, 11, 28, 10, 0),
          tags: const ['核心', '设计'],
          predecessorRefs: [refB],
          links: const [ItemLink(url: 'https://example.com', title: '原型')],
          imagePaths: const ['/tmp/mock.png'],
        ),
      );

      final state = container.read(itemMetaProvider);
      expect(state.metaFor(refA).priority, ItemPriority.high);
      expect(state.metaFor(refA).predecessorRefs, [refB]);
      // 双向同步：B 自动获得 A 作为后续
      expect(state.metaFor(refB).successorRefs, [refA]);
      expect(state.allTags, ['核心', '设计']);

      // 从持久化重建依然保留
      final restored = ItemMetaState.fromJsonString(state.toJsonString());
      expect(restored.metaFor(refA), state.metaFor(refA));
      expect(restored.metaFor(refB).successorRefs, [refA]);

      // 复制：只复制属性不泄漏前后置关系
      final refCopy = ItemRef.forEvent('ev-copy');
      notifier.duplicateMeta(refA, refCopy);
      expect(
        container.read(itemMetaProvider).metaFor(refCopy).priority,
        ItemPriority.high,
      );
      expect(
        container.read(itemMetaProvider).metaFor(refCopy).predecessorRefs,
        isEmpty,
      );

      // 删除 A 后清理 B 上的关联，并可从快照恢复
      final snap = notifier.deleteMeta(refA);
      expect(container.read(itemMetaProvider).metaFor(refB).successorRefs, isEmpty);
      notifier.restoreSnapshot(snap);
      expect(container.read(itemMetaProvider).metaFor(refB).successorRefs, [refA]);
    });
  });

  group('方案 4 全屏编辑页（16 项字段 + 左滑保存返回）', () {
    testWidgets('日程全屏编辑页支持完整 16 项字段编辑与左滑保存返回', (tester) async {
      final today = TimeUtils.dayStartOf(DateTime.now());
      final event = Event.create(
        title: '初版日程',
        startTime: today.add(const Duration(hours: 9)),
        endTime: today.add(const Duration(hours: 10)),
      );
      final peer = Event.create(
        title: '前置准备',
        startTime: today.add(const Duration(hours: 8)),
        endTime: today.add(const Duration(hours: 8, minutes: 30)),
      );
      await repo.createEvent(event);
      await repo.createEvent(peer);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appDatabaseProvider.overrideWithValue(db),
            eventRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => UiScale(child: child!),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    key: const Key('openEditorBtn'),
                    onPressed: () => showEventEditorPage(context, event),
                    child: const Text('打开编辑'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _settle(tester);

      await tester.tap(find.byKey(const Key('openEditorBtn')));
      await _settle(tester);
      expect(find.byType(ItemEditorPage), findsOneWidget);

      // 1. 标题、颜色、优先级、地点、备注
      await tester.enterText(find.byKey(const Key('eventEditTitle')), '定稿评审');
      await tester.tap(
        find.byKey(ValueKey<String>('editorColor-${AppColors.eventPaletteArgb[1]}')),
      );
      await tester.tap(find.byKey(const Key('priority-high')));
      await tester.enterText(find.byKey(const Key('itemEditorLocation')), '2F 会议室');
      await tester.enterText(find.byKey(const Key('itemEditorNotes')), '确认全屏编辑体验');

      // 2. 快捷时长、重复、提醒
      await tapKey(tester, const Key('editorDuration-30'));
      await tapKey(tester, const Key('repeat-daily'));
      await tapKey(tester, const Key('reminder-before15m'));

      // 3. 标签 & 前置关联
      await _settle(tester);
      final tagInput = find.byKey(const Key('itemEditorTagInput'));
      await tester.ensureVisible(tagInput);
      await _settle(tester);
      await tester.enterText(tagInput, '重要');
      await tapKey(tester, const Key('itemEditorAddTagBtn'));

      await tapKey(tester, const Key('itemEditorAddPredecessorBtn'));
      await tester.tap(
        find.byKey(
          ValueKey<String>('relationCandidate-pred-${ItemRef.forEvent(peer.id)}'),
        ),
      );
      await _settle(tester);

      // 4. 添加链接 & 添加图片（走测试环境手动路径兜底）
      await tapKey(tester, const Key('itemEditorAddLinkBtn'));
      await tester.enterText(
        find.byKey(const Key('itemEditorLinkUrlInput')),
        'https://flutter.dev',
      );
      await tester.enterText(
        find.byKey(const Key('itemEditorLinkTitleInput')),
        '官方文档',
      );
      await tapKey(tester, const Key('itemEditorConfirmLinkBtn'));

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            mediaPickerChannel,
            (_) => throw MissingPluginException(),
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(mediaPickerChannel, null),
      );

      await tapKey(tester, const Key('itemEditorAddImageBtn'));
      await tester.enterText(
        find.byKey(const Key('itemEditorManualImageInput')),
        '/tmp/sample_preview.png',
      );
      await tester.tap(find.byKey(const Key('itemEditorManualImageConfirm')));
      await _settle(tester);

      // 5. 向右滑不触发保存返回
      await tester.drag(
        find.byKey(const Key('itemEditorSwipeArea')),
        const Offset(180, 0),
      );
      await _settle(tester);
      expect(find.byType(ItemEditorPage), findsOneWidget);

      // 6. 任意位置向左滑保存直接返回
      await tester.drag(
        find.byKey(const Key('itemEditorSwipeArea')),
        const Offset(-180, 0),
      );
      await _settle(tester);
      expect(find.byType(ItemEditorPage), findsNothing);

      final saved = (await repo.getById(event.id))!;
      expect(saved.title, '定稿评审');
      expect(saved.color, AppColors.eventPaletteArgb[1]);
      expect(saved.location, '2F 会议室');
      expect(saved.notes, '确认全屏编辑体验');
      expect(saved.duration, const Duration(minutes: 30));

      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const Key('openEditorBtn'))),
      );
      final meta = container
          .read(itemMetaProvider)
          .metaFor(ItemRef.forEvent(event.id));
      expect(meta.priority, ItemPriority.high);
      expect(meta.repeatRule, RepeatRule.daily);
      expect(meta.reminder, ReminderOption.before15m);
      expect(meta.tags, ['重要']);
      expect(meta.predecessorRefs, [ItemRef.forEvent(peer.id)]);
      expect(meta.links.single.url, 'https://flutter.dev');
      expect(meta.imagePaths, ['/tmp/sample_preview.png']);
      expect(
        container
            .read(itemMetaProvider)
            .metaFor(ItemRef.forEvent(peer.id))
            .successorRefs,
        [ItemRef.forEvent(event.id)],
      );
      await unmount(tester);
    });

    testWidgets('待办全屏编辑页支持分类移动、排入时间轴与复制', (tester) async {
      late ShelfFolder folder;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appDatabaseProvider.overrideWithValue(db),
            eventRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => UiScale(child: child!),
            home: Consumer(
              builder: (context, ref, _) {
                final shelf = ref.watch(fileShelfProvider);
                return Scaffold(
                  body: Center(
                    child: FilledButton(
                      key: const Key('openTodoBtn'),
                      onPressed: () => showTodoEditorPage(
                        context,
                        shelf.todos.first,
                      ),
                      child: const Text('编辑待办'),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await _settle(tester);

      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const Key('openTodoBtn'))),
      );
      folder = container
          .read(fileShelfProvider.notifier)
          .addFolder(name: '工作目录')!;
      container
          .read(fileShelfProvider.notifier)
          .addTodo(title: '整理会议纪要');
      await _settle(tester);

      await tester.tap(find.byKey(const Key('openTodoBtn')));
      await _settle(tester);
      expect(find.byType(ItemEditorPage), findsOneWidget);

      // 分类移动
      await tester.ensureVisible(find.byKey(const Key('itemEditorCategoryTile')));
      await tester.tap(find.byKey(const Key('itemEditorCategoryTile')));
      await _settle(tester);
      await tester.tap(
        find.byKey(ValueKey<String>('editorFolderTarget-${folder.id}')),
      );
      await _settle(tester);

      // 启用开始和截止 + 排入时间轴
      await tester.ensureVisible(
        find.byKey(const Key('itemEditorTodoScheduleSwitch')),
      );
      await tester.tap(find.byKey(const Key('itemEditorTodoScheduleSwitch')));
      await _settle(tester);
      await tester.ensureVisible(
        find.byKey(const Key('itemEditorScheduleTodayBtn')),
      );
      await tester.tap(find.byKey(const Key('itemEditorScheduleTodayBtn')));
      await _settle(tester);

      // 复制后返回
      await tester.tap(find.byKey(const Key('itemEditorDuplicateBtn')));
      await _settle(tester);
      expect(find.byType(ItemEditorPage), findsNothing);

      final todos = container.read(fileShelfProvider).todos;
      expect(todos, hasLength(2));
      expect(todos.any((t) => t.title == '整理会议纪要 (副本)' && t.folderId == folder.id), isTrue);

      final todayEvents = await repo.getEventsForDate(
        TimeUtils.dayStartOf(DateTime.now()),
      );
      expect(todayEvents.any((e) => e.title == '整理会议纪要'), isTrue);
      await unmount(tester);
    });

    testWidgets('320dp 窄屏 + 1.8x 大字体无溢出且核心控件 >= 48dp', (tester) async {
      final today = TimeUtils.dayStartOf(DateTime.now());
      final event = Event.create(
        title: '极端尺寸检查',
        startTime: today.add(const Duration(hours: 11)),
        endTime: today.add(const Duration(hours: 12)),
      );
      await repo.createEvent(event);

      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appDatabaseProvider.overrideWithValue(db),
            eventRepositoryProvider.overrideWithValue(repo),
          ],
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 720),
              textScaler: TextScaler.linear(1.8),
            ),
            child: MaterialApp(
              theme: AppTheme.light(),
              builder: (context, child) => UiScale(child: child!),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      key: const Key('openSmallBtn'),
                      onPressed: () => showEventEditorPage(context, event),
                      child: const Text('打开'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const Key('openSmallBtn')));
      await _settle(tester);

      for (final keyName in [
        'eventEditCancel',
        'eventEditSave',
        'itemEditorDuplicateBtn',
        'eventEditTitle',
      ]) {
        final f = find.byKey(Key(keyName));
        final rect = tester.getRect(f);
        expect(rect.width, greaterThanOrEqualTo(48 - 0.01), reason: keyName);
        expect(rect.height, greaterThanOrEqualTo(48 - 0.01), reason: keyName);
      }
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
  });

  group('破局 B 手势与四视图单击直达验证', () {
    testWidgets('刻度轴单击直接打开全屏编辑页，长按松手亮出拖手并支持拉伸', (tester) async {
      final now = DateTime.now();
      final today = TimeUtils.dayStartOf(now);
      final startMin = ((TimeUtils.minutesOfDay(now) ~/ 30) * 30 - 30).clamp(
        60,
        1200,
      );
      final event = Event.create(
        title: '破局B测试日程',
        startTime: today.add(Duration(minutes: startMin)),
        endTime: today.add(Duration(minutes: startMin + 60)),
      );
      await repo.createEvent(event);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appDatabaseProvider.overrideWithValue(db),
            eventRepositoryProvider.overrideWithValue(repo),
          ],
          child: const CalendarApp(),
        ),
      );
      await _settle(tester);

      // 1. 单击直接进全屏编辑页（1步直达）
      await tester.tap(find.byType(EventBlock));
      await _settle(tester);
      expect(find.byType(ItemEditorPage), findsOneWidget);
      await tester.tap(find.byKey(const Key('eventEditCancel')));
      await _settle(tester);
      expect(find.byType(ItemEditorPage), findsNothing);

      // 2. 长按 200ms 原地松手 -> 亮出顶底拖手与操作条，且不弹原位文本框
      final center = tester.getCenter(find.byType(EventBlock));
      final hold = await tester.startGesture(center);
      await tester.pump(AppConstants.longPressDragDuration + const Duration(milliseconds: 60));
      await hold.up();
      await _settle(tester);

      expect(find.byKey(const Key('blockResizeTop')), findsOneWidget);
      expect(find.byKey(const Key('blockResizeBottom')), findsOneWidget);
      expect(find.byType(EventActionBar), findsOneWidget);
      expect(find.byKey(const Key('selectedEventTitleField')), findsNothing);

      // 3. 拖拽底边拖手可正常改变结束时间
      final bottomRect = tester.getRect(find.byKey(const Key('blockResizeBottom')));
      final body = tester.state<CalendarBodyState>(find.byType(CalendarBody));
      final resize = await tester.startGesture(
        Offset(bottomRect.center.dx, bottomRect.top + 4),
      );
      await tester.pump();
      await resize.moveBy(Offset(0, body.heightPerMinute * 30));
      await tester.pump(const Duration(milliseconds: 50));
      await resize.up();
      await _settle(tester);

      final updated = (await repo.getById(event.id))!;
      expect(updated.duration, const Duration(minutes: 90));
      await unmount(tester);
    });

    testWidgets('文件栏文件夹单击直入目录，待办单击直接打开全屏编辑页', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appDatabaseProvider.overrideWithValue(db),
            eventRepositoryProvider.overrideWithValue(repo),
          ],
          child: const CalendarApp(),
        ),
      );
      await _settle(tester);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(BottomNavBar)),
      );
      final folder = container
          .read(fileShelfProvider.notifier)
          .addFolder(name: '测试目录')!;
      final todo = container
          .read(fileShelfProvider.notifier)
          .addTodo(folderId: folder.id, title: '目录内待办')!;

      // 切换到文件栏
      await tester.tap(find.text('文件栏'));
      await _settle(tester);

      // 单击文件夹立刻进入子目录（无需等双击延迟）
      await tester.tap(find.byKey(ValueKey<String>('shelfFolder-${folder.id}')));
      await _settle(tester);
      expect(find.byKey(ValueKey<String>('shelfTodoTap-${todo.id}')), findsOneWidget);

      // 单击待办直接进入统一全屏编辑页
      await tester.tap(find.byKey(ValueKey<String>('shelfTodoTap-${todo.id}')));
      await _settle(tester);
      expect(find.byType(ItemEditorPage), findsOneWidget);
      await tester.tap(find.byKey(const Key('eventEditCancel')));
      await _settle(tester);
      expect(find.byType(ItemEditorPage), findsNothing);
      await unmount(tester);
    });
  });
}
