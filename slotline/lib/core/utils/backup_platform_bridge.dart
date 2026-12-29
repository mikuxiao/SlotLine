import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/backup/backup_models.dart';
import '../constants/app_version.dart';

/// SAF 文件信息条目。
@immutable
class SafDocumentEntry {
  const SafDocumentEntry({
    required this.documentUri,
    required this.name,
    required this.mimeType,
    required this.size,
    required this.lastModified,
  });

  final String documentUri;
  final String name;
  final String mimeType;
  final int size;
  final DateTime lastModified;
}

/// SAF 目录授权句柄。
@immutable
class SafTreeGrant {
  const SafTreeGrant({
    required this.treeUri,
    required this.displayName,
  });

  final String treeUri;
  final String displayName;
}

/// SAF 打开文件结果（通过私有暂存文件传递，无 Binder 1MB 上限）。
@immutable
class PickedDocumentResult {
  const PickedDocumentResult({
    required this.uri,
    required this.displayName,
    required this.tempPath,
    required this.bytes,
  });

  final String uri;
  final String displayName;
  final String tempPath;
  final int bytes;
}

/// SAF 导出保存结果。
@immutable
class SavedDocumentResult {
  const SavedDocumentResult({
    required this.uri,
    required this.displayName,
    required this.bytes,
  });

  final String uri;
  final String displayName;
  final int bytes;
}

/// 设备标识、实际安装版本与本地路径信息。
@immutable
class BackupDeviceInfo {
  const BackupDeviceInfo({
    required this.platform,
    required this.label,
    this.filesDir,
    this.cacheDir,
    this.appVersion,
    this.buildNumber,
  });

  final String platform;
  final String label;
  final String? filesDir;
  final String? cacheDir;
  final String? appVersion;
  final int? buildNumber;

  String? get fullAppVersion {
    final ver = appVersion?.trim() ?? '';
    if (ver.isEmpty) return null;
    if (buildNumber != null && buildNumber! > 0) {
      return '$ver+$buildNumber';
    }
    return ver;
  }

  AppVersionInfo toVersionInfo() {
    final ver = appVersion?.trim() ?? '';
    if (ver.isEmpty) return AppVersion.fallback;
    final build = (buildNumber != null && buildNumber! > 0)
        ? buildNumber!
        : AppVersion.buildNumber;
    return AppVersionInfo(versionName: ver, buildNumber: build);
  }
}

/// 跨平台原生数据管理桥接（Android 走原生 SAF + FileProvider + Android Keystore；
/// 桌面/测试环境自动降级为本机应用私有目录安全兜底，不崩不报错）。
class BackupPlatformBridge {
  BackupPlatformBridge({MethodChannel? channel})
    : _channel = channel ?? defaultChannel;

  static const MethodChannel defaultChannel = MethodChannel(
    'slotline/backup_platform',
  );

  final MethodChannel _channel;
  final Map<String, String> _memorySecureFallback = <String, String>{};

  bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<BackupDeviceInfo> getDeviceInfo() async {
    if (isAndroid) {
      try {
        final raw = await _channel.invokeMapMethod<String, Object?>(
          'getDeviceInfo',
        );
        if (raw != null) {
          return BackupDeviceInfo(
            platform: (raw['platform'] as String?) ?? 'android',
            label: (raw['label'] as String?) ?? 'Android',
            filesDir: raw['filesDir'] as String?,
            cacheDir: raw['cacheDir'] as String?,
            appVersion: raw['appVersion'] as String?,
            buildNumber: (raw['buildNumber'] as num?)?.toInt(),
          );
        }
      } on MissingPluginException {
        // 测试或无宿主环境降级
      } on PlatformException {
        // 降级处理
      }
    }
    return BackupDeviceInfo(
      platform: Platform.operatingSystem,
      label: Platform.localHostname.isNotEmpty
          ? Platform.localHostname
          : Platform.operatingSystem,
      appVersion: AppVersion.versionName,
      buildNumber: AppVersion.buildNumber,
    );
  }

