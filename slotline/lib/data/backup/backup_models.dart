import 'package:flutter/foundation.dart';

/// 备份恢复模式。
enum RestoreMode {
  /// 合并导入：保留现有条目，新增不存在的数据，冲突条目默认保留本地。
  merge('merge', '合并导入'),

  /// 完全覆盖：以备份包内容完整替换当前全部核心数据与设置（操作前自动生成安全回滚点）。
  replace('replace', '完全覆盖');

  const RestoreMode(this.storageKey, this.label);

  final String storageKey;
  final String label;
}

/// 本地备份存储目标模式。
enum LocalBackupStorageMode {
  privateDir('private', '应用私有目录'),
  safTree('saf', '自定义外部文件夹 (SAF)');

  const LocalBackupStorageMode(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static LocalBackupStorageMode fromStorageKey(String? raw) =>
      raw == 'saf' ? safTree : privateDir;
}

/// 自动轮转备份周期。
enum AutoBackupSchedule {
  off('off', '关闭'),
  daily('daily', '每日自动'),
  weekly('weekly', '每周自动');

  const AutoBackupSchedule(this.storageKey, this.label);

  final String storageKey;
  final String label;

  Duration? get minInterval => switch (this) {
    off => null,
    daily => const Duration(hours: 20),
    weekly => const Duration(days: 6),
  };

  static AutoBackupSchedule fromStorageKey(String? raw) => values.firstWhere(
    (e) => e.storageKey == raw,
    orElse: () => AutoBackupSchedule.off,
  );
}

/// 核心数据节清单元信息（`manifest.json -> sections[]`）。
@immutable
class BackupSectionMeta {
  const BackupSectionMeta({
    required this.namespace,
    required this.schemaVersion,
    required this.path,
    required this.sha256,
    required this.bytes,
  });

  final String namespace;
  final int schemaVersion;
  final String path;
  final String sha256;
  final int bytes;

  Map<String, Object?> toJson() => <String, Object?>{
    'namespace': namespace,
    'schemaVersion': schemaVersion,
    'path': path,
    'sha256': sha256,
    'bytes': bytes,
  };

  factory BackupSectionMeta.fromJson(Map<String, Object?> json) =>
      BackupSectionMeta(
        namespace: (json['namespace'] as String?) ?? '',
        schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
        path: (json['path'] as String?) ?? '',
        sha256: (json['sha256'] as String?) ?? '',
        bytes: (json['bytes'] as num?)?.toInt() ?? 0,
      );
}

/// 插件数据节清单元信息（`manifest.json -> plugins[]`）。
@immutable
class BackupPluginMeta {
  const BackupPluginMeta({
    required this.pluginId,
    required this.displayName,
    required this.pluginVersion,
    required this.minPluginVersion,
    required this.schemaVersion,
    this.marketId,
    required this.path,
    required this.sha256,
    required this.bytes,
    this.attachments = const <String>[],
  });

  final String pluginId;
  final String displayName;
  final String pluginVersion;
  final String minPluginVersion;
  final int schemaVersion;
  final String? marketId;
  final String path;
  final String sha256;
  final int bytes;
  final List<String> attachments;

  Map<String, Object?> toJson() => <String, Object?>{
    'pluginId': pluginId,
    'displayName': displayName,
    'pluginVersion': pluginVersion,
    'minPluginVersion': minPluginVersion,
    'schemaVersion': schemaVersion,
    if (marketId != null && marketId!.isNotEmpty) 'marketId': marketId,
    'path': path,
    'sha256': sha256,
    'bytes': bytes,
    if (attachments.isNotEmpty) 'attachments': attachments,
  };

  factory BackupPluginMeta.fromJson(Map<String, Object?> json) {
    final rawAtt = json['attachments'];
    return BackupPluginMeta(
      pluginId: (json['pluginId'] as String?) ?? '',
      displayName: (json['displayName'] as String?) ?? '',
      pluginVersion: (json['pluginVersion'] as String?) ?? '1.0.0',
      minPluginVersion: (json['minPluginVersion'] as String?) ?? '1.0.0',
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
      marketId: json['marketId'] as String?,
      path: (json['path'] as String?) ?? '',
      sha256: (json['sha256'] as String?) ?? '',
      bytes: (json['bytes'] as num?)?.toInt() ?? 0,
      attachments: rawAtt is List
          ? rawAtt.whereType<String>().toList(growable: false)
          : const <String>[],
    );
  }
}

/// 备份附件元信息（`manifest.json -> attachments[]`）。
@immutable
class BackupAttachmentMeta {
  const BackupAttachmentMeta({
    required this.id,
    required this.path,
    required this.mime,
    required this.sha256,
    required this.bytes,
    this.owners = const <String>[],
  });

