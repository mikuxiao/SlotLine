import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: <Type>[Events])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  AppDatabase.open({Future<Directory>? directoryFuture})
    : super(_openConnection(directoryFuture: directoryFuture));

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

void _configureSqlite(sqlite3.Database rawDb) {
  // 极致低延迟 SQLite 引擎调优：
  // - WAL 模式支持读写并发不互锁，提交延迟降低 5~10x；
  // - synchronous=NORMAL 在 WAL 下兼顾安全与极速写入；
  // - temp_store=MEMORY + 16MB 页缓存 + 64MB mmap 显著加速时间区间扫描与排序。
  rawDb.execute('PRAGMA journal_mode = WAL;');
  rawDb.execute('PRAGMA synchronous = NORMAL;');
  rawDb.execute('PRAGMA temp_store = MEMORY;');
  rawDb.execute('PRAGMA cache_size = -16000;');
  rawDb.execute('PRAGMA mmap_size = 67108864;');
  rawDb.execute('PRAGMA busy_timeout = 3000;');
}

LazyDatabase _openConnection({Future<Directory>? directoryFuture}) =>
    LazyDatabase(() async {
      final dir = await (directoryFuture ?? getApplicationDocumentsDirectory());
      final file = File('${dir.path}/slotline.sqlite');
      return NativeDatabase.createInBackground(
        file,
        setup: _configureSqlite,
      );
    });
