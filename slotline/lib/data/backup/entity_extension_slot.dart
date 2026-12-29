import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/settings_model.dart';

/// 核心实体扩展槽位（EntityExtensionSlot，插件市场契约 §4.2）：
/// - 为 `Event`（`event:<id>`）与 `ShelfTodo`（`todo:<id>`）提供插件级扩展属性槽位，
///   结构为 `Map<entityRef, Map<pluginId, Map<String, Object?>>>`；
/// - 无需修改 Drift 主表 11 列结构；
/// - 序列化与反序列化时对未知 `pluginId` 数据原样 round-trip 保留，绝不丢数。
class EntityExtensionStore {
  EntityExtensionStore(this._prefs);

  static const String prefKey = '${AppSettings.keyPrefix}entity_extensions_v1';

  final SharedPreferences _prefs;

  /// 读取全部实体扩展映射：`entityRef -> { pluginId -> { ... } }`。
  Map<String, Map<String, Map<String, Object?>>> loadAll() {
    final raw = _prefs.getString(prefKey);
    if (raw == null || raw.trim().isEmpty) {
      return <String, Map<String, Map<String, Object?>>>{};
    }
    try {
      final decoded = jsonDecode(raw);
      return parseExtensionsMap(decoded);
    } catch (_) {
      return <String, Map<String, Map<String, Object?>>>{};
    }
  }

  /// 按规范格式解析任意 JSON 对象为实体扩展槽位结构。
  static Map<String, Map<String, Map<String, Object?>>> parseExtensionsMap(
    Object? raw,
  ) {
    final result = <String, Map<String, Map<String, Object?>>>{};
    if (raw is! Map) return result;
    for (final entityEntry in raw.entries) {
      final entityRef = entityEntry.key;
      final pluginMapRaw = entityEntry.value;
      if (entityRef is! String ||
          entityRef.trim().isEmpty ||
          pluginMapRaw is! Map) {
        continue;
      }
      final plugins = <String, Map<String, Object?>>{};
      for (final pluginEntry in pluginMapRaw.entries) {
        final pluginId = pluginEntry.key;
        final payloadRaw = pluginEntry.value;
        if (pluginId is! String ||
            pluginId.trim().isEmpty ||
            payloadRaw is! Map) {
          continue;
        }
        plugins[pluginId] = Map<String, Object?>.from(payloadRaw);
      }
      if (plugins.isNotEmpty) {
        result[entityRef] = plugins;
      }
    }
    return result;
  }

  /// 读取单个实体的某插件扩展槽位。
  Map<String, Object?>? readFor(String entityRef, String pluginId) {
    return loadAll()[entityRef]?[pluginId];
  }

  /// 写入或删除单个实体的某插件扩展槽位（`null` 表示删除）。
  Future<void> writeFor(
    String entityRef,
    String pluginId,
    Map<String, Object?>? data,
  ) async {
    final all = loadAll();
    if (data == null || data.isEmpty) {
      final existing = all[entityRef];
      if (existing == null) return;
      existing.remove(pluginId);
      if (existing.isEmpty) all.remove(entityRef);
    } else {
      all.putIfAbsent(
        entityRef,
        () => <String, Map<String, Object?>>{},
      )[pluginId] = Map<String, Object?>.from(data);
    }
    await saveAll(all);
  }

  /// 导出特定插件在所有实体上的扩展属性。
  Map<String, Map<String, Object?>> exportForPlugin(String pluginId) {
    final all = loadAll();
    final out = <String, Map<String, Object?>>{};
    for (final entry in all.entries) {
      final payload = entry.value[pluginId];
      if (payload != null && payload.isNotEmpty) {
        out[entry.key] = Map<String, Object?>.from(payload);
      }
    }
    return out;
  }

  /// 全量持久化（若为空则清理键）。
  Future<void> saveAll(
    Map<String, Map<String, Map<String, Object?>>> data,
  ) async {
    if (data.isEmpty) {
      await _prefs.remove(prefKey);
      return;
    }
    await _prefs.setString(prefKey, jsonEncode(data));
  }

  /// 合并来自备份的实体扩展槽位。
  Future<void> mergeAll(
    Map<String, Map<String, Map<String, Object?>>> incoming, {
    bool overwriteExisting = false,
  }) async {
    if (incoming.isEmpty) return;
    final current = loadAll();
    for (final entityEntry in incoming.entries) {
      final targetPlugins = current.putIfAbsent(
        entityEntry.key,
        () => <String, Map<String, Object?>>{},
      );
      for (final pluginEntry in entityEntry.value.entries) {
        if (overwriteExisting || !targetPlugins.containsKey(pluginEntry.key)) {
          targetPlugins[pluginEntry.key] = Map<String, Object?>.from(
            pluginEntry.value,
          );
        }
      }
    }
    await saveAll(current);
  }

  /// 清空全部实体扩展槽位。
  Future<void> clear() => _prefs.remove(prefKey);
}
