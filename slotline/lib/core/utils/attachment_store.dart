import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// 持久化内容寻址附件库（M1 底座）：
/// - 将图片等本地附件统一持久化到 `<filesDir>/attachments/<sha256>.<ext>`，彻底摆脱易被系统清空的 `cacheDir/picked_images`；
/// - 备份包内统一使用设备无关的 `asset://<sha256>.<ext>` 引用，跨机/跨系统无损还原；
/// - 向后兼容历史 `cacheDir/picked_images` 路径，并在导出或迁移时自动收编至持久库。
class AttachmentStore {
  AttachmentStore({
    Future<Directory> Function()? baseDirResolver,
  }) : _baseDirResolver = baseDirResolver ?? _defaultBaseDir;

  static const String assetScheme = 'asset://';
  static const String attachmentsFolderName = 'attachments';

  final Future<Directory> Function() _baseDirResolver;
  Directory? _cachedDir;

  static Future<Directory> _defaultBaseDir() async {
    // Android 上对应 context.filesDir（与 MainActivity.kt 选图落盘目录完全一致）；
    // 桌面端对应应用支持目录，均属于持久私域，不被清缓存抹除。
    return getApplicationSupportDirectory();
  }

  /// 返回并确保持久化附件目录存在。
  Future<Directory> attachmentsDir() async {
    final cached = _cachedDir;
    if (cached != null && cached.existsSync()) return cached;
    final base = await _baseDirResolver();
    final dir = Directory('${base.path}${Platform.pathSeparator}$attachmentsFolderName');
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    _cachedDir = dir;
    return dir;
  }

  /// 提取合法的小写扩展名（白名单清洗防路径穿越）。
  static String sanitizeExtension(String? rawPathOrExt) {
    if (rawPathOrExt == null || rawPathOrExt.trim().isEmpty) return 'jpg';
    final trimmed = rawPathOrExt.trim().toLowerCase();
    final dotIdx = trimmed.lastIndexOf('.');
    final ext = dotIdx >= 0 ? trimmed.substring(dotIdx + 1) : trimmed;
    final clean = ext.replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (clean.isEmpty || clean.length > 8) return 'bin';
    return clean;
  }

