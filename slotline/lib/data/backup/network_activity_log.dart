import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/settings_model.dart';
import 'backup_models.dart';

/// 应用内只读「网络活动记录」存储（隐私透明核心保障，最近 20 条，绝不落盘密码或 Token）。
/// 若用户未配置网盘备份，此列表始终为空（0 次网络请求）。
class NetworkActivityLog {
  NetworkActivityLog(this._prefs);

  static const String prefKey = '${AppSettings.keyPrefix}network_activity_v1';
  static const int maxRecords = 20;

  final SharedPreferences _prefs;

  List<NetworkActivityRecord> loadAll() {
    final raw = _prefs.getString(prefKey);
    if (raw == null || raw.trim().isEmpty) {
      return const <NetworkActivityRecord>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <NetworkActivityRecord>[];
      return decoded
          .whereType<Map>()
          .map(
            (m) => NetworkActivityRecord.fromJson(m.cast<String, Object?>()),
          )
          .toList(growable: false);
    } catch (_) {
      return const <NetworkActivityRecord>[];
    }
  }

  Future<void> record(NetworkActivityRecord entry) async {
    final current = loadAll();
    final next = <NetworkActivityRecord>[entry, ...current]
        .take(maxRecords)
        .toList(growable: false);
    await _prefs.setString(
      prefKey,
      jsonEncode(next.map((e) => e.toJson()).toList(growable: false)),
    );
  }

  Future<void> clear() => _prefs.remove(prefKey);
}
