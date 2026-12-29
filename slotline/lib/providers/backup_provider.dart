import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../core/constants/app_version.dart';
import '../core/utils/attachment_store.dart';
import '../core/utils/backup_platform_bridge.dart';
import '../core/utils/coalesced_prefs_writer.dart';
import '../data/backup/backup_contributor.dart';
import '../data/backup/backup_crypto.dart';
import '../data/backup/backup_engine.dart';
import '../data/backup/backup_models.dart';
import '../data/backup/backup_transport.dart';
import '../data/backup/core_contributors.dart';
import '../data/backup/exchange_codec.dart';
import '../data/backup/network_activity_log.dart';
import '../data/models/file_shelf_models.dart';
import '../data/models/settings_model.dart';
import 'agenda_widget.dart';
import 'event_axis_provider.dart';
import 'events_provider.dart';
import 'file_shelf_provider.dart';
import 'floating_agenda.dart';
import 'item_meta_provider.dart';
import 'providers.dart';
import 'settings_provider.dart';
import 'stash_provider.dart';

const String _localBackupSettingsKey =
    '${AppSettings.keyPrefix}local_backup_settings_v1';
const String _cloudBackupSettingsKey =
    '${AppSettings.keyPrefix}cloud_backup_settings_v1';

/// Keystore 密钥槽位名（严禁落入 SharedPreferences 与备份包）。
abstract final class BackupSecretKeys {
  static const String webDavPassword = 'webdav_password_v1';
  static const String cloudEncryptPassphrase = 'cloud_backup_passphrase_v1';
  static const String cloudPasswordVerifier = 'cloud_backup_verifier_v1';
  static const String localEncryptPassphrase = 'local_backup_passphrase_v1';
}

final backupPlatformBridgeProvider = Provider<BackupPlatformBridge>(
  (ref) => BackupPlatformBridge(),
);

/// 应用版本真源 Provider：初始使用静态 [AppVersion.fallback]，在 Android 运行时自动同步原生 PackageInfo。
final appVersionInfoProvider = FutureProvider<AppVersionInfo>((ref) async {
  try {
    final device = await ref.read(backupPlatformBridgeProvider).getDeviceInfo();
    return device.toVersionInfo();
  } catch (_) {
    return AppVersion.fallback;
  }
});

final attachmentStoreProvider = Provider<AttachmentStore>(
  (ref) => AttachmentStore(),
);

final unknownExtensionVaultProvider = Provider<UnknownExtensionVault>(
  (ref) => UnknownExtensionVault(ref.watch(sharedPreferencesProvider)),
);

final networkActivityLogProvider = Provider<NetworkActivityLog>(
  (ref) => NetworkActivityLog(ref.watch(sharedPreferencesProvider)),
);

final privateLocalTransportProvider = Provider<PrivateLocalBackupTransport>(
  (ref) => PrivateLocalBackupTransport(),
);

/// 全局备份贡献者注册表（自动装载 8 大内置核心域，供未来插件市场动态注册/注销插件贡献者）。
final backupContributorRegistryProvider = Provider<BackupContributorRegistry>((
  ref,
) {
  final registry = BackupContributorRegistry();
  registerCoreBackupContributors(
    registry: registry,
    eventRepository: ref.watch(eventRepositoryProvider),
    prefs: ref.watch(sharedPreferencesProvider),
  );
  return registry;
});

/// 外部格式编解码器注册表（内置 `.ics` 与开放 JSON v2，供插件市场动态扩展格式）。
final exchangeCodecRegistryProvider = Provider<ExchangeCodecRegistry>((ref) {
  final registry = ExchangeCodecRegistry()
    ..register(IcsExchangeCodec())
    ..register(OpenJsonV2ExchangeCodec());
  return registry;
});

/// 第三方网盘传输通道注册表（除内置 WebDAV 外，插件市场云盘扩展可注册至此处）。
final pluginBackupTransportsProvider = Provider<BackupTransportRegistry>(
  (ref) => BackupTransportRegistry(),
);

/// 核心备份与恢复引擎。
final backupEngineProvider = Provider<BackupEngine>((ref) {
  return BackupEngine(
    registry: ref.watch(backupContributorRegistryProvider),
    eventRepository: ref.watch(eventRepositoryProvider),
    prefs: ref.watch(sharedPreferencesProvider),
    attachmentStore: ref.watch(attachmentStoreProvider),
    platformBridge: ref.watch(backupPlatformBridgeProvider),
    unknownVault: ref.watch(unknownExtensionVaultProvider),
  );
});

