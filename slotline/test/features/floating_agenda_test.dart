import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slotline/data/database/app_database.dart';
import 'package:slotline/data/models/event_model.dart';
import 'package:slotline/providers/event_axis_provider.dart';
import 'package:slotline/providers/file_shelf_provider.dart';
import 'package:slotline/providers/floating_agenda.dart';
import 'package:slotline/providers/providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 26, 14);
  late Ref ref;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWithValue(db),
      ],
    );
    ref = container.read(Provider<Ref>((ref) => ref));
    addTearDown(db.close);
    addTearDown(container.dispose);
  });

  Future<Map> read([String? key]) async =>
      await handleAgenda(ref, MethodCall('read', {'key': key}), now) as Map;

  test('悬浮窗保持主面板的节点顺序、时段和图标', () async {
    final nodes = ref
        .read(eventAxisProvider.notifier)
        .resolveUnifiedFlowNodes(now);
    final rows = (await read())['nodes'] as List;
    expect(rows.map((row) => row['key']), nodes.map((n) => n.nodeKey));
    expect(rows.map((row) => row['range']), nodes.map((n) => n.rangeLabel));
    expect(rows.every((row) => row['icon'] is int), isTrue);
  });

  test('新建节点、切换与日程绑定，排除已完成项，拒绝跨日误写', () async {
    final original = await read();
    final key = await handleAgenda(
      ref,
      const MethodCall('node', {'text': '午饭后'}),
      now,
    ) as String;
    final add = MethodCall('event', {
      'date': original['date'],
      'key': key,
      'text': '散步',
    });
    await handleAgenda(ref, add, now);
    expect((await read(key))['items'], ['散步']);
    expect((await read())['key'], original['key']);
    final e = (await ref.read(eventRepositoryProvider).getEventsForDate(now))
        .single;
    ref.read(eventAxisProvider.notifier).setEventDone(e.id, true);
    expect((await read(key))['items'], isEmpty);
    await expectLater(
      handleAgenda(ref, add, now.add(const Duration(days: 1))),
      throwsStateError,
    );
  });

  test('优先显示正在进行的定时日程，结束后回到当前时段', () async {
    final before = await read();
    final e = Event.create(
      title: '会议',
      startTime: DateTime(2026, 12, 26, 9),
      endTime: DateTime(2026, 12, 26, 15),
    );
    await ref.read(eventRepositoryProvider).createEvent(e);
    ref.read(eventAxisProvider.notifier).setExplicitTime(e.id, true);
    expect((await read())['items'].first, '进行中  会议');
    final after =
        await handleAgenda(ref, const MethodCall('read', {}), e.endTime) as Map;
    expect(after['key'], before['key']);
  });

  test('逐项与整节点完成只作用于当日当前节点的已展示项，重复提交不会恢复', () async {
    final snapshot = await read();
    final key = snapshot['key'] as String;
    final date = snapshot['date'];
    Future<void> add(String title) async {
      await handleAgenda(
        ref,
        MethodCall('event', {'date': date, 'key': key, 'text': title}),
        now,
      );
    }

    await add('第一项');
    await add('第二项');
    await add('第三项');
    final ids = (await read(key))['itemIds'] as List;
    expect(ids, hasLength(3));
    MethodCall done(List targets, {String? node}) => MethodCall('complete', {
      'date': date,
      'key': node ?? key,
      'ids': targets,
    });
    await expectLater(
      handleAgenda(ref, done(ids), now.add(const Duration(days: 1))),
      throwsStateError,
    );
    final other = (snapshot['nodes'] as List).firstWhere(
      (n) => n['key'] != key,
    );
    await expectLater(
      handleAgenda(ref, done(ids, node: other['key']), now),
      throwsStateError,
    );
    await expectLater(
      handleAgenda(ref, done([ids.first, 'missing']), now),
      throwsStateError,
    );
    expect((await read(key))['itemIds'], ids);
    await handleAgenda(ref, done([ids.first]), now);
    await handleAgenda(ref, done([ids.first]), now);
    expect((await read(key))['itemIds'], ids.skip(1).toList());
    await add('新任务');
    await handleAgenda(ref, done(ids.sublist(1)), now);
    expect((await read(key))['items'], ['新任务']);
    expect(
      ref.read(eventAxisProvider).doneEventTimestampsMs.keys,
      containsAll(ids),
    );
  });

  test('想法复用文件夹，不占日程', () async {
    for (final text in ['灵感一', '灵感二']) {
      await handleAgenda(ref, MethodCall('idea', {'text': text}), now);
    }
    final shelf = ref.read(fileShelfProvider);
    final folder = shelf
        .childFoldersOf(null)
        .where((f) => f.name == '想法')
        .single;
    expect(shelf.directTodosOf(folder.id).map((t) => t.title), ['灵感一', '灵感二']);
    expect(
      await ref.read(eventRepositoryProvider).getEventsForDate(now),
      isEmpty,
    );
  });
}
