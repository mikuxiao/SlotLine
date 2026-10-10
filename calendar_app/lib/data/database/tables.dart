import 'package:drift/drift.dart';

/// Event 表（§5.3）。Demo 锁 11 字段，加列走 §5.6 迁移规则。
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