/// 本地备份设置状态管理。
class LocalBackupSettingsNotifier extends Notifier<LocalBackupSettings> {
  @override
  LocalBackupSettings build() {
    final raw = ref
        .watch(sharedPreferencesProvider)
        .getString(_localBackupSettingsKey);
    if (raw == null || raw.trim().isEmpty) return const LocalBackupSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return LocalBackupSettings.fromJson(decoded.cast<String, Object?>());
      }
    } catch (_) {}
    return const LocalBackupSettings();
  }

  Future<void> update(
    LocalBackupSettings Function(LocalBackupSettings current) transform,
  ) async {
    final next = transform(state);
    state = next;
    await ref
        .read(sharedPreferencesProvider)
        .setString(_localBackupSettingsKey, jsonEncode(next.toJson()));
  }
}

final localBackupSettingsProvider =
    NotifierProvider<LocalBackupSettingsNotifier, LocalBackupSettings>(
      LocalBackupSettingsNotifier.new,
    );

/// 网盘备份非敏感设置状态管理。
class CloudBackupSettingsNotifier extends Notifier<CloudBackupSettings> {
  @override
  CloudBackupSettings build() {
    final raw = ref
        .watch(sharedPreferencesProvider)
        .getString(_cloudBackupSettingsKey);
    if (raw == null || raw.trim().isEmpty) return const CloudBackupSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return CloudBackupSettings.fromJson(decoded.cast<String, Object?>());
      }
    } catch (_) {}
    return const CloudBackupSettings();
  }

  Future<void> update(
    CloudBackupSettings Function(CloudBackupSettings current) transform,
  ) async {
    final next = transform(state);
    state = next;
    await ref
        .read(sharedPreferencesProvider)
        .setString(_cloudBackupSettingsKey, jsonEncode(next.toJson()));
  }
}

final cloudBackupSettingsProvider =
    NotifierProvider<CloudBackupSettingsNotifier, CloudBackupSettings>(
      CloudBackupSettingsNotifier.new,
    );

/// 存储空间使用统计模型。
class StorageUsageSummary {
  const StorageUsageSummary({
    required this.databaseBytes,
    required this.localBackupsCount,
    required this.localBackupsBytes,
    required this.attachmentsCount,
    required this.attachmentsBytes,
    required this.orphanAttachmentsCount,
    required this.orphanAttachmentsBytes,
    required this.vaultedPluginsCount,
  });

  final int databaseBytes;
  final int localBackupsCount;
  final int localBackupsBytes;
  final int attachmentsCount;
  final int attachmentsBytes;
  final int orphanAttachmentsCount;
  final int orphanAttachmentsBytes;
  final int vaultedPluginsCount;

  int get totalBytes => databaseBytes + localBackupsBytes + attachmentsBytes;
}

/// 定时备份单次执行结果分类（同步回传给 Android WorkManager 决策是否指数退避重试）。
enum ScheduledBackupOutcome { success, skipped, retry, failed }

/// 轻刻数据管理总控器：统一编排完整备份、本地/SAF 轮转、WebDAV 加密同步、真后台定时调度与全量状态刷新。
class BackupController {
  BackupController(this._ref);

  static const MethodChannel workerChannel = MethodChannel(
    'slotline/backup_worker',
  );
  static const Duration _workerEarlyTolerance = Duration(minutes: 20);

  final Ref _ref;
  bool _localAutoBackupRunning = false;
  bool _cloudAutoBackupRunning = false;

  BackupEngine get engine => _ref.read(backupEngineProvider);
  BackupPlatformBridge get bridge => _ref.read(backupPlatformBridgeProvider);
  AttachmentStore get attachments => _ref.read(attachmentStoreProvider);
  NetworkActivityLog get networkLog => _ref.read(networkActivityLogProvider);
  PrivateLocalBackupTransport get privateLocalTransport =>
      _ref.read(privateLocalTransportProvider);

  /// 标记业务数据已产生变更（涵盖主界面、桌面小组件与悬浮窗写入），供下次定时或切后台补跑使用。
  void markDirty() {
    final local = _ref.read(localBackupSettingsProvider);
    if (local.autoSchedule != AutoBackupSchedule.off &&
        !local.dirtySinceLastBackup) {
      unawaited(
        _ref
            .read(localBackupSettingsProvider.notifier)
            .update((s) => s.copyWith(dirtySinceLastBackup: true)),
      );
    }
    final cloud = _ref.read(cloudBackupSettingsProvider);
    if (cloud.isAutoScheduled && !cloud.dirtySinceLastBackup) {
      unawaited(
        _ref
            .read(cloudBackupSettingsProvider.notifier)
            .update((s) => s.copyWith(dirtySinceLastBackup: true)),
      );
    }
  }

  /// 将最新本地与网盘定时配置同步至 Android 原生 WorkManager。
  Future<void> syncNativeBackupSchedules({bool forceReschedule = false}) async {
    try {
      await bridge.syncScheduledBackup(
        local: _ref.read(localBackupSettingsProvider),
        cloud: _ref.read(cloudBackupSettingsProvider),
        forceReschedule: forceReschedule,
      );
    } catch (_) {
      // 平台不支持或测试环境静默忽略
    }
  }

