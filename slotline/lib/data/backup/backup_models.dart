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

/// 自动/定时备份周期（向后兼容旧存储键 `off` / `daily` / `weekly`）。
enum AutoBackupSchedule {
  off('off', '关闭'),
  every6Hours('every_6h', '每 6 小时'),
  every12Hours('every_12h', '每 12 小时'),
  daily('daily', '每日定时'),
  weekly('weekly', '每周定时'),
  custom('custom', '自定义时间');

  const AutoBackupSchedule(this.storageKey, this.label);

  final String storageKey;
  final String label;

  /// 是否按固定间隔（每 6/12 小时或自定义间隔）调度。
  bool get usesFixedInterval =>
      this == every6Hours || this == every12Hours || this == custom;

  /// 是否为自定义间隔模式。
  bool get usesCustomInterval => this == custom;

  /// 是否按指定本地墙钟时刻（每日 / 每周）调度。
  bool get usesClockTime => this == daily || this == weekly;

  /// 是否需要选择星期几（每周定时）。
  bool get usesWeekday => this == weekly;

  Duration? intervalFor({int customIntervalMinutes = BackupScheduleCalculator.defaultCustomIntervalMinutes}) =>
      switch (this) {
        every6Hours => const Duration(hours: 6),
        every12Hours => const Duration(hours: 12),
        custom => Duration(
          minutes: customIntervalMinutes.clamp(
            BackupScheduleCalculator.minCustomIntervalMinutes,
            BackupScheduleCalculator.maxCustomIntervalMinutes,
          ),
        ),
        _ => null,
      };

  Duration? get fixedInterval => intervalFor();

  Duration? get minInterval => switch (this) {
    off => null,
    every6Hours => const Duration(hours: 6),
    every12Hours => const Duration(hours: 12),
    custom => const Duration(
      minutes: BackupScheduleCalculator.minCustomIntervalMinutes,
    ),
    daily => const Duration(hours: 20),
    weekly => const Duration(days: 6),
  };

  static AutoBackupSchedule fromStorageKey(String? raw) => values.firstWhere(
    (e) => e.storageKey == raw,
    orElse: () => AutoBackupSchedule.off,
  );
}

/// 定时备份计划时刻计算与过期补跑判定工具（纯本地墙钟语义，零平台依赖）。
abstract final class BackupScheduleCalculator {
  /// Android WorkManager 系统周期下限为 15 分钟，上限设为 30 天。
  static const int minCustomIntervalMinutes = 15;
  static const int maxCustomIntervalMinutes = 30 * 24 * 60;
  static const int defaultCustomIntervalMinutes = 180;

  static const List<String> _weekdayLabels = <String>[
    '周一',
    '周二',
    '周三',
    '周四',
    '周五',
    '周六',
    '周日',
  ];

  /// 用于防止 WorkManager 略早触发后又被切后台补跑重复执行的前窗宽容值。
  static const Duration _slotCoverageGrace = Duration(minutes: 30);

  static int clampCustomMinutes(int minutes) =>
      minutes.clamp(minCustomIntervalMinutes, maxCustomIntervalMinutes);

  static String formatCustomInterval(int minutes) {
    final safe = clampCustomMinutes(minutes);
    if (safe % (24 * 60) == 0) {
      return '${safe ~/ (24 * 60)} 天';
    }
    if (safe % 60 == 0) {
      return '${safe ~/ 60} 小时';
    }
    if (safe >= 60) {
      final h = safe ~/ 60;
      final m = safe % 60;
      return '$h 小时 $m 分钟';
    }
    return '$safe 分钟';
  }

  static String formatClock(int hour, int minute) =>
      '${hour.clamp(0, 23).toString().padLeft(2, '0')}:'
      '${minute.clamp(0, 59).toString().padLeft(2, '0')}';

  static String weekdayLabel(int isoWeekday) =>
      _weekdayLabels[(isoWeekday.clamp(1, 7)) - 1];

  static String formatShortBadge({
    required AutoBackupSchedule schedule,
    required int hour,
    required int minute,
    required int weekday,
    int customIntervalMinutes = defaultCustomIntervalMinutes,
  }) => switch (schedule) {
    AutoBackupSchedule.off => '关闭',
    AutoBackupSchedule.every6Hours => '每 6 小时',
    AutoBackupSchedule.every12Hours => '每 12 小时',
    AutoBackupSchedule.daily => '每日 ${formatClock(hour, minute)}',
    AutoBackupSchedule.weekly =>
      '${weekdayLabel(weekday)} ${formatClock(hour, minute)}',
    AutoBackupSchedule.custom => '每 ${formatCustomInterval(customIntervalMinutes)}',
  };

