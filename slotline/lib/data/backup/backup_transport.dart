import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../../core/constants/app_version.dart';
import '../../core/utils/backup_platform_bridge.dart';
import 'backup_crypto.dart';
import 'backup_models.dart';
import 'network_activity_log.dart';

/// 备份存储与网盘传输扩展契约（BackupTransport，§4.2）：
/// - 本地私有目录、Android SAF 外部目录、内置 WebDAV 及未来插件市场网盘插件均实现同一接口；
/// - 加密由 `BackupEngine` 在传输前统一完成，第三方网盘插件仅传输密文流，天然零信任。
abstract class BackupTransport {
  String get transportId;

  String get displayName;

  bool get requiresNetwork;

  bool get supportsEncryption => true;

  /// 测试目标目录或网盘连接可用性，返回简洁状态消息；失败抛出可读异常。
  Future<String> testConnection();

  /// 列出该存储通道上的历史备份快照（按时间降序）。
  Future<List<BackupSnapshotEntry>> listSnapshots();

  /// 上传或写入一份备份文件。
  Future<BackupSnapshotEntry> uploadBytes({
    required String fileName,
    required Uint8List bytes,
    required bool isAuto,
  });

  /// 下载或读取指定快照的原始字节流。
  Future<Uint8List> downloadSnapshot(BackupSnapshotEntry entry);

  /// 删除指定快照。
  Future<bool> deleteSnapshot(BackupSnapshotEntry entry);

  /// 按保留份数淘汰最旧的自动轮转快照（绝不误删用户手动创建的备份）。
  Future<int> pruneAutoSnapshots(int retainCount);
}

/// 备份传输通道注册表（内置 WebDAV + 未来插件市场云盘扩展）。
class BackupTransportRegistry {
  final Map<String, BackupTransport> _transports = <String, BackupTransport>{};

  void register(BackupTransport transport) {
    _transports[transport.transportId] = transport;
  }

  void unregister(String transportId) => _transports.remove(transportId);

  List<BackupTransport> get all =>
      List<BackupTransport>.unmodifiable(_transports.values);

  List<BackupTransport> get cloudTransports =>
      _transports.values.where((t) => t.requiresNetwork).toList(growable: false);

  BackupTransport? find(String transportId) => _transports[transportId];
}

/// 1. 应用私有目录本地备份通道（零配置、零权限，区分 `auto/` 自动轮转与 `manual/` 手动备份）。
class PrivateLocalBackupTransport extends BackupTransport {
  PrivateLocalBackupTransport({
    Future<Directory> Function()? baseDirResolver,
  }) : _baseDirResolver = baseDirResolver ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _baseDirResolver;

  @override
  String get transportId => 'builtin.local_private';

  @override
  String get displayName => '应用私有目录';

  @override
  bool get requiresNetwork => false;