  /// 响应 Android WorkManager 无头后台唤醒请求。
  Future<Map<String, Object?>> handleWorkerMethodCall(MethodCall call) async {
    if (call.method != 'runScheduledBackup') {
      throw MissingPluginException();
    }
    final args = (call.arguments as Map?) ?? const <Object?, Object?>{};
    final target = (args['target'] as String?) ?? '';
    final ({ScheduledBackupOutcome outcome, String message}) res;
    if (target == 'local') {
      res = await runScheduledLocalBackup(fromWorker: true);
    } else if (target == 'cloud') {
      res = await runScheduledCloudBackup(fromWorker: true);
    } else {
      res = (outcome: ScheduledBackupOutcome.skipped, message: '未知备份目标');
    }
    return <String, Object?>{
      'outcome': res.outcome.name,
      'message': res.message,
    };
  }

  /// 恢复或清空完成后统一刷新全量 Riverpod 状态并重建桌面小组件缓存。
  Future<void> refreshAllAppState() async {
    _ref.invalidate(settingsProvider);
    _ref.invalidate(eventAxisProvider);
    _ref.invalidate(fileShelfProvider);
    _ref.invalidate(itemMetaProvider);
    _ref.invalidate(stashProvider);
    _ref.invalidate(shelfStashProvider);
    _ref.invalidate(timelineViewModeProvider);
    _ref.invalidate(lastChecklistModeProvider);
    _ref.invalidate(weekStripVisibleProvider);
    _ref.invalidate(moreCalendarExpandedProvider);
    _ref.invalidate(widgetOptionsProvider);
    _ref.invalidate(zoomLevelProvider);
    _ref.read(undoStackProvider.notifier).clear();

    if (supportsFloatingAgenda) {
      try {
        await refreshDesktopAgenda(_ref, DateTime.now());
      } catch (_) {
        // 测试或无宿主环境静默忽略
      }
    }
  }

  // ---------------------------------------------------------------------------
  // 1. Keystore 安全密钥管理（防遗忘三道护栏）
  // ---------------------------------------------------------------------------

  Future<bool> hasCloudEncryptionPassphrase() async {
    final v = await bridge.secureRead(BackupSecretKeys.cloudEncryptPassphrase);
    return v != null && v.isNotEmpty;
  }

  Future<String?> readCloudEncryptionPassphrase() =>
      bridge.secureRead(BackupSecretKeys.cloudEncryptPassphrase);

