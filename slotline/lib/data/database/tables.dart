import 'package:drift/drift.dart';

/// Event 表（§5.3）。Demo 锁 11 字段，加列走 §5.6 迁移规则。
/// 生成类改名避免与领域模型 `Event` 撞名：行＝`EventRow`，伴生＝`EventsCompanion`。
/// 查询模式固定 start_time < dayEnd AND end_time > dayStart（§5.3）
@TableIndex(name: 'idx_events_range', columns: <Object>{#startTime, #endTime})
@DataClassName('EventRow')
class Events extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  DateTimeColumn get startTime => dateTime()();
  DateTimeColumn get endTime => dateTime()();
  IntColumn get color => integer().withDefault(const Constant(0xFF4A90D9))();
  TextColumn get location => text().nullable()();
  TextColumn get notes => text().nullable()();
  BoolColumn get isAllDay => boolean().withDefault(const Constant(false))();
  TextColumn get calendarId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => <Column>{id};
}