  final String id;
  final String path;
  final String mime;
  final String sha256;
  final int bytes;
  final List<String> owners;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'path': path,
    'mime': mime,
    'sha256': sha256,
    'bytes': bytes,
    'owners': owners,
  };

  factory BackupAttachmentMeta.fromJson(Map<String, Object?> json) {
    final rawOwners = json['owners'];
    return BackupAttachmentMeta(
      id: (json['id'] as String?) ?? '',
      path: (json['path'] as String?) ?? '',
      mime: (json['mime'] as String?) ?? 'application/octet-stream',
      sha256: (json['sha256'] as String?) ?? '',
      bytes: (json['bytes'] as num?)?.toInt() ?? 0,
      owners: rawOwners is List
          ? rawOwners.whereType<String>().toList(growable: false)
          : const <String>[],
    );
  }
}

/// 备份包统计摘要。
@immutable
class BackupSummary {
  const BackupSummary({
    this.eventsCount = 0,
    this.shelfFoldersCount = 0,
    this.shelfTodosCount = 0,
    this.metaCount = 0,
    this.stashCount = 0,
    this.attachmentsCount = 0,
    this.pluginsCount = 0,
  });

  final int eventsCount;
  final int shelfFoldersCount;
  final int shelfTodosCount;
  final int metaCount;
  final int stashCount;
  final int attachmentsCount;
  final int pluginsCount;

  Map<String, Object?> toJson() => <String, Object?>{
    'eventsCount': eventsCount,
    'shelfFoldersCount': shelfFoldersCount,
    'shelfTodosCount': shelfTodosCount,
    'metaCount': metaCount,
    'stashCount': stashCount,
    'attachmentsCount': attachmentsCount,
    'pluginsCount': pluginsCount,
  };

  factory BackupSummary.fromJson(Map<String, Object?> json) => BackupSummary(
    eventsCount: (json['eventsCount'] as num?)?.toInt() ?? 0,
    shelfFoldersCount: (json['shelfFoldersCount'] as num?)?.toInt() ?? 0,
    shelfTodosCount: (json['shelfTodosCount'] as num?)?.toInt() ?? 0,
    metaCount: (json['metaCount'] as num?)?.toInt() ?? 0,
    stashCount: (json['stashCount'] as num?)?.toInt() ?? 0,
    attachmentsCount: (json['attachmentsCount'] as num?)?.toInt() ?? 0,
    pluginsCount: (json['pluginsCount'] as num?)?.toInt() ?? 0,
  );
}

/// SlotLine Open Package v1 备份清单（`manifest.json`）。
@immutable
class BackupManifest {
  const BackupManifest({
    this.format = formatIdentifier,
    this.formatVersion = currentFormatVersion,
    required this.backupId,
    required this.appVersion,
    required this.createdAt,
    required this.devicePlatform,
    required this.deviceLabel,
    required this.summary,
    required this.sections,
    this.plugins = const <BackupPluginMeta>[],
    this.attachments = const <BackupAttachmentMeta>[],
  });

  static const String formatIdentifier = 'slotline-backup';
  static const int currentFormatVersion = 1;

  final String format;
  final int formatVersion;
  final String backupId;
  final String appVersion;
  final DateTime createdAt;
  final String devicePlatform;
  final String deviceLabel;
  final BackupSummary summary;
  final List<BackupSectionMeta> sections;
  final List<BackupPluginMeta> plugins;
  final List<BackupAttachmentMeta> attachments;

  Map<String, Object?> toJson() => <String, Object?>{
    'format': format,
    'formatVersion': formatVersion,
    'backupId': backupId,
    'appVersion': appVersion,
    'createdAt': createdAt.toIso8601String(),
    'device': <String, Object?>{
      'platform': devicePlatform,
      'label': deviceLabel,
    },
    'summary': summary.toJson(),
    'sections': sections.map((s) => s.toJson()).toList(growable: false),
    'plugins': plugins.map((p) => p.toJson()).toList(growable: false),
    'attachments': attachments.map((a) => a.toJson()).toList(growable: false),
  };

