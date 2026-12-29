import 'dart:convert';
import 'dart:isolate';

import 'package:drift/drift.dart';

import '../../core/constants/app_constants.dart';
import '../../core/constants/colors.dart';
import '../../core/utils/time_utils.dart';
import '../database/app_database.dart';
import '../models/event_json.dart';
import '../models/event_model.dart';
import '../models/settings_model.dart';
import 'event_repository.dart';

/// Drift 唯一默认实现（§5.5）。写操作包 transaction，读依赖 watch 推流。
class DriftEventRepository implements EventRepository {
  DriftEventRepository(
    this._db, {
    this.settings,
    this.settingsReader,
    this.onMutated,
  });

  final AppDatabase _db;
  final AppSettings? settings;
  final AppSettings Function()? settingsReader;
  final void Function()? onMutated;

  void _notifyMutated() => onMutated?.call();

  AppSettings get _currentSettings =>
      settingsReader?.call() ?? settings ?? const AppSettings();

  static const _minMinutes = AppConstants.minEventMinutes;

  $EventsTable get _eventsTable => _db.events;

  @override
  Stream<List<Event>> watchEventsForDate(DateTime date) {
    final dayStart = TimeUtils.dayStartOf(date);
    final dayEnd = TimeUtils.dayEndOf(date);
    final query = _db.select(_eventsTable)
      ..where(
        (t) =>
            t.startTime.isSmallerThanValue(dayEnd) &
            t.endTime.isBiggerThanValue(dayStart),
      )
      ..orderBy(<OrderClauseGenerator<$EventsTable>>[
        (t) => OrderingTerm.asc(t.startTime),
      ]);
    return query.watch().map((rows) => rows.map(_toModel).toList());
  }

  @override
  Stream<Map<DateTime, int>> watchEventCountByDay(DateTime from, DateTime to) {
    final dayStart = TimeUtils.dayStartOf(from);
    final dayEnd = TimeUtils.dayEndOf(to);
    final query = _db.select(_eventsTable)
      ..where(
        (t) =>
            t.startTime.isSmallerThanValue(dayEnd) &
            t.endTime.isBiggerThanValue(dayStart),
      );
    return query.watch().map((rows) {
      final counts = <DateTime, int>{};
      for (final r in rows) {
        final day = TimeUtils.dayStartOf(r.startTime);
        counts[day] = (counts[day] ?? 0) + 1;
      }
      return counts;
    });
  }

  @override
  Future<List<Event>> getEventsForDate(DateTime date) async {
    final dayStart = TimeUtils.dayStartOf(date);
    final dayEnd = TimeUtils.dayEndOf(date);
    final query = _db.select(_eventsTable)
      ..where(
        (t) =>
            t.startTime.isSmallerThanValue(dayEnd) &
            t.endTime.isBiggerThanValue(dayStart),
      )
      ..orderBy(<OrderClauseGenerator<$EventsTable>>[
        (t) => OrderingTerm.asc(t.startTime),
      ]);
    return (await query.get()).map(_toModel).toList();
  }

  @override
  Future<Event?> getById(String id) async {
    final query = _db.select(_eventsTable)..where((t) => t.id.equals(id));
    final row = await query.getSingleOrNull();
    return row == null ? null : _toModel(row);
  }

  @override
  Future<void> createEvent(Event event) async {
    _validate(event.startTime, event.endTime);
    await _db.transaction(() => _db.into(_eventsTable).insert(_toRow(event)));
    _notifyMutated();
  }

  @override
  Future<void> updateEvent(Event event) async {
    _validate(event.startTime, event.endTime);
    final query = _db.update(_eventsTable)..where((t) => t.id.equals(event.id));
    await _db.transaction(() => query.write(_toRow(event)));
    _notifyMutated();
  }

  @override
  Future<void> updateEvents(List<Event> events) async {
    if (events.isEmpty) return;
    if (events.length == 1) return updateEvent(events.first);
    for (final event in events) {
      _validate(event.startTime, event.endTime);
    }
    await _db.batch((batch) {
      for (final event in events) {
        batch.update(
          _eventsTable,
          _toRow(event),
          where: ($EventsTable t) => t.id.equals(event.id),
        );
      }
    });
    _notifyMutated();
  }

  @override
  Future<void> deleteEvent(String id) async {
    final query = _db.delete(_eventsTable)..where((t) => t.id.equals(id));
    await _db.transaction(() => query.go());
    _notifyMutated();
  }

