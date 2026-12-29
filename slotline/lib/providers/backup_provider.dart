import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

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

/// 轻刻数据管理总控器：统一编排完整备份、本地/SAF 轮转、WebDAV 加密同步、外部格式导入导出与全量状态刷新。
class BackupController {
  BackupController(this._ref);

  final Ref _ref;
  bool _autoBackupRunning = false;

  BackupEngine get engine => _ref.read(backupEngineProvider);
  BackupPlatformBridge get bridge => _ref.read(backupPlatformBridgeProvider);
  AttachmentStore get attachments => _ref.read(attachmentStoreProvider);
  NetworkActivityLog get networkLog => _ref.read(networkActivityLogProvider);
  PrivateLocalBackupTransport get privateLocalTransport =>
      _ref.read(privateLocalTransportProvider);

  /// 标记业务数据已产生变更，供下次退后台或定时触发节流自动备份。
  void markDirty() {
    final current = _ref.read(localBackupSettingsProvider);
    if (current.autoSchedule == AutoBackupSchedule.off ||
        current.dirtySinceLastBackup) {
      return;
    }
    unawaited(
      _ref
          .read(localBackupSettingsProvider.notifier)
          .update((s) => s.copyWith(dirtySinceLastBackup: true)),
    );
  }

  /// 恢复或清空完成后统一刷新全量 Riverpod 状态并重建桌面小组件缓存。
  Future<void> refreshAllAppState() async {
    _ref.invalidate(settingsProvider);
    _ref.invalidate(eventAxisProvider);
    _ref.invalidate(fileShelfProvider);
    _ref.invalidate(itemMetaProvider);
    _ref.invalidate(stashProvider);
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
    if (isAuto) {
      await transport.pruneAutoSnapshots(cfg.retentionCount);
      await _ref
          .read(localBackupSettingsProvider.notifier)
          .update(
            (s) => s.copyWith(
              lastAutoBackupAt: DateTime.now(),
              dirtySinceLastBackup: false,
            ),
          );
    } else {
      await _ref
          .read(localBackupSettingsProvider.notifier)
          .update((s) => s.copyWith(dirtySinceLastBackup: false));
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

  /// 节流自动轮转触发点（应用退后台或启动后轻触发，不驻留耗电后台服务）。
  Future<void> maybeRunAutoBackup() async {
    if (_autoBackupRunning) return;
    final cfg = _ref.read(localBackupSettingsProvider);
    final interval = cfg.autoSchedule.minInterval;
    if (interval == null) return;
    final now = DateTime.now();
    final last = cfg.lastAutoBackupAt;
    if (last != null && now.difference(last) < interval) return;
    if (last != null && !cfg.dirtySinceLastBackup) return;
    // 若开启本地加密但无本机缓存密码，则不静默报错中断
    if (cfg.encryptLocal) {
      final pass = await bridge.secureRead(
        BackupSecretKeys.localEncryptPassphrase,
      );
      if (pass == null || pass.isEmpty) return;
    }

    _autoBackupRunning = true;
    try {
      await createLocalBackupNow(isAuto: true);
    } catch (_) {
      // 自动备份静默容错，绝不干扰前台体验
    } finally {
      _autoBackupRunning = false;
    }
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
      auto: false,
      filePrefix: 'slotline-cloud',
    );
    final transport = buildActiveCloudTransport(cfg);
    final uploaded = await transport.uploadBytes(
      fileName: pkg.suggestedFileName,
      bytes: pkg.bytes,
      isAuto: false,
    );
    await _ref
        .read(cloudBackupSettingsProvider.notifier)
        .update((s) => s.copyWith(lastSyncAt: DateTime.now()));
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
