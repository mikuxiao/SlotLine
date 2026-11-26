import 'package:calendar_app/app.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/features/calendar/widgets/file_shelf_view.dart';
import 'package:calendar_app/providers/events_provider.dart';
import 'package:calendar_app/providers/file_shelf_provider.dart';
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

void main() {
  late AppDatabase db;
  late SharedPreferences prefs;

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

  Future<ProviderContainer> pumpFilesTab(
    WidgetTester tester, {
    double width = 412,
    double scale = 1.0,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 915));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer(
      overrides: <Override>[
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWithValue(db),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: MediaQueryData(
            size: Size(width, 915),
            textScaler: TextScaler.linear(scale),
          ),
          child: const CalendarApp(),
        ),
      ),
    );
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('nav-文件栏')));
    await _settle(tester);
    expect(find.byType(FileShelfView), findsOneWidget);
    return container;
  }

  testWidgets('1. 点空白区域直接原地出光标建待办，空内容点空白自动销毁，切换/前缀建文件夹', (
    tester,
  ) async {
    final container = await pumpFilesTab(tester);

    // 保留右下角悬浮组件
    expect(find.byKey(const Key('rightDrawerButton')), findsOneWidget);

    // 点击底部空白热区，直接出光标建待办
    await tester.tap(find.byKey(const Key('fileShelfBlankHotzone')));
    await _settle(tester);
    expect(find.byKey(const Key('fileShelfCreateInput')), findsOneWidget);
    expect(find.byKey(const Key('fileShelfCreateModeToggle')), findsOneWidget);

    final editable = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const Key('fileShelfCreateInput')),
        matching: find.byType(EditableText),
      ),
    );
    expect(editable.focusNode.hasFocus, isTrue);

    // 不输入任何字点空白区域，自动销毁不留垃圾条目
    await tester.tap(find.byKey(const Key('fileShelfBlankHotzone')));
    await _settle(tester);
    expect(find.byKey(const Key('fileShelfCreateInput')), findsNothing);
    expect(container.read(fileShelfProvider).todos, isEmpty);
    expect(container.read(fileShelfProvider).folders, isEmpty);

    // 再次点空白输入待办并点空白失焦静默创建
    await tester.tap(find.byKey(const Key('fileShelfBlankHotzone')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('fileShelfCreateInput')),
      '买咖啡豆',
    );
    await tester.tap(find.byKey(const Key('fileShelfBlankHotzone')));
    await _settle(tester);
    expect(find.text('买咖啡豆'), findsOneWidget);
    expect(container.read(fileShelfProvider).todos.length, 1);

    // 点空白后通过行内开关切换为「文件夹」创建
    await tester.tap(find.byKey(const Key('fileShelfBlankHotzone')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('fileShelfCreateModeToggle')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('fileShelfCreateInput')),
      '年度旅行',
    );
    await tester.tap(find.byKey(const Key('fileShelfBlankHotzone')));
    await _settle(tester);
    expect(find.text('年度旅行'), findsOneWidget);
    expect(container.read(fileShelfProvider).folders.length, 1);

    // 开头敲 `/` 或 `#` 自动识别为文件夹并剥离前缀
    await tester.tap(find.byKey(const Key('fileShelfBlankHotzone')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('fileShelfCreateInput')),
      '/阅读清单',
    );
    await _settle(tester);
    expect(find.text('文件夹'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);
    expect(
      container.read(fileShelfProvider).folders.map((f) => f.name),
      contains('阅读清单'),
    );

    // 清空回车退出当前输入
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);

    await unmount(tester);
  });

  testWidgets('2. 进入文件夹层级、面包屑导航、子待办全勾选自下而上自动完成母级并独立跨天保留', (
    tester,
  ) async {
    final container = await pumpFilesTab(tester);
    final notifier = container.read(fileShelfProvider.notifier);

    final parent = notifier.addFolder(name: '旅行准备')!;
    final child = notifier.addFolder(parentId: parent.id, name: '证件')!;
    final t1 = notifier.addTodo(folderId: child.id, title: '续签护照')!;
    await _settle(tester);

    expect(find.text('0/1'), findsWidgets);

    // 单击进入「旅行准备」文件夹，再进入「证件」
    await tester.tap(find.byKey(ValueKey<String>('shelfFolder-${parent.id}')));
    await _settle(tester);
    expect(find.byKey(ValueKey<String>('shelfCrumb-${parent.id}')), findsOneWidget);

    await tester.tap(find.byKey(ValueKey<String>('shelfFolder-${child.id}')));
    await _settle(tester);
    expect(find.text('续签护照'), findsOneWidget);

    // 勾选子待办后，自下而上母级全部自动完成并弹出完成提示
    await tester.tap(find.byKey(ValueKey<String>('shelfTodoCheck-${t1.id}')));
    await _settle(tester);
    expect(container.read(fileShelfProvider).isFolderCompleted(child.id), isTrue);
    expect(container.read(fileShelfProvider).isFolderCompleted(parent.id), isTrue);
    expect(find.text('「证件」已全部完成'), findsOneWidget);

    // 点面包屑返回根目录
    await tester.tap(find.byKey(const Key('shelfCrumb-root')));
    await _settle(tester);
    expect(find.text('1/1'), findsWidgets);

    // 切换时间轴日期后再切回文件栏，跨天数据依然保留
    final nextDay = TimeUtils.dayStartOf(
      DateTime.now().add(const Duration(days: 2)),
    );
    container.read(currentDateProvider.notifier).state = nextDay;
    await _settle(tester);
    expect(find.text('旅行准备'), findsOneWidget);

    // 等待浮动完成提示自动收起后，右下角按钮可正常打开右侧抽屉
    await tester.pump(const Duration(seconds: 4));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('rightDrawerButton')));
    await _settle(tester);
    expect(find.byKey(const Key('rightDrawer')), findsOneWidget);
    await tester.tap(find.byKey(const Key('closeRightDrawer')));
    await _settle(tester);

    await unmount(tester);
  });

  testWidgets('3. 极窄屏 240dp / 1.6x 缩放下「文件栏」无 RenderFlex 溢出', (
    tester,
  ) async {
    final container = await pumpFilesTab(tester, width: 240, scale: 1.6);
    final notifier = container.read(fileShelfProvider.notifier);
    final folder = notifier.addFolder(name: '超级长的项目目录名称测试不溢出')!;
    notifier.addTodo(folderId: folder.id, title: '待办A');
    await _settle(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('fileShelfBlankHotzone')));
    await _settle(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('fileShelfCreateModeToggle')));
    await _settle(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('fileShelfBlankHotzone')));
    await _settle(tester);
    expect(tester.takeException(), isNull);

    await unmount(tester);
  });
}