  @override
  Future<void> deleteEvents(List<String> ids) async {
    if (ids.isEmpty) return;
    if (ids.length == 1) return deleteEvent(ids.first);
    final query = _db.delete(_eventsTable)..where((t) => t.id.isIn(ids));
    await _db.transaction(() => query.go());
    _notifyMutated();
  }

  @override
  Future<void> reschedule(String id, DateTime start, DateTime end) async {
    _validate(start, end);
    await _db.transaction(() async {
      final update = _db.update(_eventsTable)..where((t) => t.id.equals(id));
      await update.write(
        EventsCompanion(
          startTime: Value(start),
          endTime: Value(end),
          updatedAt: Value(DateTime.now()),
        ),
      );
    });
    _notifyMutated();
  }

  @override
  Future<void> rescheduleBatch(
    Map<String, ({DateTime start, DateTime end})> updates,
  ) async {
    if (updates.isEmpty) return;
    if (updates.length == 1) {
      final entry = updates.entries.first;
      return reschedule(entry.key, entry.value.start, entry.value.end);
    }
    for (final range in updates.values) {
      _validate(range.start, range.end);
    }
    final now = DateTime.now();
    await _db.batch((batch) {
      for (final entry in updates.entries) {
        batch.update(
          _eventsTable,
          EventsCompanion(
            startTime: Value(entry.value.start),
            endTime: Value(entry.value.end),
            updatedAt: Value(now),
          ),
          where: ($EventsTable t) => t.id.equals(entry.key),
        );
      }
    });
    _notifyMutated();
  }

  @override
  Future<void> restore(Event before) async {
    await _db.transaction(() async {
      final find = _db.select(_eventsTable)..where((t) => t.id.equals(before.id));
      if (await find.getSingleOrNull() != null) {
        final update = _db.update(_eventsTable)
          ..where((t) => t.id.equals(before.id));
        await update.write(_toRow(before));
      } else {
        await _db.into(_eventsTable).insert(_toRow(before));
      }
    });
    _notifyMutated();
  }

  @override
  Future<List<Event>> getAllEvents() async {
    final rows = await (_db.select(_eventsTable)
          ..orderBy(<OrderClauseGenerator<$EventsTable>>[
            (t) => OrderingTerm.asc(t.startTime),
          ]))
        .get();
    return rows.map(_toModel).toList(growable: false);
  }

  @override
  Future<int> replaceAllEvents(List<Event> events) async {
    final valid = <Event>[];
    for (final e in events) {
      if (isValidEventRange(e.startTime, e.endTime)) {
        valid.add(e);
      }
    }
    return _db.transaction(() async {
      await _db.delete(_eventsTable).go();
      if (valid.isEmpty) return 0;
      await _db.batch((batch) {
        batch.insertAll(
          _eventsTable,
          valid.map(_toRow).toList(growable: false),
          mode: InsertMode.insertOrReplace,
        );
      });
      return valid.length;
    });
  }

  @override
  Future<({int imported, int skipped})> mergeEvents(
    List<Event> events, {
    bool overwriteExisting = false,
  }) async {
    if (events.isEmpty) return (imported: 0, skipped: 0);
    return _db.transaction(() async {
      final existingRows = await _db.select(_eventsTable).get();
      final existingIds = existingRows.map((r) => r.id).toSet();
      final toWrite = <EventsCompanion>[];
      var skipped = 0;
      final seenIncoming = <String>{};
      for (final e in events) {
        if (!isValidEventRange(e.startTime, e.endTime) ||
            e.id.trim().isEmpty ||
            !seenIncoming.add(e.id)) {
          skipped++;
          continue;
        }
        if (existingIds.contains(e.id) && !overwriteExisting) {
          skipped++;
          continue;
        }
        toWrite.add(_toRow(e));
      }
      if (toWrite.isNotEmpty) {
        await _db.batch((batch) {
          batch.insertAll(
            _eventsTable,
            toWrite,
            mode: overwriteExisting
                ? InsertMode.insertOrReplace
                : InsertMode.insertOrIgnore,
          );
        });
      }
      return (imported: toWrite.length, skipped: skipped);
    });
  }

  @override
  Future<int> deleteAllEvents() =>
      _db.transaction(() => _db.delete(_eventsTable).go());

