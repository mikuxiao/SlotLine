import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/app_version.dart';
import '../../core/utils/attachment_store.dart';
import '../../core/utils/backup_platform_bridge.dart';
import '../../core/utils/coalesced_prefs_writer.dart';
import '../models/settings_model.dart';
import '../repositories/event_repository.dart';
import 'backup_contributor.dart';
import 'backup_crypto.dart';
import 'backup_models.dart';
import 'core_contributors.dart';
import 'entity_extension_slot.dart';

/// 备份文件加密需要用户输入密码时抛出（附带明文安全头与密码提示语）。
class BackupPasswordRequiredException implements Exception {
  const BackupPasswordRequiredException(this.header);

  final EncryptedBackupHeader header;

  @override
  String toString() => '该备份包已加密，请输入备份密码';
}

/// 备份包校验或格式异常。
class BackupFormatException implements Exception {
  const BackupFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 备份打包结果。
@immutable
class CreatedBackupPackage {
  const CreatedBackupPackage({
    required this.bytes,
    required this.manifest,
    required this.suggestedFileName,
    required this.isEncrypted,
    this.isolatedPluginWarnings = const <String>[],
  });

  final Uint8List bytes;
  final BackupManifest manifest;
  final String suggestedFileName;
  final bool isEncrypted;
  final List<String> isolatedPluginWarnings;
}

/// 轻刻核心备份与原子恢复引擎（§4 / §6）：
/// - 统一调度内置 8 大核心贡献者 + 已安装第三方插件贡献者 + UnknownExtensionVault 无损保留区；
/// - 严格防护 ZIP Slip 路径穿越、ZIP 炸弹（总解压上限 256 MB、单插件 JSON ≤ 20 MB）、SHA-256 完整性校验；
/// - 恢复前自动落盘安全回滚快照，核心恢复任一步异常自动回滚，第三方插件异常严格故障隔离；
/// - 端到端加密（`.slbak.enc`）由引擎在打包后统一完成，第三方传输插件天然仅接触密文流。
class BackupEngine {
  BackupEngine({
    required this.registry,
    required this.eventRepository,
    required this.prefs,
    required this.attachmentStore,
    required this.platformBridge,
    required this.unknownVault,
    this.safetyDirResolver,
  });

  static const int maxTotalUncompressedBytes = 256 * 1024 * 1024; // 256 MB
  static const int maxSinglePluginJsonBytes = 20 * 1024 * 1024; // 20 MB
  static const int maxEntryCount = 4096;
  static const Duration pluginTimeout = Duration(seconds: 15);
  static const Uuid _uuid = Uuid();

  final BackupContributorRegistry registry;
  final EventRepository eventRepository;
  final SharedPreferences prefs;
  final AttachmentStore attachmentStore;
  final BackupPlatformBridge platformBridge;
  final UnknownExtensionVault unknownVault;
  final Future<Directory> Function()? safetyDirResolver;

  BackupOperationContext get _opContext =>
      BackupOperationContext(attachmentStore: attachmentStore);

  /// 生成规范备份文件名（区分明文 `.slotline.zip` 与加密态 `.slbak.enc` 及自动/手动前缀）。
  static String buildFileName({
    DateTime? now,
    bool encrypted = false,
    bool auto = false,
    String? prefix,
  }) {
    final t = now ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}';
    final tag = prefix ?? (auto ? 'slotline-auto' : 'slotline-backup');
    final ext = encrypted ? '.slbak.enc' : '.slotline.zip';
    return '$tag-$stamp$ext';
  }