  Future<void> saveCloudEncryptionPassphrase(
    String passphrase, {
    required String passwordHint,
  }) async {
    final trimmed = passphrase.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('备份密码不能为空');
    }
    final verifier = await BackupCrypto.createPasswordVerifier(trimmed);
    await bridge.secureWrite(BackupSecretKeys.cloudEncryptPassphrase, trimmed);
    await bridge.secureWrite(BackupSecretKeys.cloudPasswordVerifier, verifier);
    await _ref
        .read(cloudBackupSettingsProvider.notifier)
        .update((s) => s.copyWith(passwordHint: passwordHint.trim()));
  }

  Future<void> clearCloudEncryptionPassphrase() async {
    await bridge.secureDelete(BackupSecretKeys.cloudEncryptPassphrase);
    await bridge.secureDelete(BackupSecretKeys.cloudPasswordVerifier);
  }

  /// 随时自测备份密码是否正确（防忘护栏 #3）。
  Future<bool> verifyCloudPassphrase(String candidate) async {
    final verifier = await bridge.secureRead(
      BackupSecretKeys.cloudPasswordVerifier,
    );
    if (verifier != null && verifier.isNotEmpty) {
      return BackupCrypto.verifyAgainstVerifier(verifier, candidate.trim());
    }
    final stored = await bridge.secureRead(
      BackupSecretKeys.cloudEncryptPassphrase,
    );
    return stored != null && stored == candidate.trim();
  }

  Future<String?> readWebDavPassword() =>
      bridge.secureRead(BackupSecretKeys.webDavPassword);

  Future<void> saveWebDavPassword(String password) async {
    if (password.isEmpty) {
      await bridge.secureDelete(BackupSecretKeys.webDavPassword);
    } else {
      await bridge.secureWrite(BackupSecretKeys.webDavPassword, password);
    }
  }

  // ---------------------------------------------------------------------------
  // 2. 完整备份包手动导出 / 分享 / 预览 / 恢复
  // ---------------------------------------------------------------------------

  Future<CreatedBackupPackage> buildFullBackup({
    bool encrypt = false,
    String? passphrase,
    String passwordHint = '',
    bool auto = false,
  }) => engine.createBackupPackage(
    encrypt: encrypt,
    passphrase: passphrase,
    passwordHint: passwordHint,
    auto: auto,
  );

  /// 将字节流通过系统 SAF「另存为」保存，桌面端则直接落入私有手动备份目录并返回路径。
  Future<({bool savedViaSaf, String locationLabel, File? localFallbackFile})>
  exportBytesToUserFile({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  }) async {
    final tmpDir = await getTemporaryDirectory();
    final staged = File(
      '${tmpDir.path}${Platform.pathSeparator}export_${DateTime.now().microsecondsSinceEpoch}_$fileName',
    );
    await staged.writeAsBytes(bytes, flush: true);
    try {
      final safRes = await bridge.createDocument(
        fileName: fileName,
        mimeType: mimeType,
        sourceFilePath: staged.path,
      );
      if (safRes.supported) {
        if (safRes.saved == null) {
          return (
            savedViaSaf: true,
            locationLabel: '',
            localFallbackFile: null,
          );
        }
        return (
          savedViaSaf: true,
          locationLabel: safRes.saved!.displayName,
          localFallbackFile: null,
        );
      }
      // 桌面端/非 Android 降级：直接写入应用私有导出目录
      final base = await getApplicationDocumentsDirectory();
      final outDir = Directory(
        '${base.path}${Platform.pathSeparator}slotline_exports',
      );
      if (!outDir.existsSync()) await outDir.create(recursive: true);
      final outFile = File('${outDir.path}${Platform.pathSeparator}$fileName');
      await outFile.writeAsBytes(bytes, flush: true);
      return (
        savedViaSaf: false,
        locationLabel: outFile.path,
        localFallbackFile: outFile,
      );
    } finally {
      if (staged.existsSync()) {
        try {
          await staged.delete();
        } catch (_) {}
      }
    }
  }

  /// 调用系统分享面板分享备份/导出文件。
  Future<bool> shareBytes({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? subject,
  }) async {
    final tmpDir = await getTemporaryDirectory();
    final staged = File(
      '${tmpDir.path}${Platform.pathSeparator}share_${DateTime.now().microsecondsSinceEpoch}_$fileName',
    );
    await staged.writeAsBytes(bytes, flush: true);
    try {
      return await bridge.shareFile(
        sourceFilePath: staged.path,
        fileName: fileName,
        mimeType: mimeType,
        subject: subject ?? fileName,
      );
    } finally {
      if (staged.existsSync()) {
        try {
          await staged.delete();
        } catch (_) {}
      }
    }
  }

  Future<BackupPreview> previewBackupBytes(
    Uint8List bytes, {
    String? passphrase,
  }) => engine.previewBackupBytes(bytes, passphrase: passphrase);

  Future<BackupRestoreReport> restoreBackupBytes(
    Uint8List bytes, {
    required RestoreMode mode,
    String? passphrase,
  }) => engine.restoreFromBytes(
    bytes,
    mode: mode,
    passphrase: passphrase,
    onStateCommitted: refreshAllAppState,
  );

  // ---------------------------------------------------------------------------
  // 3. 本地备份（私有目录 / SAF 目录 + 自动轮转）
  // ---------------------------------------------------------------------------

  BackupTransport activeLocalTransport() {
    final cfg = _ref.read(localBackupSettingsProvider);
    if (cfg.storageMode == LocalBackupStorageMode.safTree && cfg.hasSafFolder) {
      return SafFolderBackupTransport(
        bridge: bridge,
        treeUri: cfg.safTreeUri!,
        displayNameLabel: cfg.safDisplayName ?? '外部目录',
      );
    }
    return privateLocalTransport;
  }

  Future<List<BackupSnapshotEntry>> listLocalSnapshots() async {
    final transport = activeLocalTransport();
    return transport.listSnapshots();
  }

  Future<BackupSnapshotEntry> createLocalBackupNow({
    bool isAuto = false,
    bool? encryptOverride,
    String? passphrase,
    String passwordHint = '',
  }) async {
    final cfg = _ref.read(localBackupSettingsProvider);
    final shouldEncrypt = encryptOverride ?? cfg.encryptLocal;
    String? resolvedPass = passphrase;
    if (shouldEncrypt && (resolvedPass == null || resolvedPass.isEmpty)) {
      resolvedPass = await bridge.secureRead(
        BackupSecretKeys.localEncryptPassphrase,
      );
    }
    final pkg = await engine.createBackupPackage(
      encrypt: shouldEncrypt,
      passphrase: resolvedPass,
      passwordHint: passwordHint,
      auto: isAuto,
    );
    final transport = activeLocalTransport();
    final entry = await transport.uploadBytes(
      fileName: pkg.suggestedFileName,
      bytes: pkg.bytes,
      isAuto: isAuto,
    );
    final now = DateTime.now();
    if (isAuto) {
      await transport.pruneAutoSnapshots(cfg.retentionCount);
      await _ref
          .read(localBackupSettingsProvider.notifier)
          .update(
            (s) => s.copyWith(
              lastAutoBackupAt: now,
              lastAutoAttemptAt: now,
              clearLastAutoError: true,
              dirtySinceLastBackup: false,
            ),
          );
    } else {
      await _ref
          .read(localBackupSettingsProvider.notifier)
          .update(
            (s) => s.copyWith(
              clearLastAutoError: true,
              dirtySinceLastBackup: false,
            ),
          );
    }
    return entry;
  }

  Future<Uint8List> readLocalSnapshotBytes(BackupSnapshotEntry entry) async {
    if (entry.source == BackupSnapshotSource.safFolder) {
      final cfg = _ref.read(localBackupSettingsProvider);
      final transport = SafFolderBackupTransport(
        bridge: bridge,
        treeUri: cfg.safTreeUri ?? '',
        displayNameLabel: cfg.safDisplayName ?? '外部目录',
      );
      return transport.downloadSnapshot(entry);
    }
    return privateLocalTransport.downloadSnapshot(entry);
  }

  Future<bool> deleteLocalSnapshot(BackupSnapshotEntry entry) async {
    if (entry.source == BackupSnapshotSource.safFolder) {
      final cfg = _ref.read(localBackupSettingsProvider);
      final transport = SafFolderBackupTransport(
        bridge: bridge,
        treeUri: cfg.safTreeUri ?? '',
        displayNameLabel: cfg.safDisplayName ?? '外部目录',
      );
      return transport.deleteSnapshot(entry);
    }
    return privateLocalTransport.deleteSnapshot(entry);
  }

  /// 执行一次本地定时备份（支持 WorkManager 准点唤醒与切后台过期补跑）。
  Future<({ScheduledBackupOutcome outcome, String message})>
  runScheduledLocalBackup({bool fromWorker = false}) async {
    if (_localAutoBackupRunning) {
      return (outcome: ScheduledBackupOutcome.skipped, message: '本地备份正在进行中');
    }
    final cfg = _ref.read(localBackupSettingsProvider);
    if (cfg.autoSchedule == AutoBackupSchedule.off) {
      return (outcome: ScheduledBackupOutcome.skipped, message: '本地定时备份未开启');
    }
    final now = DateTime.now();
    final due = BackupScheduleCalculator.isDueForRun(
      schedule: cfg.autoSchedule,
      hour: cfg.scheduleHour,
      minute: cfg.scheduleMinute,
      weekday: cfg.scheduleWeekday,
      customIntervalMinutes: cfg.customIntervalMinutes,
      lastRunAt: cfg.lastAutoBackupAt,
      now: now,
      earlyTolerance: fromWorker ? _workerEarlyTolerance : Duration.zero,
    );
    if (!due) {
      return (outcome: ScheduledBackupOutcome.skipped, message: '未到下次本地备份计划时间');
    }
    if (cfg.onlyWhenChanged &&
        cfg.lastAutoBackupAt != null &&
        !cfg.dirtySinceLastBackup) {
      return (outcome: ScheduledBackupOutcome.skipped, message: '数据无新变更，已跳过');
    }
    if (cfg.encryptLocal) {
      final pass = await bridge.secureRead(
        BackupSecretKeys.localEncryptPassphrase,
      );
      if (pass == null || pass.isEmpty) {
        const msg = '已开启本地加密，但本机密钥库未找到备份密码';
        await _ref
            .read(localBackupSettingsProvider.notifier)
            .update(
              (s) => s.copyWith(lastAutoAttemptAt: now, lastAutoError: msg),
            );
        return (outcome: ScheduledBackupOutcome.failed, message: msg);
      }
    }

    _localAutoBackupRunning = true;
    try {
      await createLocalBackupNow(isAuto: true);
      return (outcome: ScheduledBackupOutcome.success, message: '本地定时备份完成');
    } catch (e) {
      final err = _compactError(e);
      await _ref
          .read(localBackupSettingsProvider.notifier)
          .update(
            (s) => s.copyWith(
              lastAutoAttemptAt: DateTime.now(),
              lastAutoError: err,
            ),
          );
      return (outcome: ScheduledBackupOutcome.failed, message: err);
    } finally {
      _localAutoBackupRunning = false;
    }
  }

  /// 执行一次网盘定时加密上传（支持 WorkManager 准点唤醒与切后台过期补跑）。
  Future<({ScheduledBackupOutcome outcome, String message})>
  runScheduledCloudBackup({bool fromWorker = false}) async {
    if (_cloudAutoBackupRunning) {
      return (outcome: ScheduledBackupOutcome.skipped, message: '网盘备份正在进行中');
    }
    final cfg = _ref.read(cloudBackupSettingsProvider);
    if (!cfg.isAutoScheduled) {
      return (outcome: ScheduledBackupOutcome.skipped, message: '网盘定时备份未开启');
    }
    final now = DateTime.now();
    final due = BackupScheduleCalculator.isDueForRun(
      schedule: cfg.autoSchedule,
      hour: cfg.scheduleHour,
      minute: cfg.scheduleMinute,
      weekday: cfg.scheduleWeekday,
      customIntervalMinutes: cfg.customIntervalMinutes,
      lastRunAt: cfg.lastAutoBackupAt,
      now: now,
      earlyTolerance: fromWorker ? _workerEarlyTolerance : Duration.zero,
    );
    if (!due) {
      return (outcome: ScheduledBackupOutcome.skipped, message: '未到下次网盘备份计划时间');
    }
    if (cfg.onlyWhenChanged &&
        cfg.lastAutoBackupAt != null &&
        !cfg.dirtySinceLastBackup) {
      return (outcome: ScheduledBackupOutcome.skipped, message: '数据无新变更，已跳过');
    }
    // 切后台兜底触发时手动检查 Wi-Fi 约束；WorkManager 路径已由系统约束保证，仍保留兜底校验。
    if (cfg.wifiOnly && !fromWorker) {
      final onWifi = await bridge.isOnUnmeteredNetwork();
      if (!onWifi) {
        return (
          outcome: ScheduledBackupOutcome.skipped,
          message: '当前非 Wi-Fi 网络，已等待 Wi-Fi 时上传',
        );
      }
    }
    if (cfg.encryptCloud) {
      final pass = await readCloudEncryptionPassphrase();
      if (pass == null || pass.isEmpty) {
        const msg = '已开启端到端加密，请先在网盘备份页设置备份密码';
        await _ref
            .read(cloudBackupSettingsProvider.notifier)
            .update(
              (s) => s.copyWith(lastAutoAttemptAt: now, lastAutoError: msg),
            );
        return (outcome: ScheduledBackupOutcome.failed, message: msg);
      }
    }

    _cloudAutoBackupRunning = true;
    try {
      await uploadCloudBackupNow(isAuto: true);
      return (outcome: ScheduledBackupOutcome.success, message: '网盘定时备份完成');
    } catch (e) {
      final err = _compactError(e);
      await _ref
          .read(cloudBackupSettingsProvider.notifier)
          .update(
            (s) => s.copyWith(
              lastAutoAttemptAt: DateTime.now(),
              lastAutoError: err,
            ),
          );
      final transient = _isTransientNetworkError(e);
      return (
        outcome: transient
            ? ScheduledBackupOutcome.retry
            : ScheduledBackupOutcome.failed,
        message: err,
      );
    } finally {
      _cloudAutoBackupRunning = false;
    }
  }

  /// 生命周期切后台/回前台兜底补跑（应对国产 ROM 限制后台调度，到期才触发、绝不重复连跑）。
  Future<void> maybeRunAutoBackupsOnLifecycle() async {
    await runScheduledLocalBackup(fromWorker: false);
    await runScheduledCloudBackup(fromWorker: false);
  }

  /// 兼容旧调用点。
  Future<void> maybeRunAutoBackup() => maybeRunAutoBackupsOnLifecycle();

  static String _compactError(Object e) {
    final text = e
        .toString()
        .replaceFirst(RegExp(r'^(Bad state:|StateError:|Exception:)\s*'), '')
        .trim();
    return text.length > 96 ? '${text.substring(0, 96)}…' : text;
  }

  static bool _isTransientNetworkError(Object e) {
    if (e is SocketException ||
        e is TimeoutException ||
        e is HandshakeException ||
        e is HttpException) {
      return true;
    }
    final msg = e.toString();
    return msg.contains('HTTP 5') ||
        msg.contains('HTTP 429') ||
        msg.contains('SocketException') ||
        msg.contains('TimeoutException');
  }

  // ---------------------------------------------------------------------------
  // 4. 网盘备份（WebDAV + 插件传输扩展 + 端到端加密）
  // ---------------------------------------------------------------------------

  BackupTransport buildActiveCloudTransport([CloudBackupSettings? override]) {
    final CloudBackupSettings cfg =
        override ?? _ref.read(cloudBackupSettingsProvider);
    final pluginTransport = _ref
        .read(pluginBackupTransportsProvider)
        .find(cfg.transportId);
    if (pluginTransport != null) return pluginTransport;
    return WebDavBackupTransport(
      settings: cfg,
      passwordProvider: readWebDavPassword,
      activityLog: networkLog,
    );
  }

  Future<String> testCloudConnection([CloudBackupSettings? override]) =>
      buildActiveCloudTransport(override).testConnection();

  Future<List<BackupSnapshotEntry>> listCloudSnapshots() =>
      buildActiveCloudTransport().listSnapshots();

  Future<BackupSnapshotEntry> uploadCloudBackupNow({
    bool isAuto = false,
    String? passphraseOverride,
  }) async {
    final cfg = _ref.read(cloudBackupSettingsProvider);
    String? passphrase = passphraseOverride;
    if (cfg.encryptCloud && (passphrase == null || passphrase.isEmpty)) {
      passphrase = await readCloudEncryptionPassphrase();
      if (passphrase == null || passphrase.isEmpty) {
        throw const BackupCryptoException('请先设置网盘端到端加密密码后再上传');
      }
    }
    final pkg = await engine.createBackupPackage(
      encrypt: cfg.encryptCloud,
      passphrase: passphrase,
      passwordHint: cfg.passwordHint,
      auto: isAuto,
      filePrefix: isAuto ? 'slotline-cloud-auto' : 'slotline-cloud',
    );
    final transport = buildActiveCloudTransport(cfg);
    final uploaded = await transport.uploadBytes(
      fileName: pkg.suggestedFileName,
      bytes: pkg.bytes,
      isAuto: isAuto,
    );
    final now = DateTime.now();
    if (isAuto) {
      try {
        await transport.pruneAutoSnapshots(cfg.retentionCount);
      } catch (_) {
        // 远端轮转清理失败不回滚已成功上传的快照
      }
      await _ref
          .read(cloudBackupSettingsProvider.notifier)
          .update(
            (s) => s.copyWith(
              lastSyncAt: now,
              lastAutoBackupAt: now,
              lastAutoAttemptAt: now,
              clearLastAutoError: true,
              dirtySinceLastBackup: false,
            ),
          );
    } else {
      await _ref
          .read(cloudBackupSettingsProvider.notifier)
          .update(
            (s) => s.copyWith(
              lastSyncAt: now,
              clearLastAutoError: true,
              dirtySinceLastBackup: false,
            ),
          );
    }
    return uploaded;
  }

  Future<Uint8List> downloadCloudSnapshotBytes(BackupSnapshotEntry entry) =>
      buildActiveCloudTransport().downloadSnapshot(entry);

  Future<bool> deleteCloudSnapshot(BackupSnapshotEntry entry) =>
      buildActiveCloudTransport().deleteSnapshot(entry);

  // ---------------------------------------------------------------------------
  // 5. 其他导入导出（ExchangeCodec：.ics / 开放 JSON v2 / 插件市场扩展）
  // ---------------------------------------------------------------------------

  Future<ExchangeExportSnapshot> _captureExchangeSnapshot() async {
    await PrefsFlushRegistry.flushAllAsync();
    final events = await _ref.read(eventRepositoryProvider).getAllEvents();
    return ExchangeExportSnapshot(
      events: events,
      axisState: _ref.read(eventAxisProvider),
      fileShelf: _ref.read(fileShelfProvider),
      itemMeta: _ref.read(itemMetaProvider),
      settings: _ref.read(settingsProvider),
      exportedAt: DateTime.now(),
    );
  }

  Future<ExchangeExportOutput> exportWithCodec(ExchangeCodec codec) async {
    final snapshot = await _captureExchangeSnapshot();
    return codec.exportSnapshot(snapshot);
  }

  Future<ExchangeImportPreview> previewExchangeImport({
    required ExchangeCodec codec,
    required Uint8List bytes,
  }) async {
    final draft = await codec.parseImport(bytes);
    final existingIds = (await _ref.read(eventRepositoryProvider).getAllEvents())
        .map((e) => e.id)
        .toSet();
    var conflicts = 0;
    var fresh = 0;
    for (final e in draft.events) {
      if (existingIds.contains(e.id)) {
        conflicts++;
      } else {
        fresh++;
      }
    }
    final existingTodoIds = _ref
        .read(fileShelfProvider)
        .todos
        .map((t) => t.id)
        .toSet();
    final freshTodos = draft.shelfTodos
        .where((t) => !existingTodoIds.contains(t.id))
        .length;
    return ExchangeImportPreview(
      codecId: codec.codecId,
      codecName: codec.displayName,
      draft: draft,
      newEventCount: fresh,
      conflictingEventCount: conflicts,
      newShelfTodoCount: freshTodos,
    );
  }

  /// 应用外部格式导入草稿（支持合并 / 覆盖模式，全部经过核心仓储事务校验落库）。
  Future<({int importedEvents, int skippedEvents, int importedTodos})>
  applyExchangeImport(
    ExchangeImportDraft draft, {
    required RestoreMode mode,
    bool applyImportedSettings = false,
  }) async {
    await PrefsFlushRegistry.flushAllAsync();
    final repo = _ref.read(eventRepositoryProvider);
    final int importedEvents;
    final int skippedEvents;
    if (mode == RestoreMode.replace) {
      importedEvents = await repo.replaceAllEvents(draft.events);
      skippedEvents = draft.events.length - importedEvents;
    } else {
      final res = await repo.mergeEvents(draft.events);
      importedEvents = res.imported;
      skippedEvents = res.skipped;
    }

    // 同步完成态与显式时刻
    final axisNotifier = _ref.read(eventAxisProvider.notifier);
    if (draft.doneEventIds.isNotEmpty) {
      axisNotifier.setEventsDone(draft.doneEventIds, true);
    }
    if (draft.explicitTimedEventIds.isNotEmpty) {
      axisNotifier.setExplicitTimes(draft.explicitTimedEventIds, true);
    }

    // 同步事项扩展元数据
    if (draft.itemMetaByRef.isNotEmpty) {
      final metaNotifier = _ref.read(itemMetaProvider.notifier);
      final currentMeta = _ref.read(itemMetaProvider);
      for (final entry in draft.itemMetaByRef.entries) {
        if (mode == RestoreMode.replace ||
            !currentMeta.byRef.containsKey(entry.key)) {
          metaNotifier.saveMeta(entry.key, entry.value);
        }
      }
    }

    // 同步文件栏文件夹与待办
    var importedTodos = 0;
    if (draft.shelfFolders.isNotEmpty || draft.shelfTodos.isNotEmpty) {
      final currentShelf = _ref.read(fileShelfProvider);
      if (mode == RestoreMode.replace) {
        _ref
            .read(fileShelfProvider.notifier)
            .restoreSnapshot(
              FileShelfState(
                folders: draft.shelfFolders,
                todos: draft.shelfTodos,
              ),
            );
        importedTodos = draft.shelfTodos.length;
      } else {
        final folderMap = <String, ShelfFolder>{
          for (final f in currentShelf.folders) f.id: f,
        };
        for (final f in draft.shelfFolders) {
          folderMap.putIfAbsent(f.id, () => f);
        }
        final todoMap = <String, ShelfTodo>{
          for (final t in currentShelf.todos) t.id: t,
        };
        for (final t in draft.shelfTodos) {
          if (!todoMap.containsKey(t.id)) {
            todoMap[t.id] = t;
            importedTodos++;
          }
        }
        _ref
            .read(fileShelfProvider.notifier)
            .restoreSnapshot(
              FileShelfState(
                folders: folderMap.values.toList(growable: false),
                todos: todoMap.values.toList(growable: false),
              ),
            );
      }
    }

    if (applyImportedSettings && draft.importedSettings != null) {
      await _ref
          .read(settingsProvider.notifier)
          .replaceAll(draft.importedSettings!);
    }

    await PrefsFlushRegistry.flushAllAsync();
    if (supportsFloatingAgenda) {
      try {
        await refreshDesktopAgenda(_ref, DateTime.now());
      } catch (_) {}
    }

    return (
      importedEvents: importedEvents,
      skippedEvents: skippedEvents,
      importedTodos: importedTodos,
    );
  }

  // ---------------------------------------------------------------------------
  // 6. 数据维护（存储统计 / 孤立附件清理 / 清空全部数据）
  // ---------------------------------------------------------------------------

  Future<StorageUsageSummary> measureStorageUsage() async {
    var dbBytes = 0;
    try {
      final docs = await getApplicationDocumentsDirectory();
      for (final suffix in const <String>['', '-wal', '-shm']) {
        final f = File('${docs.path}${Platform.pathSeparator}slotline.sqlite$suffix');
        if (f.existsSync()) dbBytes += await f.length();
      }
    } catch (_) {}

    final backupUsage = await privateLocalTransport.measureUsage();
    final referenced = await engine.collectAllReferencedAttachments();
    final attScan = await attachments.scanStorage(
      referencedAssetIds: referenced,
    );
    final vaultedCount = _ref.read(unknownExtensionVaultProvider).loadAll().length;

    return StorageUsageSummary(
      databaseBytes: dbBytes,
      localBackupsCount: backupUsage.fileCount,
      localBackupsBytes: backupUsage.totalBytes,
      attachmentsCount: attScan.totalFiles,
      attachmentsBytes: attScan.totalBytes,
      orphanAttachmentsCount: attScan.orphanFiles.length,
      orphanAttachmentsBytes: attScan.orphanBytes,
      vaultedPluginsCount: vaultedCount,
    );
  }

  Future<({int deletedCount, int freedBytes})> cleanOrphanAttachments() async {
    final referenced = await engine.collectAllReferencedAttachments();
    return attachments.cleanOrphans(referencedAssetIds: referenced);
  }

  Future<({String? safetySnapshotPath, int deletedEvents, int deletedAttachments})>
  clearAllUserData() => engine.clearAllData(
    onStateCommitted: refreshAllAppState,
  );
}

final backupControllerProvider = Provider<BackupController>(
  (ref) => BackupController(ref),
);

/// 轻量人类可读字节格式化（全数据管理 UI 复用）。
String formatByteSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
