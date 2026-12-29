import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/attachment_store.dart';
import '../models/settings_model.dart';
import 'backup_models.dart';

/// 贡献者导出结果。
@immutable
class BackupContributorExport {
  const BackupContributorExport({
    required this.payload,
    this.referencedAssetIds = const <String>[],
    this.itemCount = 0,
  });

  /// UTF-8 可序列化的 JSON 对象。
  final Map<String, Object?> payload;

  /// 该模块引用的持久附件 ID 列表（`<sha256>.<ext>`）。
  final List<String> referencedAssetIds;

  /// 本节包含的记录条数（用于摘要统计）。
  final int itemCount;
}

/// 贡献者导入结果。
@immutable
class BackupContributorImportResult {
  const BackupContributorImportResult({
    this.importedCount = 0,
    this.skippedCount = 0,
    this.message,
  });

  final int importedCount;
  final int skippedCount;
  final String? message;
}

/// 备份/恢复上下文（传递附件库与解析工具，禁止第三方插件越权直接接触底层 SQLite）。
class BackupOperationContext {
  const BackupOperationContext({
    required this.attachmentStore,
  });

  final AttachmentStore attachmentStore;
}

/// 插件市场级统一备份贡献者契约（§4.2）：
/// - 内置核心 8 大域（`core.*`）与第三方插件市场插件（反向域名如 `com.author.pomodoro`）实现完全相同的接口；
/// - 严禁第三方插件使用 `core.` 命名空间前缀；
/// - 严禁将密码、Token、API Key 等敏感凭据写入 `exportData()`。
abstract class BackupContributor {
  /// 全局唯一命名空间：内置域 `core.*`，第三方插件强制反向域名（如 `com.example.pomodoro`）。
  String get namespace;

  /// 面向用户的可读名称（如「日程事件」「番茄专注」）。
  String get displayName;

  /// 是否为应用内置核心域（核心域写入 `sections[]`，第三方插件写入 `plugins[]`）。
  bool get isCore => false;

  /// 当前数据结构版本。
  int get schemaVersion => 1;

  /// 插件版本号（语义化版本 `x.y.z`，核心域可留空）。
  String get pluginVersion => '1.0.0';

  /// 能安全读取本次导出数据的最低插件版本（用于防降级覆盖）。
  String get minPluginVersion => '1.0.0';

  /// 插件市场标识（如 `slotline-market:com.example.pomodoro`），用于换机引导安装。
  String? get marketId => null;

  /// 导出本域全部非敏感持久化数据与引用的附件列表。
  Future<BackupContributorExport> exportData(BackupOperationContext context);

  /// 数据版本迁移钩子：当备份包 `schemaVersion` 低于当前版本时由引擎自动调用。
  Future<Map<String, Object?>> migrate(
    int fromVersion,
    Map<String, Object?> raw,
  ) async => raw;

  /// 将数据写入本地存储（`merge` 合并 / `replace` 覆盖）。
  Future<BackupContributorImportResult> importData(
    Map<String, Object?> raw,
    RestoreMode mode,
    BackupOperationContext context,
  );

  /// 列出本域当前引用的所有持久化附件 ID（用于孤立附件清理扫描）。
  Future<Set<String>> listReferencedAttachments(
    BackupOperationContext context,
  ) async => const <String>{};
}

/// 备份贡献者注册表（同时管理内置核心贡献者与第三方插件市场贡献者）。
class BackupContributorRegistry {
  final Map<String, BackupContributor> _core = <String, BackupContributor>{};
  final Map<String, BackupContributor> _plugins = <String, BackupContributor>{};

  static final RegExp _reverseDomainRegex = RegExp(
    r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_-]*)+$',
  );

  /// 注册内置核心域贡献者（命名空间必须以 `core.` 开头）。
  void registerCore(BackupContributor contributor) {
    if (!contributor.isCore || !contributor.namespace.startsWith('core.')) {
      throw ArgumentError(
        '核心贡献者必须声明 isCore=true 且命名空间以 core. 开头: ${contributor.namespace}',
      );
    }
    _core[contributor.namespace] = contributor;
  }

  /// 注册第三方插件市场贡献者（禁止占用 `core.` 命名空间，必须为反向域名）。
  void registerPlugin(BackupContributor contributor) {
    final id = contributor.namespace.trim();
    if (contributor.isCore || id.startsWith('core.')) {
      throw ArgumentError('第三方插件禁止使用 core. 保留命名空间: $id');
    }
    if (!_reverseDomainRegex.hasMatch(id)) {
      throw ArgumentError('第三方插件 ID 必须为合法反向域名（如 com.author.plugin）: $id');
    }
    _plugins[id] = contributor;
  }

  void unregisterPlugin(String pluginId) => _plugins.remove(pluginId);

  List<BackupContributor> get coreContributors =>
      List<BackupContributor>.unmodifiable(_core.values);

  List<BackupContributor> get pluginContributors =>
      List<BackupContributor>.unmodifiable(_plugins.values);

  BackupContributor? findCore(String namespace) => _core[namespace];

  BackupContributor? findPlugin(String pluginId) => _plugins[pluginId];

  /// 校验已安装插件版本是否满足备份包要求的 `minPluginVersion`。
  static bool isVersionCompatible({
    required String installedVersion,
    required String minRequiredVersion,
  }) {
    final installed = _parseSemver(installedVersion);
    final required = _parseSemver(minRequiredVersion);
    for (int i = 0; i < 3; i++) {
      if (installed[i] != required[i]) {
        return installed[i] > required[i];
      }
    }
    return true;
  }

  static List<int> _parseSemver(String raw) {
    final clean = raw.split('+').first.split('-').first.trim();
    final parts = clean.split('.');
    return List<int>.generate(3, (i) {
      if (i >= parts.length) return 0;
      return int.tryParse(parts[i]) ?? 0;
    });
  }
}