  factory BackupManifest.fromJson(Map<String, Object?> json) {
    final deviceRaw = json['device'];
    final deviceMap = deviceRaw is Map
        ? deviceRaw.cast<String, Object?>()
        : const <String, Object?>{};
    final summaryRaw = json['summary'];
    final summaryMap = summaryRaw is Map
        ? summaryRaw.cast<String, Object?>()
        : const <String, Object?>{};
    final rawSections = json['sections'];
    final rawPlugins = json['plugins'];
    final rawAttachments = json['attachments'];
    return BackupManifest(
      format: (json['format'] as String?) ?? '',
      formatVersion: (json['formatVersion'] as num?)?.toInt() ?? 0,
      backupId: (json['backupId'] as String?) ?? '',
      appVersion: (json['appVersion'] as String?) ?? '',
      createdAt:
          DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      devicePlatform: (deviceMap['platform'] as String?) ?? 'unknown',
      deviceLabel: (deviceMap['label'] as String?) ?? '未知设备',
      summary: BackupSummary.fromJson(summaryMap),
      sections: rawSections is List
          ? rawSections
                .whereType<Map>()
                .map(
                  (m) => BackupSectionMeta.fromJson(m.cast<String, Object?>()),
                )
                .toList(growable: false)
          : const <BackupSectionMeta>[],
      plugins: rawPlugins is List
          ? rawPlugins
                .whereType<Map>()
                .map(
                  (m) => BackupPluginMeta.fromJson(m.cast<String, Object?>()),
                )
                .toList(growable: false)
          : const <BackupPluginMeta>[],
      attachments: rawAttachments is List
          ? rawAttachments
                .whereType<Map>()
                .map(
                  (m) =>
                      BackupAttachmentMeta.fromJson(m.cast<String, Object?>()),
                )
                .toList(growable: false)
          : const <BackupAttachmentMeta>[],
    );
  }
}

/// 备份包中某插件在本机的兼容性状态。
enum PluginCompatStatus {
  /// 已安装且版本满足要求，可直接恢复。
  ready,

  /// 本机尚未安装该插件，恢复时将原样保存在未知插件保留区（UnknownExtensionVault）。
  notInstalled,

  /// 本机已安装但版本低于 `minPluginVersion`，拒绝降级覆盖并转入保留区提示升级。
  versionTooLow,
}

/// 预览中的单个插件兼容性报告。
@immutable
class PluginPreviewItem {
  const PluginPreviewItem({
    required this.meta,
    required this.status,
    this.installedVersion,
  });

  final BackupPluginMeta meta;
  final PluginCompatStatus status;
  final String? installedVersion;
}

/// 解析备份包后展示给用户的导入前预览结果。
@immutable
class BackupPreview {
  const BackupPreview({
    required this.manifest,
    required this.fileSizeBytes,
    required this.isEncrypted,
    required this.integrityVerified,
    required this.conflictingEventCount,
    required this.newEventCount,
    required this.pluginItems,
    this.passwordHint,
    this.warnings = const <String>[],
  });

  final BackupManifest manifest;
  final int fileSizeBytes;
  final bool isEncrypted;
  final bool integrityVerified;
  final int conflictingEventCount;
  final int newEventCount;
  final List<PluginPreviewItem> pluginItems;
  final String? passwordHint;
  final List<String> warnings;
}

/// 单项恢复状态明细。
@immutable
class SectionRestoreOutcome {
  const SectionRestoreOutcome({
    required this.namespace,
    required this.displayName,
    required this.success,
    required this.importedCount,
    required this.skippedCount,
    this.message,
  });

  final String namespace;
  final String displayName;
  final bool success;
  final int importedCount;
  final int skippedCount;
  final String? message;
}

/// 恢复执行完成后的汇总报告。
@immutable
class BackupRestoreReport {
  const BackupRestoreReport({
    required this.mode,
    required this.backupId,
    required this.sectionOutcomes,
    required this.attachmentsRestored,
    required this.vaultedPlugins,
    required this.versionBlockedPlugins,
    required this.isolatedPluginErrors,
    this.rollbackSnapshotPath,
  });

  final RestoreMode mode;
  final String backupId;
  final List<SectionRestoreOutcome> sectionOutcomes;
  final int attachmentsRestored;
  final List<BackupPluginMeta> vaultedPlugins;
  final List<BackupPluginMeta> versionBlockedPlugins;
  final List<String> isolatedPluginErrors;
  final String? rollbackSnapshotPath;

  int get totalImported =>
      sectionOutcomes.fold<int>(0, (sum, item) => sum + item.importedCount);

  int get totalSkipped =>
      sectionOutcomes.fold<int>(0, (sum, item) => sum + item.skippedCount);
}

