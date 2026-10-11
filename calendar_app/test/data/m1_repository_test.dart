import 'package:calendar_app/data/database/app_database.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/repositories/event_repository_impl.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late DriftEventRepository repo;
  final day = DateTime(2026, 10, 9);

  Event at(int startMinute, int endMinute, {String title = '记录'}) => Event(
        id: 'e$startMinute-$endMinute',
        title: title,
        startTime: day.add(Duration(minutes: startMinute)),
        endTime: day.add(Duration(minutes: endMinute)),
        color: Event.defaultColorArgb,
        createdAt: day,
        updatedAt: day,
      );

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = DriftEventRepository(db);
  });

  tearDown(() => db.close());

  test('建/查：与当日有交集才返回，端点接触不算（§5.5）', () async {
    await repo.createEvent(at(9 * 60, 10 * 60));
    await repo.createEvent(at(24 * 60, 25 * 60)); // 次日 00:00 起
    await repo.createEvent(at(-60, 0)); // 前一日 23:00–00:00

    final rows = await repo.getEventsForDate(day);
    expect(rows.map((e) => e.id), ['e540-600']);
  });

  test('watchEventsForDate 推流：写入后自动刷新', () async {
    final seen = <int>[];
    final sub = repo.watchEventsForDate(day).listen((rows) => seen.add(rows.length));
    await repo.createEvent(at(9 * 60, 10 * 60));
    await repo.createEvent(at(14 * 60, 15 * 60));
    await Future<void>.delayed(Duration.zero);
    expect(seen.last, 2);
    await sub.cancel();
  });

  test('watchEventCountByDay 按日聚合（周条密度条，D36）', () async {
    await repo.createEvent(at(9 * 60, 10 * 60));
    await repo.createEvent(at(14 * 60, 15 * 60));
    final next = day.add(const Duration(days: 1));
    await repo.createEvent(Event(
      id: 'next',
      title: '明天',
      startTime: next.add(const Duration(hours: 8)),
      endTime: next.add(const Duration(hours: 9)),
      color: Event.defaultColorArgb,
      createdAt: next,
      updatedAt: next,
    ));

    final counts = await repo
        .watchEventCountByDay(day, day.add(const Duration(days: 3)))
        .first;
    expect(counts[day], 2);
    expect(counts[next], 1);
    expect(counts.containsKey(day.add(const Duration(days: 2))), isFalse);
  });

  test('update／reschedule／restore：只改该改的字段（§5.5）', () async {
    final e = at(9 * 60, 10 * 60, title: '晨会');
    await repo.createEvent(e);

    await repo.updateEvent(e.copyWith(title: '站会'));
    var row = await repo.getById(e.id);
    expect(row!.title, '站会');
    expect(row.startTime, e.startTime);

    await repo.reschedule(e.id, day.add(const Duration(hours: 15)),
        day.add(const Duration(hours: 16)));
    row = await repo.getById(e.id);
    expect(row!.startTime, day.add(const Duration(hours: 15)));
    expect(row.title, '站会'); // 位移不动其它字段
    expect(row.updatedAt.isAfter(e.updatedAt), isTrue);

    await repo.deleteEvent(e.id);
    expect(await repo.getById(e.id), isNull);

    await repo.restore(row);
    expect(await repo.getById(e.id), isNotNull); // 撤销＝恢复整条
  });

  test('校验：endTime 必须晚于 startTime 且不短于 5 分钟', () async {
    expect(() => repo.createEvent(at(600, 600)), throwsArgumentError);
    expect(() => repo.createEvent(at(600, 604)), throwsArgumentError);
    await repo.createEvent(at(600, 605));
  });

  test('导出 JSON 带 schemaVersion／settings／events（§5.4）', () async {
    await repo.createEvent(at(9 * 60, 10 * 60, title: '晨会'));
    final json = await repo.exportJson();
    expect(json, contains('"schemaVersion": 1'));
    expect(json, contains('晨会'));
    expect(json, contains('"themeMode"'));
  });

  test('seedIfEmpty 只在空库灌演示数据', () async {
    await repo.seedIfEmpty(day);
    expect((await repo.getEventsForDate(day)).length,
        DriftEventRepository.demoEvents(day).length);
    await repo.createEvent(at(9 * 60, 10 * 60));
    await repo.seedIfEmpty(day); // 已有数据 → 不再灌
    expect((await repo.getEventsForDate(day)).length,
        DriftEventRepository.demoEvents(day).length + 1);
  });
}