  /// 计算最近一个已到达（<= [now]）的计划触发槽位（用于每日/每周补跑判定）。
  static DateTime? mostRecentScheduledSlot({
    required AutoBackupSchedule schedule,
    required int hour,
    required int minute,
    required int weekday,
    required DateTime now,
  }) {
    final safeH = hour.clamp(0, 23);
    final safeM = minute.clamp(0, 59);
    switch (schedule) {
      case AutoBackupSchedule.daily:
        final todaySlot = DateTime(now.year, now.month, now.day, safeH, safeM);
        return now.isBefore(todaySlot)
            ? todaySlot.subtract(const Duration(days: 1))
            : todaySlot;
      case AutoBackupSchedule.weekly:
        final safeDow = weekday.clamp(1, 7);
        final diffDays = (now.weekday - safeDow + 7) % 7;
        final candidateDay = DateTime(
          now.year,
          now.month,
          now.day,
          safeH,
          safeM,
        ).subtract(Duration(days: diffDays));
        return now.isBefore(candidateDay)
            ? candidateDay.subtract(const Duration(days: 7))
            : candidateDay;
      case AutoBackupSchedule.off:
      case AutoBackupSchedule.every6Hours:
      case AutoBackupSchedule.every12Hours:
      case AutoBackupSchedule.custom:
        return null;
    }
  }

  /// 计算下一次计划执行时间，用于 UI 透明展示。
  static DateTime? nextScheduledAt({
    required AutoBackupSchedule schedule,
    required int hour,
    required int minute,
    required int weekday,
    int customIntervalMinutes = defaultCustomIntervalMinutes,
    DateTime? lastRunAt,
    DateTime? now,
  }) {
    final current = now ?? DateTime.now();
    final safeH = hour.clamp(0, 23);
    final safeM = minute.clamp(0, 59);
    switch (schedule) {
      case AutoBackupSchedule.off:
        return null;
      case AutoBackupSchedule.every6Hours:
      case AutoBackupSchedule.every12Hours:
      case AutoBackupSchedule.custom:
        final interval = schedule.intervalFor(
          customIntervalMinutes: customIntervalMinutes,
        )!;
        if (lastRunAt == null) {
          final firstDelay = interval < const Duration(minutes: 15)
              ? interval
              : const Duration(minutes: 15);
          return current.add(firstDelay);
        }
        final target = lastRunAt.add(interval);
        return target.isAfter(current) ? target : current;
      case AutoBackupSchedule.daily:
        final todaySlot = DateTime(
          current.year,
          current.month,
          current.day,
          safeH,
          safeM,
        );
        if (todaySlot.isAfter(current)) {
          if (lastRunAt != null &&
              !lastRunAt.isBefore(todaySlot.subtract(_slotCoverageGrace))) {
            return todaySlot.add(const Duration(days: 1));
          }
          return todaySlot;
        }
        return todaySlot.add(const Duration(days: 1));
      case AutoBackupSchedule.weekly:
        final safeDow = weekday.clamp(1, 7);
        var daysAhead = (safeDow - current.weekday + 7) % 7;
        var target = DateTime(
          current.year,
          current.month,
          current.day,
          safeH,
          safeM,
        ).add(Duration(days: daysAhead));
        if (!target.isAfter(current)) {
          target = target.add(const Duration(days: 7));
        } else if (lastRunAt != null &&
            !lastRunAt.isBefore(target.subtract(_slotCoverageGrace))) {
          target = target.add(const Duration(days: 7));
        }
        return target;
    }
  }

  /// 判断当前时刻是否到达或已错过一次应执行的定时备份。
  static bool isDueForRun({
    required AutoBackupSchedule schedule,
    required int hour,
    required int minute,
    required int weekday,
    int customIntervalMinutes = defaultCustomIntervalMinutes,
    DateTime? lastRunAt,
    required DateTime now,
    Duration earlyTolerance = Duration.zero,
  }) {
    if (schedule == AutoBackupSchedule.off) return false;
    if (schedule.usesFixedInterval) {
      if (lastRunAt == null) return true;
      final interval = schedule.intervalFor(
        customIntervalMinutes: customIntervalMinutes,
      )!;
      // 自定义短间隔（如 15~30 分钟）的提前宽容不超过间隔的 1/3，避免过早连跑。
      final maxTolerance = Duration(
        milliseconds: (interval.inMilliseconds / 3).floor(),
      );
      final appliedTolerance = earlyTolerance > maxTolerance
          ? maxTolerance
          : earlyTolerance;
      final effectiveInterval = interval > appliedTolerance
          ? interval - appliedTolerance
          : Duration.zero;
      return now.difference(lastRunAt) >= effectiveInterval;
    }
    final effectiveNow = now.add(earlyTolerance);
    final slot = mostRecentScheduledSlot(
      schedule: schedule,
      hour: hour,
      minute: minute,
      weekday: weekday,
      now: effectiveNow,
    );
    if (slot == null) return false;
    if (lastRunAt == null) return true;
    final coveredSince = slot.subtract(_slotCoverageGrace);
    return lastRunAt.isBefore(coveredSince);
  }