/// 快照来源类型。
enum BackupSnapshotSource {
  privateLocal('private', '私有目录'),
  safFolder('saf', '外部目录'),
  webDav('webdav', 'WebDAV 网盘'),
  pluginTransport('plugin', '插件网盘');

  const BackupSnapshotSource(this.storageKey, this.label);

  final String storageKey;
  final String label;
}

/// 本地或远端快照列表项。
@immutable
class BackupSnapshotEntry {
  const BackupSnapshotEntry({
    required this.id,
    required this.name,
    required this.sizeBytes,
    required this.createdAt,
    required this.isEncrypted,
    required this.isAuto,
    required this.source,
    this.deviceLabel,
    this.passwordHint,
    this.localPath,
    this.documentUri,
    this.remoteHref,
  });

  final String id;
  final String name;
  final int sizeBytes;
  final DateTime createdAt;
  final bool isEncrypted;
  final bool isAuto;
  final BackupSnapshotSource source;
  final String? deviceLabel;
  final String? passwordHint;
  final String? localPath;
  final String? documentUri;
  final String? remoteHref;
}

/// 本地备份偏好设置（不含任何敏感凭据）。
@immutable
class LocalBackupSettings {
  const LocalBackupSettings({
    this.storageMode = LocalBackupStorageMode.privateDir,
    this.safTreeUri,
    this.safDisplayName,
    this.autoSchedule = AutoBackupSchedule.off,
    this.retentionCount = 7,
    this.encryptLocal = false,
    this.lastAutoBackupAt,
    this.dirtySinceLastBackup = false,
  });

  final LocalBackupStorageMode storageMode;
  final String? safTreeUri;
  final String? safDisplayName;
  final AutoBackupSchedule autoSchedule;
  final int retentionCount;
  final bool encryptLocal;
  final DateTime? lastAutoBackupAt;
  final bool dirtySinceLastBackup;

  bool get hasSafFolder => safTreeUri != null && safTreeUri!.isNotEmpty;

  LocalBackupSettings copyWith({
    LocalBackupStorageMode? storageMode,
    String? safTreeUri,
    bool clearSafTree = false,
    String? safDisplayName,
    AutoBackupSchedule? autoSchedule,
    int? retentionCount,
    bool? encryptLocal,
    DateTime? lastAutoBackupAt,
    bool? dirtySinceLastBackup,
  }) => LocalBackupSettings(
    storageMode: storageMode ?? this.storageMode,
    safTreeUri: clearSafTree ? null : (safTreeUri ?? this.safTreeUri),
    safDisplayName: clearSafTree
        ? null
        : (safDisplayName ?? this.safDisplayName),
    autoSchedule: autoSchedule ?? this.autoSchedule,
    retentionCount: retentionCount ?? this.retentionCount,
    encryptLocal: encryptLocal ?? this.encryptLocal,
    lastAutoBackupAt: lastAutoBackupAt ?? this.lastAutoBackupAt,
    dirtySinceLastBackup: dirtySinceLastBackup ?? this.dirtySinceLastBackup,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'storageMode': storageMode.storageKey,
    if (safTreeUri != null) 'safTreeUri': safTreeUri,
    if (safDisplayName != null) 'safDisplayName': safDisplayName,
    'autoSchedule': autoSchedule.storageKey,
    'retentionCount': retentionCount,
    'encryptLocal': encryptLocal,
    if (lastAutoBackupAt != null)
      'lastAutoBackupAt': lastAutoBackupAt!.toIso8601String(),
    'dirtySinceLastBackup': dirtySinceLastBackup,
  };

  factory LocalBackupSettings.fromJson(Map<String, Object?> json) =>
      LocalBackupSettings(
        storageMode: LocalBackupStorageMode.fromStorageKey(
          json['storageMode'] as String?,
        ),
        safTreeUri: json['safTreeUri'] as String?,
        safDisplayName: json['safDisplayName'] as String?,
        autoSchedule: AutoBackupSchedule.fromStorageKey(
          json['autoSchedule'] as String?,
        ),
        retentionCount: ((json['retentionCount'] as num?)?.toInt() ?? 7)
            .clamp(3, 30),
        encryptLocal: (json['encryptLocal'] as bool?) ?? false,
        lastAutoBackupAt: DateTime.tryParse(
          (json['lastAutoBackupAt'] as String?) ?? '',
        ),
        dirtySinceLastBackup: (json['dirtySinceLastBackup'] as bool?) ?? false,
      );
}