  @override
  Future<String> exportJson() async {
    final events = await getAllEvents();
    final now = DateTime.now();
    final payload = <String, Object?>{
      'schemaVersion': EventJsonCodec.schemaVersion,
      'appVersion': EventJsonCodec.appVersion,
      'exportedAt': TimeUtils.wallClockIso(now),
      'timeZone': now.timeZoneName,
      'settings': _currentSettings.toJsonMap(),
      'events': events.map(EventJsonCodec.eventToJson).toList(growable: false),
    };
    // 当记录数较多时在后台 Isolate 格式化 JSON，避免阻塞 UI 渲染线程。
    if (events.length >= 60) {
      return _encodePayloadOffThread(payload);
    }
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 独立静态出口，确保 Dart VM 不会过捕获外层 `this`（含 AppDatabase）。
  static Future<String> _encodePayloadOffThread(Map<String, Object?> payload) {
    return Isolate.run(
      () => const JsonEncoder.withIndent('  ').convert(payload),
    );
  }

  /// 首启灌入示例记录，便于直接对照 `外观稿/备案5.html` 验收外观。
  /// 使用单次事务内探测 + batch 写入，杜绝并发重复灌数并显著降低首次建库 I/O 耗时。
  Future<void> seedIfEmpty(DateTime day) async {
    await _db.transaction(() async {
      final probe = _db.select(_eventsTable)..limit(1);
      if (await probe.getSingleOrNull() != null) return;
      final rows = demoEvents(day).map(_toRow).toList(growable: false);
      await _db.batch((batch) {
        batch.insertAll(
          _eventsTable,
          rows,
          mode: InsertMode.insertOrIgnore,
        );
      });
    });
  }

  static List<Event> demoEvents(DateTime day) {
    final start = TimeUtils.dayStartOf(day);
    Event at(
      int hour,
      int minute,
      int durationMinutes,
      String title,
      int color,
    ) => Event.create(
      title: title,
      startTime: start.add(Duration(hours: hour, minutes: minute)),
      endTime: start.add(
        Duration(hours: hour, minutes: minute + durationMinutes),
      ),
      color: color,
    );
    return <Event>[
      at(9, 0, 60, '晨会', AppColors.eventPaletteArgb[0]),
      at(10, 30, 45, '产品评审', AppColors.eventPaletteArgb[0]),
      at(11, 15, 20, '回消息', AppColors.eventPaletteArgb[0]),
      at(11, 40, 15, '交周报', AppColors.eventPaletteArgb[0]),
      at(12, 0, 60, '午饭', AppColors.eventPaletteArgb[0]),
      at(14, 0, 90, '写代码', AppColors.eventPaletteArgb[0]),
      at(14, 30, 30, '与设计对齐', AppColors.eventPaletteArgb[0]),
      at(16, 0, 30, '运动', AppColors.eventPaletteArgb[0]),
      at(17, 0, 60, '晚饭', AppColors.eventPaletteArgb[0]),
      at(20, 30, 12, '泡茶', AppColors.eventPaletteArgb[0]),
      at(20, 45, 10, '浇水', AppColors.eventPaletteArgb[0]),
    ];
  }

  static void _validate(DateTime start, DateTime end) {
    if (!end.isAfter(start)) {
      throw ArgumentError.value(end, 'end', 'endTime 必须大于 startTime');
    }
    if (end.difference(start).inMinutes < _minMinutes) {
      throw ArgumentError.value(
        end.difference(start),
        'duration',
        '最小时长 $_minMinutes 分钟',
      );
    }
  }

  static Event _toModel(EventRow r) => Event(
    id: r.id,
    title: r.title,
    startTime: r.startTime,
    endTime: r.endTime,
    color: r.color,
    location: r.location,
    notes: r.notes,
    isAllDay: r.isAllDay,
    calendarId: r.calendarId,
    createdAt: r.createdAt,
    updatedAt: r.updatedAt,
  );

  static EventsCompanion _toRow(Event e) => EventsCompanion(
    id: Value(e.id),
    title: Value(e.title),
    startTime: Value(e.startTime),
    endTime: Value(e.endTime),
    color: Value(e.color),
    location: Value(e.location),
    notes: Value(e.notes),
    isAllDay: Value(e.isAllDay),
    calendarId: Value(e.calendarId),
    createdAt: Value(e.createdAt),
    updatedAt: Value(e.updatedAt),
  );
}