  /// 根据扩展名推断常见 MIME 类型。
  static String guessMimeType(String filename) {
    return switch (sanitizeExtension(filename)) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'heic' || 'heif' => 'image/heic',
      'svg' => 'image/svg+xml',
      'pdf' => 'application/pdf',
      'txt' || 'md' => 'text/plain',
      'json' => 'application/json',
      _ => 'application/octet-stream',
    };
  }

  /// 校验 assetId（`<64位十六进制sha256>.<ext>` 或安全单段文件名）防止路径穿越。
  static bool isValidAssetId(String assetId) {
    if (assetId.isEmpty ||
        assetId.contains('/') ||
        assetId.contains('\\') ||
        assetId.contains('..')) {
      return false;
    }
    return RegExp(r'^[a-zA-Z0-9._-]{1,128}$').hasMatch(assetId);
  }

  /// 将 `asset://<id>` 或持久目录绝对路径提取为 `assetId`；若不是持久库引用则返回 null。
  String? tryExtractAssetId(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith(assetScheme)) {
      final id = trimmed.substring(assetScheme.length);
      return isValidAssetId(id) ? id : null;
    }
    final normalized = trimmed.replaceAll('\\', '/');
    const marker = '/$attachmentsFolderName/';
    final idx = normalized.lastIndexOf(marker);
    if (idx >= 0) {
      final candidate = normalized.substring(idx + marker.length);
      if (isValidAssetId(candidate)) return candidate;
    }
    return null;
  }

  /// 将原始字节按 SHA-256 去重写入持久附件库，返回 `(assetId, file, sha256, bytes)`。
  Future<({String assetId, File file, String sha256Hex, int bytes})>
  ingestBytes(
    Uint8List bytes, {
    String? extensionHint,
  }) async {
    final hash = sha256.convert(bytes).toString();
    final ext = sanitizeExtension(extensionHint);
    final assetId = '$hash.$ext';
    final dir = await attachmentsDir();
    final target = File('${dir.path}${Platform.pathSeparator}$assetId');
    if (!target.existsSync()) {
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
    }
    return (
      assetId: assetId,
      file: target,
      sha256Hex: hash,
      bytes: bytes.length,
    );
  }

  /// 将本地已有文件（包括历史 `cacheDir/picked_images`）收编到持久附件库并返回规范路径与 assetId。
  Future<({String assetId, File file, String sha256Hex, int bytes})?>
  ingestLocalFile(String rawPath) async {
    final file = await resolveExistingFile(rawPath);
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    return ingestBytes(bytes, extensionHint: file.path);
  }

  /// 解析 `asset://<id>` 或绝对路径对应的本机实际文件（若存在）。
  Future<File?> resolveExistingFile(String rawPath) async {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith(assetScheme)) {
      final id = trimmed.substring(assetScheme.length);
      if (!isValidAssetId(id)) return null;
      final dir = await attachmentsDir();
      final candidate = File('${dir.path}${Platform.pathSeparator}$id');
      return candidate.existsSync() ? candidate : null;
    }
    final direct = File(trimmed);
    if (direct.existsSync()) return direct;
    // 兼容跨设备还原后旧路径残影：尝试按文件名在持久目录查找
    final assetId = tryExtractAssetId(trimmed);
    if (assetId != null) {
      final dir = await attachmentsDir();
      final candidate = File('${dir.path}${Platform.pathSeparator}$assetId');
      if (candidate.existsSync()) return candidate;
    }
    return null;
  }

  /// 将 `asset://<id>` 解析为持久库中的本机绝对路径字符串（供 UI `Image.file` 直接展示）。
  Future<String> toLocalDisplayPath(String rawPath) async {
    final trimmed = rawPath.trim();
    if (trimmed.startsWith(assetScheme)) {
      final id = trimmed.substring(assetScheme.length);
      if (isValidAssetId(id)) {
        final dir = await attachmentsDir();
        return '${dir.path}${Platform.pathSeparator}$id';
      }
    }
    return trimmed;
  }

  /// 扫描持久化附件库统计总数量、总字节以及孤立文件（未被任何事项或插件引用）。
  Future<({
    int totalFiles,
    int totalBytes,
    List<File> orphanFiles,
    int orphanBytes,
  })> scanStorage({
    required Set<String> referencedAssetIds,
  }) async {
    final dir = await attachmentsDir();
    if (!dir.existsSync()) {
      return (
        totalFiles: 0,
        totalBytes: 0,
        orphanFiles: const <File>[],
        orphanBytes: 0,
      );
    }
    var totalFiles = 0;
    var totalBytes = 0;
    final orphans = <File>[];
    var orphanBytes = 0;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (name.endsWith('.tmp')) continue;
      final len = await entity.length();
      totalFiles++;
      totalBytes += len;
      if (!referencedAssetIds.contains(name)) {
        orphans.add(entity);
        orphanBytes += len;
      }
    }
    return (
      totalFiles: totalFiles,
      totalBytes: totalBytes,
      orphanFiles: orphans,
      orphanBytes: orphanBytes,
    );
  }

  /// 清理未被引用的孤立附件，返回 `(deletedCount, freedBytes)`。
  Future<({int deletedCount, int freedBytes})> cleanOrphans({
    required Set<String> referencedAssetIds,
  }) async {
    final scan = await scanStorage(referencedAssetIds: referencedAssetIds);
    var deleted = 0;
    var freed = 0;
    for (final file in scan.orphanFiles) {
      try {
        final len = await file.length();
        await file.delete();
        deleted++;
        freed += len;
      } catch (_) {
        // 单个文件删除失败忽略，继续清理其余文件
      }
    }
    return (deletedCount: deleted, freedBytes: freed);
  }

  /// 清空全部持久化附件（供「清空全部数据」调用）。
  Future<int> deleteAllAttachments() async {
    final dir = await attachmentsDir();
    if (!dir.existsSync()) return 0;
    var count = 0;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      try {
        await entity.delete();
        count++;
      } catch (_) {}
    }
    return count;
  }
}