/// 网盘备份非敏感配置（密码与备份加密密钥绝不存于此处，仅保存在 Keystore 安全存储）。
@immutable
class CloudBackupSettings {
  const CloudBackupSettings({
    this.transportId = 'builtin.webdav',
    this.serverUrl = '',
    this.remotePath = '/SlotLineBackups',
    this.username = '',
    this.allowInsecureLanHttp = false,
    this.encryptCloud = true,
    this.passwordHint = '',
    this.lastSyncAt,
    this.retentionCount = 15,
  });

  final String transportId;
  final String serverUrl;
  final String remotePath;
  final String username;
  final bool allowInsecureLanHttp;
  final bool encryptCloud;
  final String passwordHint;
  final DateTime? lastSyncAt;
  final int retentionCount;

  bool get isConfigured => serverUrl.trim().isNotEmpty;

  CloudBackupSettings copyWith({
    String? transportId,
    String? serverUrl,
    String? remotePath,
    String? username,
    bool? allowInsecureLanHttp,
    bool? encryptCloud,
    String? passwordHint,
    DateTime? lastSyncAt,
    int? retentionCount,
  }) => CloudBackupSettings(
    transportId: transportId ?? this.transportId,
    serverUrl: serverUrl ?? this.serverUrl,
    remotePath: remotePath ?? this.remotePath,
    username: username ?? this.username,
    allowInsecureLanHttp: allowInsecureLanHttp ?? this.allowInsecureLanHttp,
    encryptCloud: encryptCloud ?? this.encryptCloud,
    passwordHint: passwordHint ?? this.passwordHint,
    lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    retentionCount: retentionCount ?? this.retentionCount,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'transportId': transportId,
    'serverUrl': serverUrl,
    'remotePath': remotePath,
    'username': username,
    'allowInsecureLanHttp': allowInsecureLanHttp,
    'encryptCloud': encryptCloud,
    'passwordHint': passwordHint,
    if (lastSyncAt != null) 'lastSyncAt': lastSyncAt!.toIso8601String(),
    'retentionCount': retentionCount,
  };

  factory CloudBackupSettings.fromJson(Map<String, Object?> json) =>
      CloudBackupSettings(
        transportId: (json['transportId'] as String?) ?? 'builtin.webdav',
        serverUrl: (json['serverUrl'] as String?) ?? '',
        remotePath: (json['remotePath'] as String?) ?? '/SlotLineBackups',
        username: (json['username'] as String?) ?? '',
        allowInsecureLanHttp: (json['allowInsecureLanHttp'] as bool?) ?? false,
        encryptCloud: (json['encryptCloud'] as bool?) ?? true,
        passwordHint: (json['passwordHint'] as String?) ?? '',
        lastSyncAt: DateTime.tryParse((json['lastSyncAt'] as String?) ?? ''),
        retentionCount: ((json['retentionCount'] as num?)?.toInt() ?? 15)
            .clamp(3, 50),
      );
}

/// 只读网络活动记录条目（用于隐私透明审计，最近保留 20 条，绝不含密码/Token）。
@immutable
class NetworkActivityRecord {
  const NetworkActivityRecord({
    required this.timestamp,
    required this.method,
    required this.host,
    required this.path,
    required this.statusCode,
    required this.requestBytes,
    required this.responseBytes,
    required this.success,
    this.errorSummary,
  });

  final DateTime timestamp;
  final String method;
  final String host;
  final String path;
  final int statusCode;
  final int requestBytes;
  final int responseBytes;
  final bool success;
  final String? errorSummary;

  Map<String, Object?> toJson() => <String, Object?>{
    'timestamp': timestamp.toIso8601String(),
    'method': method,
    'host': host,
    'path': path,
    'statusCode': statusCode,
    'requestBytes': requestBytes,
    'responseBytes': responseBytes,
    'success': success,
    if (errorSummary != null) 'errorSummary': errorSummary,
  };

  factory NetworkActivityRecord.fromJson(Map<String, Object?> json) =>
      NetworkActivityRecord(
        timestamp:
            DateTime.tryParse((json['timestamp'] as String?) ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        method: (json['method'] as String?) ?? 'GET',
        host: (json['host'] as String?) ?? '',
        path: (json['path'] as String?) ?? '/',
        statusCode: (json['statusCode'] as num?)?.toInt() ?? 0,
        requestBytes: (json['requestBytes'] as num?)?.toInt() ?? 0,
        responseBytes: (json['responseBytes'] as num?)?.toInt() ?? 0,
        success: (json['success'] as bool?) ?? false,
        errorSummary: json['errorSummary'] as String?,
      );
}