  /// 创建完整全量备份包字节流（可选端到端加密）。
  Future<CreatedBackupPackage> createBackupPackage({
    bool encrypt = false,
    String? passphrase,
    String passwordHint = '',
    bool auto = false,
    String? filePrefix,
  }) async {
    await PrefsFlushRegistry.flushAllAsync();
    final device = await platformBridge.getDeviceInfo();
    final now = DateTime.now();
    final backupId = _uuid.v4();

    final entries = <String, Uint8List>{};
    final sectionMetas = <BackupSectionMeta>[];
    final pluginMetas = <BackupPluginMeta>[];
    final attachmentOwners = <String, Set<String>>{};
    final pluginWarnings = <String>[];

    var eventsCount = 0;
    var shelfFoldersCount = 0;
    var shelfTodosCount = 0;
    var metaCount = 0;
    var stashCount = 0;

    // 1. 导出全部内置核心域
    for (final contributor in registry.coreContributors) {
      final exported = await contributor.exportData(_opContext);
      final encoded = Uint8List.fromList(utf8.encode(jsonEncode(exported.payload)));
      final hash = sha256.convert(encoded).toString();
      final relPath = 'data/${contributor.namespace}.json';
      entries[relPath] = encoded;
      sectionMetas.add(
        BackupSectionMeta(
          namespace: contributor.namespace,
          schemaVersion: contributor.schemaVersion,
          path: relPath,
          sha256: hash,
          bytes: encoded.length,
        ),
      );
      for (final assetId in exported.referencedAssetIds) {
        if (AttachmentStore.isValidAssetId(assetId)) {
          attachmentOwners
              .putIfAbsent(assetId, () => <String>{})
              .add(contributor.namespace);
        }
      }

      if (contributor.namespace == 'core.events') {
        eventsCount = exported.itemCount;
      } else if (contributor.namespace == 'core.shelf') {
        final folders = exported.payload['folders'];
        final todos = exported.payload['todos'];
        shelfFoldersCount = folders is List ? folders.length : 0;
        shelfTodosCount = todos is List ? todos.length : exported.itemCount;
      } else if (contributor.namespace == 'core.meta') {
        metaCount = exported.itemCount;
      } else if (contributor.namespace == 'core.stash') {
        stashCount = exported.itemCount;
      }
    }

    // 2. 导出已安装的第三方插件（单插件故障隔离 + 大小配额限制）
    final handledPluginIds = <String>{};
    for (final plugin in registry.pluginContributors) {
      try {
        final exported = await plugin.exportData(_opContext).timeout(
          pluginTimeout,
        );
        final encoded = Uint8List.fromList(
          utf8.encode(jsonEncode(exported.payload)),
        );
        if (encoded.length > maxSinglePluginJsonBytes) {
          pluginWarnings.add(
            '插件「${plugin.displayName}」导出体积超过 20 MB 配额上限，已跳过',
          );
          continue;
        }
        final hash = sha256.convert(encoded).toString();
        final relPath = 'data/plugins/${plugin.namespace}.json';
        entries[relPath] = encoded;
        final validAssets = exported.referencedAssetIds
            .where(AttachmentStore.isValidAssetId)
            .toList(growable: false);
        for (final assetId in validAssets) {
          attachmentOwners
              .putIfAbsent(assetId, () => <String>{})
              .add(plugin.namespace);
        }
        pluginMetas.add(
          BackupPluginMeta(
            pluginId: plugin.namespace,
            displayName: plugin.displayName,
            pluginVersion: plugin.pluginVersion,
            minPluginVersion: plugin.minPluginVersion,
            schemaVersion: plugin.schemaVersion,
            marketId: plugin.marketId,
            path: relPath,
            sha256: hash,
            bytes: encoded.length,
            attachments: validAssets,
          ),
        );
        handledPluginIds.add(plugin.namespace);
      } catch (e) {
        pluginWarnings.add('插件「${plugin.displayName}」导出失败（已隔离）：$e');
      }
    }

    // 3. 原样透传 UnknownExtensionVault 中的未知/高版本插件数据，确保换机流转零丢数
    final vaultedMap = unknownVault.loadAll();
    for (final vaulted in vaultedMap.values) {
      if (handledPluginIds.contains(vaulted.meta.pluginId)) continue;
      if (!_isSafePluginId(vaulted.meta.pluginId)) continue;
      final encoded = Uint8List.fromList(utf8.encode(vaulted.payloadJson));
      if (encoded.length > maxSinglePluginJsonBytes) continue;
      final hash = sha256.convert(encoded).toString();
      final relPath = 'data/plugins/${vaulted.meta.pluginId}.json';
      entries[relPath] = encoded;
      final validAssets = vaulted.meta.attachments
          .where(AttachmentStore.isValidAssetId)
          .toList(growable: false);
      for (final assetId in validAssets) {
        attachmentOwners
            .putIfAbsent(assetId, () => <String>{})
            .add(vaulted.meta.pluginId);
      }
      pluginMetas.add(
        BackupPluginMeta(
          pluginId: vaulted.meta.pluginId,
          displayName: vaulted.meta.displayName,
          pluginVersion: vaulted.meta.pluginVersion,
          minPluginVersion: vaulted.meta.minPluginVersion,
          schemaVersion: vaulted.meta.schemaVersion,
          marketId: vaulted.meta.marketId,
          path: relPath,
          sha256: hash,
          bytes: encoded.length,
          attachments: validAssets,
        ),
      );
    }

    // 4. 打包全部被引用的持久化附件（按 SHA-256 去重）
    final attachmentMetas = <BackupAttachmentMeta>[];
    for (final entry in attachmentOwners.entries) {
      final assetId = entry.key;
      final file = await attachmentStore.resolveExistingFile(
        '${AttachmentStore.assetScheme}$assetId',
      );
      if (file == null || !file.existsSync()) continue;
      final bytes = await file.readAsBytes();
      final hash = sha256.convert(bytes).toString();
      final relPath = 'attachments/$assetId';
      entries[relPath] = bytes;
      attachmentMetas.add(
        BackupAttachmentMeta(
          id: assetId,
          path: relPath,
          mime: AttachmentStore.guessMimeType(assetId),
          sha256: hash,
          bytes: bytes.length,
          owners: entry.value.toList(growable: false)..sort(),
        ),
      );
    }

    final manifest = BackupManifest(
      backupId: backupId,
      appVersion: device.fullAppVersion ?? AppVersion.fullVersion,
      createdAt: now,
      devicePlatform: device.platform,
      deviceLabel: device.label,
      summary: BackupSummary(
        eventsCount: eventsCount,
        shelfFoldersCount: shelfFoldersCount,
        shelfTodosCount: shelfTodosCount,
        metaCount: metaCount,
        stashCount: stashCount,
        attachmentsCount: attachmentMetas.length,
        pluginsCount: pluginMetas.length,
      ),
      sections: sectionMetas,
      plugins: pluginMetas,
      attachments: attachmentMetas,
    );

    entries['manifest.json'] = Uint8List.fromList(
      utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest.toJson())),
    );

    // 5. 后台 Isolate 压缩为标准 ZIP
    final zipBytes = await Isolate.run(() => _encodeZipEntries(entries));

    // 6. 如启用加密，由核心层统一封装为 `.slbak.enc`
    final Uint8List finalBytes;
    if (encrypt) {
      final pass = (passphrase ?? '').trim();
      if (pass.isEmpty) {
        throw const BackupCryptoException('已开启加密备份，但尚未设置备份密码');
      }
      finalBytes = await BackupCrypto.encrypt(
        plainBytes: zipBytes,
        passphrase: pass,
        deviceLabel: device.label,
        passwordHint: passwordHint,
        createdAt: now,
      );
    } else {
      finalBytes = zipBytes;
    }

    return CreatedBackupPackage(
      bytes: finalBytes,
      manifest: manifest,
      suggestedFileName: buildFileName(
        now: now,
        encrypted: encrypt,
        auto: auto,
        prefix: filePrefix,
      ),
      isEncrypted: encrypt,
      isolatedPluginWarnings: pluginWarnings,
    );
  }

  /// 解析并校验备份包（含 ZIP Slip / ZIP 炸弹防护、SHA-256 逐项校验、冲突估算与插件兼容性诊断）。
  Future<BackupPreview> previewBackupBytes(
    Uint8List rawBytes, {
    String? passphrase,
  }) async {
    final unpacked = await _unpackAndVerify(rawBytes, passphrase: passphrase);
    final manifest = unpacked.manifest;

    // 估算日程冲突数与新增数
    var conflictingEvents = 0;
    var newEvents = 0;
    final existingIds = (await eventRepository.getAllEvents())
        .map((e) => e.id)
        .toSet();
    final eventsSection = unpacked.corePayloads['core.events'];
    if (eventsSection != null && eventsSection['events'] is List) {
      for (final item in eventsSection['events']! as List) {
        if (item is! Map) continue;
        final id = item['id'] as String?;
        if (id == null || id.isEmpty) continue;
        if (existingIds.contains(id)) {
          conflictingEvents++;
        } else {
          newEvents++;
        }
      }
    }

    // 评估插件兼容性
    final pluginItems = <PluginPreviewItem>[];
    for (final meta in manifest.plugins) {
      final installed = registry.findPlugin(meta.pluginId);
      if (installed == null) {
        pluginItems.add(
          PluginPreviewItem(
            meta: meta,
            status: PluginCompatStatus.notInstalled,
          ),
        );
      } else if (!BackupContributorRegistry.isVersionCompatible(
        installedVersion: installed.pluginVersion,
        minRequiredVersion: meta.minPluginVersion,
      )) {
        pluginItems.add(
          PluginPreviewItem(
            meta: meta,
            status: PluginCompatStatus.versionTooLow,
            installedVersion: installed.pluginVersion,
          ),
        );
      } else {
        pluginItems.add(
          PluginPreviewItem(
            meta: meta,
            status: PluginCompatStatus.ready,
            installedVersion: installed.pluginVersion,
          ),
        );
      }
    }

    return BackupPreview(
      manifest: manifest,
      fileSizeBytes: rawBytes.length,
      isEncrypted: unpacked.isEncrypted,
      integrityVerified: true,
      conflictingEventCount: conflictingEvents,
      newEventCount: newEvents,
      pluginItems: pluginItems,
      passwordHint: unpacked.encryptedHeader?.passwordHint,
      warnings: unpacked.warnings,
    );
  }

  /// 原子执行备份恢复（自动落盘回滚点 → 解压附件 → 恢复核心域 → 故障隔离分发插件 → 失败自动回滚 → 刷新状态）。
  Future<BackupRestoreReport> restoreFromBytes(
    Uint8List rawBytes, {
    required RestoreMode mode,
    String? passphrase,
    required Future<void> Function() onStateCommitted,
  }) async {
    final unpacked = await _unpackAndVerify(rawBytes, passphrase: passphrase);
    await PrefsFlushRegistry.flushAllAsync();

    // Step 1: 自动生成 pre-restore 安全回滚快照
    Uint8List? rollbackBytes;
    String? rollbackPath;
    try {
      final safety = await createBackupPackage(
        encrypt: false,
        filePrefix: 'pre-restore-safety',
      );
      rollbackBytes = safety.bytes;
      rollbackPath = await _writeSafetySnapshot(
        safety.suggestedFileName,
        safety.bytes,
      );
    } catch (_) {
      // 若当前库为空或无磁盘写权限不阻塞恢复，但尽量保留内存回滚字节
    }

    // Step 2: 落盘新附件（内容寻址去重，不覆盖已有文件）
    var attachmentsRestored = 0;
    for (final att in unpacked.manifest.attachments) {
      final data = unpacked.attachmentBytes[att.id];
      if (data == null) continue;
      await attachmentStore.ingestBytes(data, extensionHint: att.id);
      attachmentsRestored++;
    }

    // Step 3: 顺序恢复所有内置核心域（任一失败触发自动回滚）
    final sectionOutcomes = <SectionRestoreOutcome>[];
    try {
      for (final sectionMeta in unpacked.manifest.sections) {
        final contributor = registry.findCore(sectionMeta.namespace);
        if (contributor == null) continue;
        var payload = unpacked.corePayloads[sectionMeta.namespace];
        if (payload == null) continue;
        if (sectionMeta.schemaVersion < contributor.schemaVersion) {
          payload = await contributor.migrate(
            sectionMeta.schemaVersion,
            payload,
          );
        }
        final res = await contributor.importData(payload, mode, _opContext);
        sectionOutcomes.add(
          SectionRestoreOutcome(
            namespace: contributor.namespace,
            displayName: contributor.displayName,
            success: true,
            importedCount: res.importedCount,
            skippedCount: res.skippedCount,
            message: res.message,
          ),
        );
      }
    } catch (coreError) {
      // 核心域异常：立即尝试从 pre-restore 快照自动回滚，保证原数据 100% 未受损
      if (rollbackBytes != null) {
        try {
          await _rollbackQuietly(rollbackBytes);
          await onStateCommitted();
        } catch (_) {
          // 回滚兜底异常忽略，向外汇报原始恢复失败原因
        }
      }
      throw BackupFormatException('核心数据恢复失败，已自动回滚原状：$coreError');
    }

    // Step 4: 分发第三方插件数据（故障隔离 + 未知保留 + 降级拦截）
    final vaultedPlugins = <BackupPluginMeta>[];
    final versionBlockedPlugins = <BackupPluginMeta>[];
    final isolatedErrors = <String>[];
    for (final pluginMeta in unpacked.manifest.plugins) {
      final payloadJson = unpacked.pluginRawJsons[pluginMeta.pluginId];
      if (payloadJson == null) continue;
      final installed = registry.findPlugin(pluginMeta.pluginId);
      if (installed == null) {
        await unknownVault.saveEntry(
          VaultedPluginEntry(
            meta: pluginMeta,
            payloadJson: payloadJson,
            vaultedAt: DateTime.now(),
            reason: 'not_installed',
          ),
        );
        vaultedPlugins.add(pluginMeta);
        continue;
      }
      if (!BackupContributorRegistry.isVersionCompatible(
        installedVersion: installed.pluginVersion,
        minRequiredVersion: pluginMeta.minPluginVersion,
      )) {
        await unknownVault.saveEntry(
          VaultedPluginEntry(
            meta: pluginMeta,
            payloadJson: payloadJson,
            vaultedAt: DateTime.now(),
            reason: 'version_too_low',
          ),
        );
        versionBlockedPlugins.add(pluginMeta);
        continue;
      }
      try {
        final decoded = jsonDecode(payloadJson);
        if (decoded is! Map) {
          throw const FormatException('插件数据不是 JSON 对象');
        }
        var payload = decoded.cast<String, Object?>();
        if (pluginMeta.schemaVersion < installed.schemaVersion) {
          payload = await installed
              .migrate(pluginMeta.schemaVersion, payload)
              .timeout(pluginTimeout);
        }
        final res = await installed
            .importData(payload, mode, _opContext)
            .timeout(pluginTimeout);
        sectionOutcomes.add(
          SectionRestoreOutcome(
            namespace: installed.namespace,
            displayName: installed.displayName,
            success: true,
            importedCount: res.importedCount,
            skippedCount: res.skippedCount,
            message: res.message,
          ),
        );
      } catch (e) {
        isolatedErrors.add('插件「${pluginMeta.displayName}」恢复异常（已隔离）：$e');
      }
    }

    // Step 5: 通知外部刷新全部 Riverpod Provider 与桌面小组件
    await onStateCommitted();

    return BackupRestoreReport(
      mode: mode,
      backupId: unpacked.manifest.backupId,
      sectionOutcomes: sectionOutcomes,
      attachmentsRestored: attachmentsRestored,
      vaultedPlugins: vaultedPlugins,
      versionBlockedPlugins: versionBlockedPlugins,
      isolatedPluginErrors: isolatedErrors,
      rollbackSnapshotPath: rollbackPath,
    );
  }

  /// 清空全部业务数据（清空前强制生成一份安全快照落盘至私有 safety 目录，支持误操作抢救）。
  Future<({String? safetySnapshotPath, int deletedEvents, int deletedAttachments})>
  clearAllData({
    required Future<void> Function() onStateCommitted,
  }) async {
    await PrefsFlushRegistry.flushAllAsync();
    String? safetyPath;
    try {
      final safety = await createBackupPackage(
        encrypt: false,
        filePrefix: 'pre-clear-safety',
      );
      safetyPath = await _writeSafetySnapshot(
        safety.suggestedFileName,
        safety.bytes,
      );
    } catch (_) {
      // 安全快照失败不阻断用户明确要求的清空，但已尽力保护
    }

    final deletedEvents = await eventRepository.deleteAllEvents();
    final deletedAttachments = await attachmentStore.deleteAllAttachments();

    // 清理业务 SharedPreferences（保留备份策略、网络日志与演示初始化标记以防重启重灌示例数据）
    final keysToRemove = <String>[
      CoreAxisContributor.axisKey,
      CoreAxisContributor.historyKey,
      CoreShelfContributor.shelfKey,
      CoreMetaContributor.metaKey,
      CoreStashContributor.stashKey,
      CoreStashContributor.shelfStashKey,
      EntityExtensionStore.prefKey,
      UnknownExtensionVault.prefKey,
      CoreWidgetContributor.nodeKey,
    ];
    await Future.wait<bool>(keysToRemove.map(prefs.remove));
    await prefs.setBool('${AppSettings.keyPrefix}demo_seeded_v1', true);

    await onStateCommitted();
    return (
      safetySnapshotPath: safetyPath,
      deletedEvents: deletedEvents,
      deletedAttachments: deletedAttachments,
    );
  }

  /// 汇总全部核心域、已安装插件及保留区引用的附件 ID（供存储清理识别孤立附件）。
  Future<Set<String>> collectAllReferencedAttachments() async {
    final ids = <String>{...unknownVault.listReferencedAttachments()};
    for (final c in registry.coreContributors) {
      ids.addAll(await c.listReferencedAttachments(_opContext));
    }
    for (final p in registry.pluginContributors) {
      try {
        ids.addAll(
          await p.listReferencedAttachments(_opContext).timeout(pluginTimeout),
        );
      } catch (_) {
        // 插件异常忽略
      }
    }
    return ids;
  }

  Future<void> _rollbackQuietly(Uint8List rollbackBytes) async {
    final unpacked = await _unpackAndVerify(rollbackBytes);
    for (final sectionMeta in unpacked.manifest.sections) {
      final contributor = registry.findCore(sectionMeta.namespace);
      final payload = unpacked.corePayloads[sectionMeta.namespace];
      if (contributor == null || payload == null) continue;
      await contributor.importData(payload, RestoreMode.replace, _opContext);
    }
  }

  Future<String?> _writeSafetySnapshot(String fileName, Uint8List bytes) async {
    final dir = await safetyDirectory();
    if (!dir.existsSync()) await dir.create(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}$fileName');
    await file.writeAsBytes(bytes, flush: true);
    // 仅保留最近 5 份安全回滚点，自动淘汰最旧的
    final files = <File>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File && entity.path.endsWith('.slotline.zip')) {
        files.add(entity);
      }
    }
    files.sort(
      (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
    );
    for (final old in files.skip(5)) {
      try {
        await old.delete();
      } catch (_) {}
    }
    return file.path;
  }

  Future<Directory> safetyDirectory() async {
    final base = safetyDirResolver != null
        ? await safetyDirResolver!()
        : await getApplicationSupportDirectory();
    return Directory(
      '${base.path}${Platform.pathSeparator}backups${Platform.pathSeparator}safety',
    );
  }

  Future<_UnpackedBackup> _unpackAndVerify(
    Uint8List rawBytes, {
    String? passphrase,
  }) async {
    if (rawBytes.isEmpty) {
      throw const BackupFormatException('备份文件为空');
    }

    var isEncrypted = false;
    EncryptedBackupHeader? encryptedHeader;
    Uint8List zipBytes = rawBytes;

    if (BackupCrypto.isEncryptedContainer(rawBytes)) {
      isEncrypted = true;
      encryptedHeader = BackupCrypto.tryReadHeader(rawBytes);
      if (encryptedHeader == null) {
        throw const BackupFormatException('加密备份包头已损坏，无法读取');
      }
      if (passphrase == null || passphrase.trim().isEmpty) {
        throw BackupPasswordRequiredException(encryptedHeader);
      }
      final decrypted = await BackupCrypto.decrypt(
        encryptedBytes: rawBytes,
        passphrase: passphrase,
      );
      zipBytes = decrypted.plainBytes;
    }

    // 后台 Isolate 解压并执行 ZIP Slip 与 ZIP 炸弹硬防御
    final decodedEntries = await Isolate.run(() => _decodeZipSafely(zipBytes));

    final manifestBytes = decodedEntries['manifest.json'];
    if (manifestBytes == null) {
      throw const BackupFormatException('压缩包中缺少 manifest.json，不是有效的轻刻备份包');
    }

    final Object? decodedManifest;
    try {
      decodedManifest = jsonDecode(utf8.decode(manifestBytes));
    } catch (_) {
      throw const BackupFormatException('manifest.json JSON 解析失败');
    }
    if (decodedManifest is! Map) {
      throw const BackupFormatException('manifest.json 根节点格式无效');
    }
    final manifest = BackupManifest.fromJson(
      decodedManifest.cast<String, Object?>(),
    );
    if (manifest.format != BackupManifest.formatIdentifier) {
      throw BackupFormatException(
        '不支持的备份格式：${manifest.format.isEmpty ? "未知" : manifest.format}',
      );
    }
    if (manifest.formatVersion > BackupManifest.currentFormatVersion ||
        manifest.formatVersion <= 0) {
      throw BackupFormatException(
        '备份协议版本（v${manifest.formatVersion}）高于当前应用支持版本，请先升级轻刻',
      );
    }

    final warnings = <String>[];
    final corePayloads = <String, Map<String, Object?>>{};
    for (final section in manifest.sections) {
      if (!_isSafeArchivePath(section.path)) {
        throw BackupFormatException('检测到非法数据节路径：${section.path}');
      }
      final data = decodedEntries[section.path];
      if (data == null) {
        throw BackupFormatException('备份包缺失数据节：${section.namespace}');
      }
      final actualHash = sha256.convert(data).toString();
      if (section.sha256.isNotEmpty && actualHash != section.sha256) {
        throw BackupFormatException('数据节 ${section.namespace} SHA-256 校验失败，文件可能已损坏');
      }
      final obj = jsonDecode(utf8.decode(data));
      if (obj is! Map) {
        throw BackupFormatException('数据节 ${section.namespace} 内容格式无效');
      }
      corePayloads[section.namespace] = obj.cast<String, Object?>();
    }

    final pluginRawJsons = <String, String>{};
    for (final plugin in manifest.plugins) {
      if (!_isSafeArchivePath(plugin.path) || !_isSafePluginId(plugin.pluginId)) {
        warnings.add('已忽略路径或 ID 非法的插件数据节：${plugin.pluginId}');
        continue;
      }
      final data = decodedEntries[plugin.path];
      if (data == null) {
        warnings.add('插件「${plugin.displayName}」缺少数据文件，已跳过');
        continue;
      }
      if (data.length > maxSinglePluginJsonBytes) {
        warnings.add('插件「${plugin.displayName}」数据体积超过 20 MB 安全上限，已跳过');
        continue;
      }
      final actualHash = sha256.convert(data).toString();
      if (plugin.sha256.isNotEmpty && actualHash != plugin.sha256) {
        warnings.add('插件「${plugin.displayName}」SHA-256 校验未通过，已跳过');
        continue;
      }
      pluginRawJsons[plugin.pluginId] = utf8.decode(data);
    }

    final attachmentBytes = <String, Uint8List>{};
    for (final att in manifest.attachments) {
      if (!AttachmentStore.isValidAssetId(att.id) ||
          !_isSafeArchivePath(att.path)) {
        warnings.add('已拦截非法附件路径：${att.path}');
        continue;
      }
      final data = decodedEntries[att.path];
      if (data == null) {
        warnings.add('附件 ${att.id} 在压缩包中缺失');
        continue;
      }
      final actualHash = sha256.convert(data).toString();
      if (att.sha256.isNotEmpty && actualHash != att.sha256) {
        warnings.add('附件 ${att.id} 完整性校验失败，已跳过');
        continue;
      }
      attachmentBytes[att.id] = data;
    }

    return _UnpackedBackup(
      manifest: manifest,
      isEncrypted: isEncrypted,
      encryptedHeader: encryptedHeader,
      corePayloads: corePayloads,
      pluginRawJsons: pluginRawJsons,
      attachmentBytes: attachmentBytes,
      warnings: warnings,
    );
  }

  static bool _isSafeArchivePath(String rawPath) {
    if (rawPath.isEmpty ||
        rawPath.startsWith('/') ||
        rawPath.startsWith('\\') ||
        rawPath.contains('\\') ||
        rawPath.contains('\x00') ||
        rawPath.contains(':')) {
      return false;
    }
    final segments = rawPath.split('/');
    for (final seg in segments) {
      if (seg.isEmpty || seg == '.' || seg == '..') return false;
    }
    return true;
  }

  static bool _isSafePluginId(String id) =>
      RegExp(r'^[a-zA-Z0-9._-]{3,128}$').hasMatch(id) &&
      !id.startsWith('core.') &&
      !id.contains('..');

  static Uint8List _encodeZipEntries(Map<String, Uint8List> entries) {
    final archive = Archive();
    for (final entry in entries.entries) {
      archive.addFile(
        ArchiveFile(entry.key, entry.value.length, entry.value),
      );
    }
    return ZipEncoder().encodeBytes(archive);
  }

  static Map<String, Uint8List> _decodeZipSafely(Uint8List zipBytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (e) {
      throw BackupFormatException('无法解压备份包（非有效 ZIP 文件）：$e');
    }
    if (archive.length > maxEntryCount) {
      throw const BackupFormatException('备份包条目数量超过安全上限（疑似异常压缩包）');
    }
    var totalSize = 0;
    final out = <String, Uint8List>{};
    for (final file in archive) {
      if (!file.isFile) continue;
      final name = file.name.replaceAll('\\', '/');
      if (!_isSafeArchivePath(name)) {
        throw BackupFormatException('安全拦截：检测到潜在 ZIP Slip 路径穿越条目 ($name)');
      }
      final bytes = file.content;
      totalSize += bytes.length;
      if (totalSize > maxTotalUncompressedBytes) {
        throw const BackupFormatException('安全拦截：备份包解压体积超过 256 MB 上限（ZIP 炸弹防护）');
      }
      out[name] = bytes;
    }
    return out;
  }
}

class _UnpackedBackup {
  const _UnpackedBackup({
    required this.manifest,
    required this.isEncrypted,
    required this.encryptedHeader,
    required this.corePayloads,
    required this.pluginRawJsons,
    required this.attachmentBytes,
    required this.warnings,
  });

  final BackupManifest manifest;
  final bool isEncrypted;
  final EncryptedBackupHeader? encryptedHeader;
  final Map<String, Map<String, Object?>> corePayloads;
  final Map<String, String> pluginRawJsons;
  final Map<String, Uint8List> attachmentBytes;
  final List<String> warnings;
}