  /// 将本地与网盘定时备份规则同步至 Android 原生 WorkManager（零危险权限、重启自动续期）。
  Future<({bool supported, bool localScheduled, bool cloudScheduled})>
  syncScheduledBackup({
    required LocalBackupSettings local,
    required CloudBackupSettings cloud,
    bool forceReschedule = false,
  }) async {
    if (!isAndroid) {
      return (supported: false, localScheduled: false, cloudScheduled: false);
    }
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'syncScheduledBackup',
        <String, Object?>{
          'local': <String, Object?>{
            'enabled': local.autoSchedule != AutoBackupSchedule.off,
            'schedule': local.autoSchedule.storageKey,
            'hour': local.scheduleHour,
            'minute': local.scheduleMinute,
            'weekday': local.scheduleWeekday,
            'customIntervalMinutes': local.customIntervalMinutes,
            'wifiOnly': false,
            'forceReschedule': forceReschedule,
            'lastRunMs': local.lastAutoBackupAt?.millisecondsSinceEpoch ?? 0,
          },
          'cloud': <String, Object?>{
            'enabled': cloud.isAutoScheduled,
            'schedule': cloud.autoSchedule.storageKey,
            'hour': cloud.scheduleHour,
            'minute': cloud.scheduleMinute,
            'weekday': cloud.scheduleWeekday,
            'customIntervalMinutes': cloud.customIntervalMinutes,
            'wifiOnly': cloud.wifiOnly,
            'forceReschedule': forceReschedule,
            'lastRunMs': cloud.lastAutoBackupAt?.millisecondsSinceEpoch ?? 0,
          },
        },
      );
      return (
        supported: true,
        localScheduled: raw?['localScheduled'] == true,
        cloudScheduled: raw?['cloudScheduled'] == true,
      );
    } on MissingPluginException {
      return (supported: false, localScheduled: false, cloudScheduled: false);
    } on PlatformException {
      return (supported: false, localScheduled: false, cloudScheduled: false);
    }
  }

  /// 检测当前是否处于非计费网络（如 Wi-Fi），供切后台兜底触发网盘定时备份前校验。
  Future<bool> isOnUnmeteredNetwork() async {
    if (!isAndroid) return true;
    try {
      final ok = await _channel.invokeMethod<bool>('isOnUnmeteredNetwork');
      return ok == true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  /// 调用系统「另存为」文档选择器将 [sourceFilePath] 写入用户所选外部位置（零存储权限）。
  /// 返回 `supported: false` 表示当前平台不支持原生 SAF，需要退回本地目录保存或手动路径。
  Future<({bool supported, SavedDocumentResult? saved})> createDocument({
    required String fileName,
    required String mimeType,
    required String sourceFilePath,
  }) async {
    if (!isAndroid) {
      return (supported: false, saved: null);
    }
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'createDocument',
        <String, Object?>{
          'fileName': fileName,
          'mimeType': mimeType,
          'sourceFilePath': sourceFilePath,
        },
      );
      if (raw == null) {
        return (supported: true, saved: null);
      }
      return (
        supported: true,
        saved: SavedDocumentResult(
          uri: (raw['uri'] as String?) ?? '',
          displayName: (raw['displayName'] as String?) ?? fileName,
          bytes: (raw['bytes'] as num?)?.toInt() ?? 0,
        ),
      );
    } on MissingPluginException {
      return (supported: false, saved: null);
    }
  }

  /// 调用系统文档选择器打开备份/导入文件并暂存至私有缓存路径。
  Future<({bool supported, PickedDocumentResult? picked})> openDocument({
    List<String>? mimeTypes,
  }) async {
    if (!isAndroid) {
      return (supported: false, picked: null);
    }
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'openDocument',
        <String, Object?>{
          if (mimeTypes != null && mimeTypes.isNotEmpty) 'mimeTypes': mimeTypes,
        },
      );
      if (raw == null) {
        return (supported: true, picked: null);
      }
      return (
        supported: true,
        picked: PickedDocumentResult(
          uri: (raw['uri'] as String?) ?? '',
          displayName: (raw['displayName'] as String?) ?? 'imported',
          tempPath: (raw['tempPath'] as String?) ?? '',
          bytes: (raw['bytes'] as num?)?.toInt() ?? 0,
        ),
      );
    } on MissingPluginException {
      return (supported: false, picked: null);
    }
  }

  /// 通过 Android FileProvider 调起系统分享面板（零存储权限）。
  Future<bool> shareFile({
    required String sourceFilePath,
    required String fileName,
    required String mimeType,
    String? subject,
  }) async {
    if (!isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'shareFile',
        <String, Object?>{
          'sourceFilePath': sourceFilePath,
          'fileName': fileName,
          'mimeType': mimeType,
          'subject': ?subject,
        },
      );
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 授权持久化外部备份文件夹（SAF `ACTION_OPEN_DOCUMENT_TREE`）。
  Future<({bool supported, SafTreeGrant? grant})> pickSafTree() async {
    if (!isAndroid) return (supported: false, grant: null);
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('pickSafTree');
      if (raw == null) return (supported: true, grant: null);
      final uri = (raw['treeUri'] as String?) ?? '';
      if (uri.isEmpty) return (supported: true, grant: null);
      return (
        supported: true,
        grant: SafTreeGrant(
          treeUri: uri,
          displayName: (raw['displayName'] as String?) ?? '已授权目录',
        ),
      );
    } on MissingPluginException {
      return (supported: false, grant: null);
    }
  }

  Future<void> releaseSafTree(String treeUri) async {
    if (!isAndroid || treeUri.isEmpty) return;
    try {
      await _channel.invokeMethod<bool>(
        'releaseSafTree',
        <String, Object?>{'treeUri': treeUri},
      );
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  Future<List<SafDocumentEntry>> listSafTree(String treeUri) async {
    if (!isAndroid || treeUri.isEmpty) return const <SafDocumentEntry>[];
    final rawList = await _channel.invokeListMethod<Object?>(
      'listSafTree',
      <String, Object?>{'treeUri': treeUri},
    );
    if (rawList == null) return const <SafDocumentEntry>[];
    final out = <SafDocumentEntry>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final map = item.cast<String, Object?>();
      final docUri = (map['documentUri'] as String?) ?? '';
      final name = (map['name'] as String?) ?? '';
      if (docUri.isEmpty || name.isEmpty) continue;
      final modMs = (map['lastModifiedMs'] as num?)?.toInt() ?? 0;
      out.add(
        SafDocumentEntry(
          documentUri: docUri,
          name: name,
          mimeType: (map['mimeType'] as String?) ?? 'application/octet-stream',
          size: (map['size'] as num?)?.toInt() ?? 0,
          lastModified: DateTime.fromMillisecondsSinceEpoch(modMs),
        ),
      );
    }
    return out;
  }

  Future<({String documentUri, String name, int size})> safWriteFile({
    required String treeUri,
    required String fileName,
    required String mimeType,
    required String sourceFilePath,
  }) async {
    final raw = await _channel.invokeMapMethod<String, Object?>(
      'safWriteFile',
      <String, Object?>{
        'treeUri': treeUri,
        'fileName': fileName,
        'mimeType': mimeType,
        'sourceFilePath': sourceFilePath,
      },
    );
    if (raw == null) {
      throw StateError('写入外部目录失败');
    }
    return (
      documentUri: (raw['documentUri'] as String?) ?? '',
      name: (raw['name'] as String?) ?? fileName,
      size: (raw['size'] as num?)?.toInt() ?? 0,
    );
  }

  Future<int> safReadFile({
    required String documentUri,
    required String targetFilePath,
  }) async {
    final bytes = await _channel.invokeMethod<int>(
      'safReadFile',
      <String, Object?>{
        'documentUri': documentUri,
        'targetFilePath': targetFilePath,
      },
    );
    return bytes ?? 0;
  }

  Future<bool> safDeleteFile(String documentUri) async {
    if (!isAndroid || documentUri.isEmpty) return false;
    final deleted = await _channel.invokeMethod<bool>(
      'safDeleteFile',
      <String, Object?>{'documentUri': documentUri},
    );
    return deleted == true;
  }

  /// 硬件级本机安全存储（Android Keystore AES-256-GCM；绝不进入备份包与普通 SharedPreferences）。
  Future<void> secureWrite(String key, String value) async {
    if (isAndroid) {
      try {
        await _channel.invokeMethod<bool>(
          'secureWrite',
          <String, Object?>{'key': key, 'value': value},
        );
        return;
      } on MissingPluginException {
        // 测试环境降级
      }
    }
    _memorySecureFallback[key] = value;
    await _persistDesktopSecureVault();
  }

  Future<String?> secureRead(String key) async {
    if (isAndroid) {
      try {
        return await _channel.invokeMethod<String>(
          'secureRead',
          <String, Object?>{'key': key},
        );
      } on MissingPluginException {
        // 测试环境降级
      }
    }
    if (_memorySecureFallback.containsKey(key)) {
      return _memorySecureFallback[key];
    }
    await _loadDesktopSecureVault();
    return _memorySecureFallback[key];
  }

  Future<void> secureDelete(String key) async {
    if (isAndroid) {
      try {
        await _channel.invokeMethod<bool>(
          'secureDelete',
          <String, Object?>{'key': key},
        );
        return;
      } on MissingPluginException {
        // 测试环境降级
      }
    }
    _memorySecureFallback.remove(key);
    await _persistDesktopSecureVault();
  }

  Future<File?> _desktopVaultFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}${Platform.pathSeparator}.slotline_local_vault.json');
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadDesktopSecureVault() async {
    try {
      final file = await _desktopVaultFile();
      if (file == null || !file.existsSync()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          if (entry.key is String && entry.value is String) {
            _memorySecureFallback[entry.key as String] = entry.value as String;
          }
        }
      }
    } catch (_) {
      // 忽略桌面兜底读取错误
    }
  }

  Future<void> _persistDesktopSecureVault() async {
    try {
      final file = await _desktopVaultFile();
      if (file == null) return;
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(_memorySecureFallback), flush: true);
    } catch (_) {
      // 测试环境无 path_provider 实现时静默降级至内存
    }
  }
}