  Future<Directory> rootDir() async {
    final base = await _baseDirResolver();
    final dir = Directory('${base.path}${Platform.pathSeparator}backups');
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> _subDir(String name) async {
    final root = await rootDir();
    final dir = Directory('${root.path}${Platform.pathSeparator}$name');
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  @override
  Future<String> testConnection() async {
    final dir = await rootDir();
    return '应用私有目录可用：${dir.path}';
  }

  @override
  Future<List<BackupSnapshotEntry>> listSnapshots() async {
    final entries = <BackupSnapshotEntry>[];
    for (final pair in const <(String, bool)>[
      ('manual', false),
      ('auto', true),
      ('safety', true),
    ]) {
      final dir = await _subDir(pair.$1);
      if (!dir.existsSync()) continue;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (!_isBackupFileName(name)) continue;
        final stat = await entity.stat();
        final isEnc = name.endsWith('.slbak.enc');
        String? deviceLabel;
        String? hint;
        if (isEnc) {
          final header = await _peekEncryptedHeaderFromFile(entity);
          deviceLabel = header?.deviceLabel;
          hint = header?.passwordHint;
        }
        entries.add(
          BackupSnapshotEntry(
            id: entity.path,
            name: name,
            sizeBytes: stat.size,
            createdAt: stat.modified,
            isEncrypted: isEnc,
            isAuto: pair.$2,
            source: BackupSnapshotSource.privateLocal,
            deviceLabel: deviceLabel,
            passwordHint: hint,
            localPath: entity.path,
          ),
        );
      }
    }
    entries.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return entries;
  }

  @override
  Future<BackupSnapshotEntry> uploadBytes({
    required String fileName,
    required Uint8List bytes,
    required bool isAuto,
  }) async {
    final dir = await _subDir(isAuto ? 'auto' : 'manual');
    final file = File('${dir.path}${Platform.pathSeparator}$fileName');
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(file.path);
    final stat = await file.stat();
    final isEnc = fileName.endsWith('.slbak.enc');
    final header = isEnc ? BackupCrypto.tryReadHeader(bytes) : null;
    return BackupSnapshotEntry(
      id: file.path,
      name: fileName,
      sizeBytes: stat.size,
      createdAt: stat.modified,
      isEncrypted: isEnc,
      isAuto: isAuto,
      source: BackupSnapshotSource.privateLocal,
      deviceLabel: header?.deviceLabel,
      passwordHint: header?.passwordHint,
      localPath: file.path,
    );
  }

  @override
  Future<Uint8List> downloadSnapshot(BackupSnapshotEntry entry) async {
    final path = entry.localPath;
    if (path == null || path.isEmpty) {
      throw StateError('本地快照路径缺失');
    }
    final file = File(path);
    if (!file.existsSync()) {
      throw StateError('本地备份文件不存在或已被移除');
    }
    return file.readAsBytes();
  }

  @override
  Future<bool> deleteSnapshot(BackupSnapshotEntry entry) async {
    final path = entry.localPath;
    if (path == null || path.isEmpty) return false;
    final file = File(path);
    if (!file.existsSync()) return false;
    await file.delete();
    return true;
  }

  @override
  Future<int> pruneAutoSnapshots(int retainCount) async {
    final safeRetain = retainCount.clamp(1, 100);
    final dir = await _subDir('auto');
    if (!dir.existsSync()) return 0;
    final files = <File>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File && _isBackupFileName(entity.uri.pathSegments.last)) {
        files.add(entity);
      }
    }
    files.sort(
      (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
    );
    var deleted = 0;
    for (final old in files.skip(safeRetain)) {
      try {
        await old.delete();
        deleted++;
      } catch (_) {}
    }
    return deleted;
  }

  /// 统计全部私有本地备份占用的文件数与总字节数。
  Future<({int fileCount, int totalBytes})> measureUsage() async {
    final snapshots = await listSnapshots();
    var bytes = 0;
    for (final s in snapshots) {
      bytes += s.sizeBytes;
    }
    return (fileCount: snapshots.length, totalBytes: bytes);
  }

  static Future<EncryptedBackupHeader?> _peekEncryptedHeaderFromFile(
    File file,
  ) async {
    try {
      final raf = await file.open();
      try {
        final len = await raf.length();
        final readLen = len < 8192 ? len : 8192;
        final buf = await raf.read(readLen);
        return BackupCrypto.tryReadHeader(buf);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return null;
    }
  }
}

/// 2. Android SAF 授权目录备份通道（零存储危险权限，卸载重装后备份仍保留在外部文件夹）。
class SafFolderBackupTransport extends BackupTransport {
  SafFolderBackupTransport({
    required this.bridge,
    required this.treeUri,
    required this.displayNameLabel,
  });

  final BackupPlatformBridge bridge;
  final String treeUri;
  final String displayNameLabel;

  @override
  String get transportId => 'builtin.local_saf';

  @override
  String get displayName => '外部目录 ($displayNameLabel)';

  @override
  bool get requiresNetwork => false;

  @override
  Future<String> testConnection() async {
    final docs = await bridge.listSafTree(treeUri);
    return '已连接授权目录「$displayNameLabel」（当前 ${docs.length} 个文件）';
  }

