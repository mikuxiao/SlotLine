import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/utils/silent_click_binding.dart';
import 'data/database/app_database.dart';
import 'data/models/settings_model.dart';
import 'data/repositories/event_repository_impl.dart';
import 'providers/providers.dart';

/// M1 正式入口（§6.1、§7.2）：SharedPreferences 先同步预载，再 override 给 ProviderScope。
/// M0 手感 demo 移到 `lib/m0_demo/hand_feel_demo.dart`，可用
/// `flutter run -t lib/m0_demo/hand_feel_demo.dart` 单独跑。
Future<void> main() async {
  SilentClickWidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final db = AppDatabase.open();
  // M1 尚无创建入口（内联输入属 M2/T8），首启灌示例记录以便核对备案5 外观
  await DriftEventRepository(
    db,
    settings: AppSettings.load(prefs),
  ).seedIfEmpty(DateTime.now());

  runApp(
    ProviderScope(
      overrides: <Override>[
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWithValue(db),
      ],
      child: const CalendarApp(),
    ),
  );
}
