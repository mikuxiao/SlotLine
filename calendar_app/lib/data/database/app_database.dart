import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';

import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: <Type>[Events])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  AppDatabase.open() : super(_openConnection());

  /// 单测用 NativeDatabase.memory()（§4.2，不需设备）
  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        // 改表结构：同一提交内 schemaVersion +1 且这里补分支（§5.6）
        onCreate: (m) => m.createAll(),
      );
}

LazyDatabase _openConnection() => LazyDatabase(() async {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/calendar_app.sqlite');
      return NativeDatabase.createInBackground(file);
    });