  @override
  Future<List<BackupSnapshotEntry>> listSnapshots() async {
    final docs = await bridge.listSafTree(treeUri);
    final out = <BackupSnapshotEntry>[];
    for (final d in docs) {
      if (!_isBackupFileName(d.name)) continue;
      out.add(
        BackupSnapshotEntry(
          id: d.documentUri,
          name: d.name,
          sizeBytes: d.size,
          createdAt: d.lastModified,
          isEncrypted: d.name.endsWith('.slbak.enc'),
          isAuto: _isAutoBackupFileName(d.name),
          source: BackupSnapshotSource.safFolder,
          documentUri: d.documentUri,
        ),
      );
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  @override
  Future<BackupSnapshotEntry> uploadBytes({
    required String fileName,
    required Uint8List bytes,
    required bool isAuto,
  }) async {
    final tmpDir = await getTemporaryDirectory();
    final tmpFile = File(
      '${tmpDir.path}${Platform.pathSeparator}saf_stage_$fileName',
    );
    await tmpFile.writeAsBytes(bytes, flush: true);
    try {
      final written = await bridge.safWriteFile(
        treeUri: treeUri,
        fileName: fileName,
        mimeType: fileName.endsWith('.slbak.enc')
            ? 'application/octet-stream'
            : 'application/zip',
        sourceFilePath: tmpFile.path,
      );
      return BackupSnapshotEntry(
        id: written.documentUri,
        name: written.name,
        sizeBytes: written.size,
        createdAt: DateTime.now(),
        isEncrypted: written.name.endsWith('.slbak.enc'),
        isAuto: isAuto,
        source: BackupSnapshotSource.safFolder,
        documentUri: written.documentUri,
      );
    } finally {
      if (tmpFile.existsSync()) {
        try {
          await tmpFile.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Future<Uint8List> downloadSnapshot(BackupSnapshotEntry entry) async {
    final docUri = entry.documentUri;
    if (docUri == null || docUri.isEmpty) {
      throw StateError('SAF 文档 URI 缺失');
    }
    final tmpDir = await getTemporaryDirectory();
    final tmpFile = File(
      '${tmpDir.path}${Platform.pathSeparator}saf_dl_${DateTime.now().microsecondsSinceEpoch}.bin',
    );
    try {
      await bridge.safReadFile(
        documentUri: docUri,
        targetFilePath: tmpFile.path,
      );
      return await tmpFile.readAsBytes();
    } finally {
      if (tmpFile.existsSync()) {
        try {
          await tmpFile.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Future<bool> deleteSnapshot(BackupSnapshotEntry entry) async {
    final docUri = entry.documentUri;
    if (docUri == null || docUri.isEmpty) return false;
    return bridge.safDeleteFile(docUri);
  }

  @override
  Future<int> pruneAutoSnapshots(int retainCount) async {
    final safeRetain = retainCount.clamp(1, 100);
    final all = await listSnapshots();
    final autos = all.where((e) => e.isAuto).toList(growable: false);
    var deleted = 0;
    for (final old in autos.skip(safeRetain)) {
      if (await deleteSnapshot(old)) deleted++;
    }
    return deleted;
  }
}

/// 3. 内置标准 WebDAV (RFC 4918) 网盘备份传输通道：
/// - 兼容坚果云、Nextcloud、OwnCloud、群晖/威联通 NAS、Alist 等主流 WebDAV 服务；
/// - 强制 HTTPS（仅当用户显式开启局域网例外且主机为私网地址时允许 HTTP）；
/// - 每次请求全量写入应用内只读 [NetworkActivityLog]，绝不记录密码与明文日程。
class WebDavBackupTransport extends BackupTransport {
  WebDavBackupTransport({
    required this.settings,
    required this.passwordProvider,
    required this.activityLog,
  });

  final CloudBackupSettings settings;
  final Future<String?> Function() passwordProvider;
  final NetworkActivityLog activityLog;

  static const Duration _timeout = Duration(seconds: 25);

  @override
  String get transportId => 'builtin.webdav';

  @override
  String get displayName => 'WebDAV 网盘';

  @override
  bool get requiresNetwork => true;

  Uri _validatedBaseUri() {
    final raw = settings.serverUrl.trim();
    if (raw.isEmpty) {
      throw StateError('请先填写 WebDAV 服务器地址');
    }
    final parsed = Uri.tryParse(raw);
    if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
      throw StateError('WebDAV 服务器地址格式无效，请以 https:// 开头');
    }
    final scheme = parsed.scheme.toLowerCase();
    if (scheme == 'https') return parsed;
    if (scheme == 'http') {
      if (!settings.allowInsecureLanHttp) {
        throw StateError('默认强制 HTTPS 加密传输；若为局域网自建 NAS，请先勾选「允许局域网 HTTP」');
      }
      if (!_isPrivateLanHost(parsed.host)) {
        throw StateError('安全限制：仅允许对局域网内网地址或 .local 主机使用明文 HTTP');
      }
      return parsed;
    }
    throw StateError('不支持的协议：$scheme（仅支持 HTTPS）');
  }

  static bool _isPrivateLanHost(String host) {
    final h = host.toLowerCase().trim();
    if (h == 'localhost' || h == '127.0.0.1' || h == '::1' || h.endsWith('.local') || h.endsWith('.lan')) {
      return true;
    }
    if (h.startsWith('10.') || h.startsWith('192.168.')) return true;
    final m = RegExp(r'^172\.(\d+)\.').firstMatch(h);
    if (m != null) {
      final second = int.tryParse(m.group(1)!) ?? 0;
      if (second >= 16 && second <= 31) return true;
    }
    return false;
  }

  Uri _resolveFolderUri() {
    final base = _validatedBaseUri();
    final basePath = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    var remote = settings.remotePath.trim();
    if (remote.isEmpty) remote = '/SlotLineBackups';
    if (!remote.startsWith('/')) remote = '/$remote';
    if (!remote.endsWith('/')) remote = '$remote/';
    final fullPath = '$basePath$remote'.replaceAll(RegExp(r'/{2,}'), '/');
    return base.replace(path: fullPath);
  }

  Uri _resolveFileUri(String fileName) {
    final folder = _resolveFolderUri();
    final encodedName = Uri.encodeComponent(fileName);
    return folder.replace(path: '${folder.path}$encodedName');
  }

  Future<({int statusCode, Uint8List body, HttpHeaders? headers})> _send({
    required String method,
    required Uri uri,
    Map<String, String> headers = const <String, String>{},
    Uint8List? bodyBytes,
  }) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    final reqLen = bodyBytes?.length ?? 0;
    try {
      final request = await client.openUrl(method, uri).timeout(_timeout);
      final user = settings.username.trim();
      final pass = (await passwordProvider()) ?? '';
      if (user.isNotEmpty || pass.isNotEmpty) {
        final token = base64Encode(utf8.encode('$user:$pass'));
        request.headers.set(HttpHeaders.authorizationHeader, 'Basic $token');
      }
      request.headers.set(
        HttpHeaders.userAgentHeader,
        AppVersion.webDavUserAgent,
      );
      for (final h in headers.entries) {
        request.headers.set(h.key, h.value);
      }
      if (bodyBytes != null) {
        request.contentLength = bodyBytes.length;
        request.add(bodyBytes);
      }
      final response = await request.close().timeout(_timeout);
      final chunks = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(_timeout)) {
        chunks.add(chunk);
      }
      final respBytes = chunks.takeBytes();
      final ok = response.statusCode >= 200 && response.statusCode < 400;
      await activityLog.record(
        NetworkActivityRecord(
          timestamp: DateTime.now(),
          method: method,
          host: uri.host,
          path: uri.path,
          statusCode: response.statusCode,
          requestBytes: reqLen,
          responseBytes: respBytes.length,
          success: ok,
          errorSummary: ok ? null : 'HTTP ${response.statusCode}',
        ),
      );
      return (
        statusCode: response.statusCode,
        body: respBytes,
        headers: response.headers,
      );
    } catch (e) {
      await activityLog.record(
        NetworkActivityRecord(
          timestamp: DateTime.now(),
          method: method,
          host: uri.host,
          path: uri.path,
          statusCode: 0,
          requestBytes: reqLen,
          responseBytes: 0,
          success: false,
          errorSummary: '$e',
        ),
      );
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _ensureRemoteDirectory() async {
    final base = _validatedBaseUri();
    final folder = _resolveFolderUri();
    final probe = await _send(
      method: 'PROPFIND',
      uri: folder,
      headers: const <String, String>{'Depth': '0'},
    );
    if (probe.statusCode == 200 || probe.statusCode == 207) return;
    if (probe.statusCode == 401 || probe.statusCode == 403) {
      throw StateError('WebDAV 鉴权失败（HTTP ${probe.statusCode}），请检查账号或应用专用密码');
    }

    // 逐级创建目标备份目录（兼容坚果云、Nextcloud 与 NAS）
    final baseSegments = base.path
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList();
    final targetSegments = folder.path
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList();
    var currentPath = baseSegments.isEmpty ? '' : '/${baseSegments.join('/')}';
    for (int i = baseSegments.length; i < targetSegments.length; i++) {
      currentPath = '$currentPath/${targetSegments[i]}';
      final mkRes = await _send(
        method: 'MKCOL',
        uri: base.replace(path: '$currentPath/'),
      );
      if (mkRes.statusCode != 201 &&
          mkRes.statusCode != 200 &&
          mkRes.statusCode != 405 &&
          mkRes.statusCode != 301 &&
          mkRes.statusCode != 409) {
        throw StateError('创建远端目录失败（HTTP ${mkRes.statusCode}）');
      }
    }
  }

  @override
  Future<String> testConnection() async {
    await _ensureRemoteDirectory();
    final list = await listSnapshots();
    return '连接成功，远端目录已就绪（现有 ${list.length} 份备份）';
  }

  @override
  Future<List<BackupSnapshotEntry>> listSnapshots() async {
    final folder = _resolveFolderUri();
    final res = await _send(
      method: 'PROPFIND',
      uri: folder,
      headers: const <String, String>{
        'Depth': '1',
        'Content-Type': 'application/xml; charset=utf-8',
      },
      bodyBytes: Uint8List.fromList(
        utf8.encode(
          '<?xml version="1.0" encoding="utf-8"?>'
          '<d:propfind xmlns:d="DAV:">'
          '<d:prop><d:getcontentlength/><d:getlastmodified/><d:resourcetype/></d:prop>'
          '</d:propfind>',
        ),
      ),
    );
    if (res.statusCode == 404) return const <BackupSnapshotEntry>[];
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw StateError('WebDAV 鉴权失败（HTTP ${res.statusCode}），请检查账号或密码');
    }
    if (res.statusCode != 207 && res.statusCode != 200) {
      throw StateError('获取远端备份列表失败（HTTP ${res.statusCode}）');
    }

    final xml = utf8.decode(res.body, allowMalformed: true);
    final entries = _parsePropfindXml(xml, folder);
    entries.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return entries;
  }

  @override
  Future<BackupSnapshotEntry> uploadBytes({
    required String fileName,
    required Uint8List bytes,
    required bool isAuto,
  }) async {
    await _ensureRemoteDirectory();
    final fileUri = _resolveFileUri(fileName);
    final res = await _send(
      method: 'PUT',
      uri: fileUri,
      headers: <String, String>{
        'Content-Type': fileName.endsWith('.slbak.enc')
            ? 'application/octet-stream'
            : 'application/zip',
      },
      bodyBytes: bytes,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('上传网盘备份失败（HTTP ${res.statusCode}）');
    }
    final isEnc = fileName.endsWith('.slbak.enc');
    final header = isEnc ? BackupCrypto.tryReadHeader(bytes) : null;
    return BackupSnapshotEntry(
      id: fileUri.toString(),
      name: fileName,
      sizeBytes: bytes.length,
      createdAt: DateTime.now(),
      isEncrypted: isEnc,
      isAuto: isAuto,
      source: BackupSnapshotSource.webDav,
      deviceLabel: header?.deviceLabel,
      passwordHint: header?.passwordHint,
      remoteHref: fileUri.toString(),
    );
  }

  @override
  Future<Uint8List> downloadSnapshot(BackupSnapshotEntry entry) async {
    final uri = (entry.remoteHref != null && entry.remoteHref!.startsWith('http'))
        ? Uri.parse(entry.remoteHref!)
        : _resolveFileUri(entry.name);
    final res = await _send(method: 'GET', uri: uri);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('下载远端备份失败（HTTP ${res.statusCode}）');
    }
    return res.body;
  }

  @override
  Future<bool> deleteSnapshot(BackupSnapshotEntry entry) async {
    final uri = (entry.remoteHref != null && entry.remoteHref!.startsWith('http'))
        ? Uri.parse(entry.remoteHref!)
        : _resolveFileUri(entry.name);
    final res = await _send(method: 'DELETE', uri: uri);
    return res.statusCode >= 200 && res.statusCode < 300 ||
        res.statusCode == 404;
  }

  @override
  Future<int> pruneAutoSnapshots(int retainCount) async {
    final safeRetain = retainCount.clamp(1, 100);
    final all = await listSnapshots();
    final autos = all.where((e) => e.isAuto).toList(growable: false);
    var deleted = 0;
    for (final old in autos.skip(safeRetain)) {
      if (await deleteSnapshot(old)) deleted++;
    }
    return deleted;
  }

  static List<BackupSnapshotEntry> _parsePropfindXml(
    String xml,
    Uri folderUri,
  ) {
    final responseRegex = RegExp(
      r'<(?:\w+:)?response\b[^>]*>(.*?)</(?:\w+:)?response>',
      caseSensitive: false,
      dotAll: true,
    );
    final hrefRegex = RegExp(
      r'<(?:\w+:)?href\b[^>]*>(.*?)</(?:\w+:)?href>',
      caseSensitive: false,
      dotAll: true,
    );
    final lenRegex = RegExp(
      r'<(?:\w+:)?getcontentlength\b[^>]*>(.*?)</(?:\w+:)?getcontentlength>',
      caseSensitive: false,
      dotAll: true,
    );
    final modRegex = RegExp(
      r'<(?:\w+:)?getlastmodified\b[^>]*>(.*?)</(?:\w+:)?getlastmodified>',
      caseSensitive: false,
      dotAll: true,
    );
    final collectionRegex = RegExp(
      r'<(?:\w+:)?collection\b',
      caseSensitive: false,
    );

    final out = <BackupSnapshotEntry>[];
    for (final match in responseRegex.allMatches(xml)) {
      final block = match.group(1) ?? '';
      if (collectionRegex.hasMatch(block)) continue;
      final rawHref = hrefRegex.firstMatch(block)?.group(1)?.trim();
      if (rawHref == null || rawHref.isEmpty) continue;
      final resolved = folderUri.resolve(rawHref);
      final segments = resolved.pathSegments.where((s) => s.isNotEmpty).toList();
      if (segments.isEmpty) continue;
      final fileName = Uri.decodeComponent(segments.last);
      if (!_isBackupFileName(fileName)) continue;

      final sizeStr = lenRegex.firstMatch(block)?.group(1)?.trim() ?? '0';
      final size = int.tryParse(sizeStr) ?? 0;
      final modStr = modRegex.firstMatch(block)?.group(1)?.trim() ?? '';
      final modified = _tryParseHttpDate(modStr) ?? DateTime.now();

      out.add(
        BackupSnapshotEntry(
          id: resolved.toString(),
          name: fileName,
          sizeBytes: size,
          createdAt: modified,
          isEncrypted: fileName.endsWith('.slbak.enc'),
          isAuto: _isAutoBackupFileName(fileName),
          source: BackupSnapshotSource.webDav,
          remoteHref: resolved.toString(),
        ),
      );
    }
    return out;
  }

  static DateTime? _tryParseHttpDate(String raw) {
    if (raw.isEmpty) return null;
    try {
      return HttpDate.parse(raw).toLocal();
    } catch (_) {
      return DateTime.tryParse(raw)?.toLocal();
    }
  }
}

bool _isBackupFileName(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.slotline.zip') || lower.endsWith('.slbak.enc');
}

bool _isAutoBackupFileName(String name) {
  final lower = name.toLowerCase();
  return lower.startsWith('slotline-auto-') ||
      lower.startsWith('slotline-cloud-auto-');
}