/// 未知插件/高版本插件数据的本地无损保留条目。
@immutable
class VaultedPluginEntry {
  const VaultedPluginEntry({
    required this.meta,
    required this.payloadJson,
    required this.vaultedAt,
    required this.reason,
  });

  final BackupPluginMeta meta;
  final String payloadJson;
  final DateTime vaultedAt;

  /// `'not_installed'` 或 `'version_too_low'`
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
    'meta': meta.toJson(),
    'payloadJson': payloadJson,
    'vaultedAt': vaultedAt.toIso8601String(),
    'reason': reason,
  };

  factory VaultedPluginEntry.fromJson(Map<String, Object?> json) {
    final metaRaw = json['meta'];
    return VaultedPluginEntry(
      meta: BackupPluginMeta.fromJson(
        metaRaw is Map
            ? metaRaw.cast<String, Object?>()
            : const <String, Object?>{},
      ),
      payloadJson: (json['payloadJson'] as String?) ?? '{}',
      vaultedAt:
          DateTime.tryParse((json['vaultedAt'] as String?) ?? '') ??
          DateTime.now(),
      reason: (json['reason'] as String?) ?? 'not_installed',
    );
  }
}

/// 未知插件无损保留区（UnknownExtensionVault，§4.3 防线 1 & 3）：
/// - 恢复含未安装插件或高版本插件数据的备份时，原始 JSON 与附件引用全部无损暂存；
/// - 后续再次导出备份包时原样透传携带，绝不丢数；
/// - 当用户从插件市场安装或升级回对应插件后，调用 [claimForPlugin] 即可自动认领迁入激活。
class UnknownExtensionVault {
  UnknownExtensionVault(this._prefs);

  static const String prefKey = '${AppSettings.keyPrefix}unknown_ext_vault_v1';

  final SharedPreferences _prefs;

  Map<String, VaultedPluginEntry> loadAll() {
    final raw = _prefs.getString(prefKey);
    if (raw == null || raw.trim().isEmpty) {
      return <String, VaultedPluginEntry>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, VaultedPluginEntry>{};
      final out = <String, VaultedPluginEntry>{};
      for (final entry in decoded.entries) {
        if (entry.key is String && entry.value is Map) {
          final parsed = VaultedPluginEntry.fromJson(
            (entry.value as Map).cast<String, Object?>(),
          );
          if (parsed.meta.pluginId.isNotEmpty) {
            out[entry.key as String] = parsed;
          }
        }
      }
      return out;
    } catch (_) {
      return <String, VaultedPluginEntry>{};
    }
  }

  Future<void> saveEntry(VaultedPluginEntry entry) async {
    final all = loadAll();
    all[entry.meta.pluginId] = entry;
    await _saveAll(all);
  }

  /// 供新安装/升级后的插件认领其历史保留数据；认领后自动从保留区移除。
  Future<VaultedPluginEntry?> claimForPlugin(String pluginId) async {
    final all = loadAll();
    final entry = all.remove(pluginId);
    if (entry != null) {
      await _saveAll(all);
    }
    return entry;
  }

  /// 收集所有保留插件引用的附件 ID，防止被孤立附件清理误删。
  Set<String> listReferencedAttachments() {
    final out = <String>{};
    for (final entry in loadAll().values) {
      out.addAll(entry.meta.attachments);
    }
    return out;
  }

  Future<void> clear() => _prefs.remove(prefKey);

  Future<void> _saveAll(Map<String, VaultedPluginEntry> all) async {
    if (all.isEmpty) {
      await _prefs.remove(prefKey);
      return;
    }
    await _prefs.setString(
      prefKey,
      jsonEncode(all.map((k, v) => MapEntry(k, v.toJson()))),
    );
  }
}
