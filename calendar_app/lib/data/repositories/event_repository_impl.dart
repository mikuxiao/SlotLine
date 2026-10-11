import 'dart:convert';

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
  DriftEventRepository(this._db, {AppSettings? settings})
      : _settings = settings ?? const AppSettings();

  final AppDatabase _db;
  final AppSettings _settings;

  static const _minMinutes = AppConstants.minEventMinutes;

  $EventsTable get _eventsTable => _db.events;

  @override
  Stream<List<Event>> watchEventsForDate(DateTime date) {
    final dayStart = TimeUtils.dayStartOf(date);
    final dayEnd = TimeUtils.dayEndOf(date);
    final query = _db.select(_eventsTable)
      ..where((t) =>
          t.startTime.isSmallerThanValue(dayEnd) &
          t.endTime.isBiggerThanValue(dayStart))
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
      ..where((t) =>
          t.startTime.isSmallerThanValue(dayEnd) &
          t.endTime.isBiggerThanValue(dayStart));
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
      ..where((t) =>
          t.startTime.isSmallerThanValue(dayEnd) &
          t.endTime.isBiggerThanValue(dayStart))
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
  Future<void> createEvent(Event event) {
    _validate(event.startTime, event.endTime);
    return _db.transaction(() => _db.into(_eventsTable).insert(_toRow(event)));
  }

  @override
  Future<void> updateEvent(Event event) {
    _validate(event.startTime, event.endTime);
    final query = _db.update(_eventsTable)..where((t) => t.id.equals(event.id));
    return _db.transaction(() => query.write(_toRow(event)));
  }

  @override
  Future<void> deleteEvent(String id) {
    final query = _db.delete(_eventsTable)..where((t) => t.id.equals(id));
    return _db.transaction(() => query.go());
  }

  @override
  Future<void> reschedule(String id, DateTime start, DateTime end) {
    _validate(start, end);
    return _db.transaction(() async {
      final find = _db.select(_eventsTable)..where((t) => t.id.equals(id));
      final row = await find.getSingleOrNull();
      if (row == null) return;
      final update = _db.update(_eventsTable)..where((t) => t.id.equals(id));
      await update.write(EventsCompanion(
        startTime: Value(start),
        endTime: Value(end),
        updatedAt: Value(DateTime.now()),
      ));
    });
  }

  @override
  Future<void> restore(Event before) => _db.transaction(() async {
        final find =
            _db.select(_eventsTable)..where((t) => t.id.equals(before.id));
        if (await find.getSingleOrNull() != null) {
          final update = _db.update(_eventsTable)
            ..where((t) => t.id.equals(before.id));
          await update.write(_toRow(before));
        } else {
          await _db.into(_eventsTable).insert(_toRow(before));
        }
      });

  @override
  Future<String> exportJson() async {
    final rows = await _db.select(_eventsTable).get();
    final events = (rows.map(_toModel).toList())
      ..sort((a, b) => a.startTime.compareTo(b.startTime));
    final now = DateTime.now();
    return const JsonEncoder.withIndent('  ').convert(<String, Object?>{
      'schemaVersion': EventJsonCodec.schemaVersion,
      'appVersion': EventJsonCodec.appVersion,
      'exportedAt': TimeUtils.wallClockIso(now),
      'timeZone': DateTime.now().timeZoneName,
      'settings': _settings.toJsonMap(),
      'events': events.map(EventJsonCodec.eventToJson).toList(),
    });
  }

  /// 首启灌入示例记录，便于直接对照 `外观稿/备案5.html` 验收外观
  Future<void> seedIfEmpty(DateTime day) async {
    final probe = _db.select(_eventsTable)..limit(1);
    if (await probe.getSingleOrNull() != null) return;
    for (final e in demoEvents(day)) {
      await createEvent(e);
    }
  }

  static List<Event> demoEvents(DateTime day) {
    final start = TimeUtils.dayStartOf(day);
    Event at(int hour, int minute, int durationMinutes, String title, int color) =>
        Event.create(
          title: title,
          startTime: start.add(Duration(hours: hour, minutes: minute)),
          endTime:
              start.add(Duration(hours: hour, minutes: minute + durationMinutes)),
          color: color,
        );
    return <Event>[
      at(9, 0, 60, '晨会', AppColors.eventPaletteArgb[0]),
      at(10, 30, 45, '产品评审', AppColors.eventPaletteArgb[1]),
      at(11, 15, 20, '回消息', AppColors.eventPaletteArgb[2]),
      at(11, 40, 15, '交周报', AppColors.eventPaletteArgb[3]),
      at(12, 0, 60, '午饭', AppColors.eventPaletteArgb[4]),
      at(14, 0, 90, '写代码', AppColors.eventPaletteArgb[0]),
      at(14, 30, 30, '与设计对齐', AppColors.eventPaletteArgb[5]),
      at(16, 0, 30, '运动', AppColors.eventPaletteArgb[6]),
      at(17, 0, 60, '晚饭', AppColors.eventPaletteArgb[7]),
      at(20, 30, 12, '泡茶', AppColors.eventPaletteArgb[2]),
      at(20, 45, 10, '浇水', AppColors.eventPaletteArgb[1]),
    ];
  }

  static void _validate(DateTime start, DateTime end) {
    if (!end.isAfter(start)) {
      throw ArgumentError.value(end, 'end', 'endTime 必须大于 startTime');
    }
    if (end.difference(start).inMinutes < _minMinutes) {
      throw ArgumentError.value(end.difference(start), 'duration',
          '最小时长 $_minMinutes 分钟');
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