  static String formatNextRunLabel(DateTime? nextAt, {DateTime? now}) {
    if (nextAt == null) return '未启用';
    final current = now ?? DateTime.now();
    if (!nextAt.isAfter(current.add(const Duration(minutes: 1)))) {
      return '即将执行';
    }
    final clock = formatClock(nextAt.hour, nextAt.minute);
    final todayStart = DateTime(current.year, current.month, current.day);
    final targetDay = DateTime(nextAt.year, nextAt.month, nextAt.day);
    final diffDays = targetDay.difference(todayStart).inDays;
    if (diffDays == 0) return '今天 $clock';
    if (diffDays == 1) return '明天 $clock';
    if (diffDays >= 2 && diffDays <= 6) {
      return '${weekdayLabel(nextAt.weekday)} $clock';
    }
    return '${nextAt.month}月${nextAt.day}日 $clock';
  }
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
    this.scheduleHour = 23,
    this.scheduleMinute = 0,
    this.scheduleWeekday = DateTime.sunday,
    this.customIntervalMinutes =
        BackupScheduleCalculator.defaultCustomIntervalMinutes,
    this.onlyWhenChanged = true,
    this.retentionCount = 7,
    this.encryptLocal = false,
    this.lastAutoBackupAt,
    this.lastAutoAttemptAt,
    this.lastAutoError,
    this.dirtySinceLastBackup = false,
  });

  final LocalBackupStorageMode storageMode;
  final String? safTreeUri;
  final String? safDisplayName;
  final AutoBackupSchedule autoSchedule;
  final int scheduleHour;
  final int scheduleMinute;
  final int scheduleWeekday;
  final int customIntervalMinutes;
  final bool onlyWhenChanged;
  final int retentionCount;
  final bool encryptLocal;
  final DateTime? lastAutoBackupAt;
  final DateTime? lastAutoAttemptAt;
  final String? lastAutoError;
  final bool dirtySinceLastBackup;

  bool get hasSafFolder => safTreeUri != null && safTreeUri!.isNotEmpty;

  String get scheduleBadgeLabel => BackupScheduleCalculator.formatShortBadge(
    schedule: autoSchedule,
    hour: scheduleHour,
    minute: scheduleMinute,
    weekday: scheduleWeekday,
    customIntervalMinutes: customIntervalMinutes,
  );

  DateTime? nextScheduledAt([DateTime? now]) =>
      BackupScheduleCalculator.nextScheduledAt(
        schedule: autoSchedule,
        hour: scheduleHour,
        minute: scheduleMinute,
        weekday: scheduleWeekday,
        customIntervalMinutes: customIntervalMinutes,
        lastRunAt: lastAutoBackupAt,
        now: now,
      );

  LocalBackupSettings copyWith({
    LocalBackupStorageMode? storageMode,
    String? safTreeUri,
    bool clearSafTree = false,
    String? safDisplayName,
    AutoBackupSchedule? autoSchedule,
    int? scheduleHour,
    int? scheduleMinute,
    int? scheduleWeekday,
    int? customIntervalMinutes,
    bool? onlyWhenChanged,
    int? retentionCount,
    bool? encryptLocal,
    DateTime? lastAutoBackupAt,
    DateTime? lastAutoAttemptAt,
    String? lastAutoError,
    bool clearLastAutoError = false,
    bool? dirtySinceLastBackup,
  }) => LocalBackupSettings(
    storageMode: storageMode ?? this.storageMode,
    safTreeUri: clearSafTree ? null : (safTreeUri ?? this.safTreeUri),
    safDisplayName: clearSafTree
        ? null
        : (safDisplayName ?? this.safDisplayName),
    autoSchedule: autoSchedule ?? this.autoSchedule,
    scheduleHour: (scheduleHour ?? this.scheduleHour).clamp(0, 23),
    scheduleMinute: (scheduleMinute ?? this.scheduleMinute).clamp(0, 59),
    scheduleWeekday: (scheduleWeekday ?? this.scheduleWeekday).clamp(1, 7),
    customIntervalMinutes: BackupScheduleCalculator.clampCustomMinutes(
      customIntervalMinutes ?? this.customIntervalMinutes,
    ),
    onlyWhenChanged: onlyWhenChanged ?? this.onlyWhenChanged,
    retentionCount: retentionCount ?? this.retentionCount,
    encryptLocal: encryptLocal ?? this.encryptLocal,
    lastAutoBackupAt: lastAutoBackupAt ?? this.lastAutoBackupAt,
    lastAutoAttemptAt: lastAutoAttemptAt ?? this.lastAutoAttemptAt,
    lastAutoError: clearLastAutoError
        ? null
        : (lastAutoError ?? this.lastAutoError),
    dirtySinceLastBackup: dirtySinceLastBackup ?? this.dirtySinceLastBackup,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'storageMode': storageMode.storageKey,
    if (safTreeUri != null) 'safTreeUri': safTreeUri,
    if (safDisplayName != null) 'safDisplayName': safDisplayName,
    'autoSchedule': autoSchedule.storageKey,
    'scheduleHour': scheduleHour,
    'scheduleMinute': scheduleMinute,
    'scheduleWeekday': scheduleWeekday,
    'customIntervalMinutes': customIntervalMinutes,
    'onlyWhenChanged': onlyWhenChanged,
    'retentionCount': retentionCount,
    'encryptLocal': encryptLocal,
    if (lastAutoBackupAt != null)
      'lastAutoBackupAt': lastAutoBackupAt!.toIso8601String(),
    if (lastAutoAttemptAt != null)
      'lastAutoAttemptAt': lastAutoAttemptAt!.toIso8601String(),
    if (lastAutoError != null && lastAutoError!.isNotEmpty)
      'lastAutoError': lastAutoError,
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
        scheduleHour: ((json['scheduleHour'] as num?)?.toInt() ?? 23).clamp(
          0,
          23,
        ),
        scheduleMinute: ((json['scheduleMinute'] as num?)?.toInt() ?? 0).clamp(
          0,
          59,
        ),
        scheduleWeekday:
            ((json['scheduleWeekday'] as num?)?.toInt() ?? DateTime.sunday)
                .clamp(1, 7),
        customIntervalMinutes: BackupScheduleCalculator.clampCustomMinutes(
          (json['customIntervalMinutes'] as num?)?.toInt() ??
              BackupScheduleCalculator.defaultCustomIntervalMinutes,
        ),
        onlyWhenChanged: (json['onlyWhenChanged'] as bool?) ?? true,
        retentionCount: ((json['retentionCount'] as num?)?.toInt() ?? 7)
            .clamp(3, 30),
        encryptLocal: (json['encryptLocal'] as bool?) ?? false,
        lastAutoBackupAt: DateTime.tryParse(
          (json['lastAutoBackupAt'] as String?) ?? '',
        ),
        lastAutoAttemptAt: DateTime.tryParse(
          (json['lastAutoAttemptAt'] as String?) ?? '',
        ),
        lastAutoError: (json['lastAutoError'] as String?)?.trim().isEmpty ??
                true
            ? null
            : json['lastAutoError'] as String?,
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
    this.autoSchedule = AutoBackupSchedule.off,
    this.scheduleHour = 23,
    this.scheduleMinute = 30,
    this.scheduleWeekday = DateTime.sunday,
    this.customIntervalMinutes =
        BackupScheduleCalculator.defaultCustomIntervalMinutes,
    this.wifiOnly = true,
    this.onlyWhenChanged = true,
    this.dirtySinceLastBackup = false,
    this.lastAutoBackupAt,
    this.lastAutoAttemptAt,
    this.lastAutoError,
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
  final AutoBackupSchedule autoSchedule;
  final int scheduleHour;
  final int scheduleMinute;
  final int scheduleWeekday;
  final int customIntervalMinutes;
  final bool wifiOnly;
  final bool onlyWhenChanged;
  final bool dirtySinceLastBackup;
  final DateTime? lastAutoBackupAt;
  final DateTime? lastAutoAttemptAt;
  final String? lastAutoError;

  bool get isConfigured => serverUrl.trim().isNotEmpty;

  bool get isAutoScheduled =>
      isConfigured && autoSchedule != AutoBackupSchedule.off;

  String get scheduleBadgeLabel => BackupScheduleCalculator.formatShortBadge(
    schedule: autoSchedule,
    hour: scheduleHour,
    minute: scheduleMinute,
    weekday: scheduleWeekday,
    customIntervalMinutes: customIntervalMinutes,
  );

  DateTime? nextScheduledAt([DateTime? now]) => !isAutoScheduled
      ? null
      : BackupScheduleCalculator.nextScheduledAt(
          schedule: autoSchedule,
          hour: scheduleHour,
          minute: scheduleMinute,
          weekday: scheduleWeekday,
          customIntervalMinutes: customIntervalMinutes,
          lastRunAt: lastAutoBackupAt,
          now: now,
        );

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
    AutoBackupSchedule? autoSchedule,
    int? scheduleHour,
    int? scheduleMinute,
    int? scheduleWeekday,
    int? customIntervalMinutes,
    bool? wifiOnly,
    bool? onlyWhenChanged,
    bool? dirtySinceLastBackup,
    DateTime? lastAutoBackupAt,
    DateTime? lastAutoAttemptAt,
    String? lastAutoError,
    bool clearLastAutoError = false,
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
    autoSchedule: autoSchedule ?? this.autoSchedule,
    scheduleHour: (scheduleHour ?? this.scheduleHour).clamp(0, 23),
    scheduleMinute: (scheduleMinute ?? this.scheduleMinute).clamp(0, 59),
    scheduleWeekday: (scheduleWeekday ?? this.scheduleWeekday).clamp(1, 7),
    customIntervalMinutes: BackupScheduleCalculator.clampCustomMinutes(
      customIntervalMinutes ?? this.customIntervalMinutes,
    ),
    wifiOnly: wifiOnly ?? this.wifiOnly,
    onlyWhenChanged: onlyWhenChanged ?? this.onlyWhenChanged,
    dirtySinceLastBackup: dirtySinceLastBackup ?? this.dirtySinceLastBackup,
    lastAutoBackupAt: lastAutoBackupAt ?? this.lastAutoBackupAt,
    lastAutoAttemptAt: lastAutoAttemptAt ?? this.lastAutoAttemptAt,
    lastAutoError: clearLastAutoError
        ? null
        : (lastAutoError ?? this.lastAutoError),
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
    'autoSchedule': autoSchedule.storageKey,
    'scheduleHour': scheduleHour,
    'scheduleMinute': scheduleMinute,
    'scheduleWeekday': scheduleWeekday,
    'customIntervalMinutes': customIntervalMinutes,
    'wifiOnly': wifiOnly,
    'onlyWhenChanged': onlyWhenChanged,
    'dirtySinceLastBackup': dirtySinceLastBackup,
    if (lastAutoBackupAt != null)
      'lastAutoBackupAt': lastAutoBackupAt!.toIso8601String(),
    if (lastAutoAttemptAt != null)
      'lastAutoAttemptAt': lastAutoAttemptAt!.toIso8601String(),
    if (lastAutoError != null && lastAutoError!.isNotEmpty)
      'lastAutoError': lastAutoError,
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
        autoSchedule: AutoBackupSchedule.fromStorageKey(
          json['autoSchedule'] as String?,
        ),
        scheduleHour: ((json['scheduleHour'] as num?)?.toInt() ?? 23).clamp(
          0,
          23,
        ),
        scheduleMinute: ((json['scheduleMinute'] as num?)?.toInt() ?? 30).clamp(
          0,
          59,
        ),
        scheduleWeekday:
            ((json['scheduleWeekday'] as num?)?.toInt() ?? DateTime.sunday)
                .clamp(1, 7),
        customIntervalMinutes: BackupScheduleCalculator.clampCustomMinutes(
          (json['customIntervalMinutes'] as num?)?.toInt() ??
              BackupScheduleCalculator.defaultCustomIntervalMinutes,
        ),
        wifiOnly: (json['wifiOnly'] as bool?) ?? true,
        onlyWhenChanged: (json['onlyWhenChanged'] as bool?) ?? true,
        dirtySinceLastBackup: (json['dirtySinceLastBackup'] as bool?) ?? false,
        lastAutoBackupAt: DateTime.tryParse(
          (json['lastAutoBackupAt'] as String?) ?? '',
        ),
        lastAutoAttemptAt: DateTime.tryParse(
          (json['lastAutoAttemptAt'] as String?) ?? '',
        ),
        lastAutoError: (json['lastAutoError'] as String?)?.trim().isEmpty ??
                true
            ? null
            : json['lastAutoError'] as String?,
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
