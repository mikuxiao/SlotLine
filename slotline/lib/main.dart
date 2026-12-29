import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/utils/coalesced_prefs_writer.dart';
import 'core/utils/silent_click_binding.dart';
import 'data/database/app_database.dart';
import 'data/models/settings_model.dart';
import 'data/repositories/event_repository_impl.dart';
import 'providers/providers.dart';

const String _demoSeededPrefKey = '${AppSettings.keyPrefix}demo_seeded_v1';

class _LifecyclePrefsFlushObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      PrefsFlushRegistry.flushAll();
    }
  }
}

final _LifecyclePrefsFlushObserver _lifecycleFlushObserver =
    _LifecyclePrefsFlushObserver();

/// M1 正式入口（§6.1、§7.2）：SharedPreferences 先预载，数据库目录并行获取；
/// 不再在 `runApp` 之前阻塞等待 SQLite Isolate 初始化与首启灌数，大幅缩短白屏时间。
/// M0 手感 demo 移到 `lib/m0_demo/hand_feel_demo.dart`，可用
/// `flutter run -t lib/m0_demo/hand_feel_demo.dart` 单独跑。
Future<void> main() async {
  SilentClickWidgetsFlutterBinding.ensureInitialized();
  WidgetsBinding.instance.addObserver(_lifecycleFlushObserver);
  // 与 SharedPreferences 并行请求文档目录，消除串行平台通道往返等待
  final docsDirFuture = getApplicationDocumentsDirectory();
  // 提前挂上错误监听器避免在数据库首次打开前出现未捕获异步异常
  unawaited(docsDirFuture.then<void>((_) {}, onError: (_, _) {}));
  final prefs = await SharedPreferences.getInstance();
  final db = AppDatabase.open(directoryFuture: docsDirFuture);

  runApp(
    ProviderScope(
      overrides: <Override>[
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWith((ref) {
          ref.onDispose(db.close);
          return db;
        }),
      ],
      child: const CalendarApp(),
    ),
  );

  // 仅在未写入已初始化标记时，于首帧后在后台探测/单事务批量灌入示例记录；
  // UI 通过 Drift watch() 自动响应，已初始化用户后续冷启动零多余 SQLite 探测。
  if (prefs.getBool(_demoSeededPrefKey) != true) {
    unawaited(_seedDemoInBackground(db, prefs));
  }
}

Future<void> _seedDemoInBackground(
  AppDatabase db,
  SharedPreferences prefs,
) async {
  try {
    await DriftEventRepository(
      db,
      settings: AppSettings.load(prefs),
    ).seedIfEmpty(DateTime.now());
    await prefs.setBool(_demoSeededPrefKey, true);
  } catch (_) {
    // 后台灌数异常不影响主界面启动，下次启动重试
  }
}
