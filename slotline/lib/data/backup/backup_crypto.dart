import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

/// `.slbak.enc` 端到端加密封装明文安全头（用于未解密前展示时间、设备、大小与密码提示语，同时作为 GCM AAD 防篡改）。
@immutable
class EncryptedBackupHeader {
  const EncryptedBackupHeader({
    required this.version,
    required this.kdf,
    required this.iterations,
    required this.cipher,
    required this.createdAt,
    required this.deviceLabel,
    required this.plainBytes,
    this.passwordHint = '',
  });

  final int version;
  final String kdf;
  final int iterations;
  final String cipher;
  final DateTime createdAt;
  final String deviceLabel;
  final int plainBytes;
  final String passwordHint;

  Map<String, Object?> toJson() => <String, Object?>{
    'kdf': kdf,
    'iterations': iterations,
    'cipher': cipher,
    'createdAt': createdAt.toIso8601String(),
    'deviceLabel': deviceLabel,
    'plainBytes': plainBytes,
    if (passwordHint.trim().isNotEmpty) 'passwordHint': passwordHint.trim(),
  };

  factory EncryptedBackupHeader.fromJson(
    Map<String, Object?> json, {
    required int version,
  }) => EncryptedBackupHeader(
    version: version,
    kdf: (json['kdf'] as String?) ?? 'pbkdf2-hmac-sha256',
    iterations: ((json['iterations'] as num?)?.toInt() ?? 120000)
        .clamp(10000, 1000000),
    cipher: (json['cipher'] as String?) ?? 'aes-256-gcm',
    createdAt:
        DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
    deviceLabel: (json['deviceLabel'] as String?) ?? '未知设备',
    plainBytes: (json['plainBytes'] as num?)?.toInt() ?? 0,
    passwordHint: (json['passwordHint'] as String?) ?? '',
  );
}

/// 备份加密异常（区分格式损坏与口令错误）。
class BackupCryptoException implements Exception {
  const BackupCryptoException(
    this.message, {
    this.isWrongPassphrase = false,
  });

  final String message;
  final bool isWrongPassphrase;

  @override
  String toString() => message;
}

/// 轻刻 `.slbak.enc` 端到端加密引擎（核心层统一加密，第三方网盘插件仅接触密文流）：
///
/// 二进制封装格式（大端序）：
/// `[4B 魔数 "SLBK"] + [1B 版本 0x01] + [4B 明文头长度] + [UTF-8 明文头 JSON (作为 GCM AAD)]`
/// `+ [16B 随机 Salt] + [12B 随机 Nonce] + [N B AES-256-GCM 密文] + [16B AuthTag]`
class BackupCrypto {
  const BackupCrypto._();

  static const List<int> magicBytes = <int>[0x53, 0x4C, 0x42, 0x4B]; // "SLBK"
  static const int currentVersion = 1;
  static const int saltLength = 16;
  static const int nonceLength = 12;
  static const int macLength = 16;
  static const int maxHeaderBytes = 64 * 1024;
  static const int defaultPbkdf2Iterations = 120000;

  /// 无歧义人类可读恢复码字符集（剔除 0/O/1/I/L）。
  static const String _recoveryAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  /// 快速判断字节流是否为 `.slbak.enc` 加密备份容器。
  static bool isEncryptedContainer(Uint8List bytes) {
    if (bytes.length < 9) return false;
    return bytes[0] == magicBytes[0] &&
        bytes[1] == magicBytes[1] &&
        bytes[2] == magicBytes[2] &&
        bytes[3] == magicBytes[3];
  }

  /// 生成 24 位人类可读随机恢复码（`XXXX-XXXX-XXXX-XXXX-XXXX-XXXX`，约 120 bit 熵）。
  static String generateRecoveryKey() {
    final rng = Random.secure();
    final buf = StringBuffer();
    for (int i = 0; i < 24; i++) {
      if (i > 0 && i % 4 == 0) buf.write('-');
      buf.write(_recoveryAlphabet[rng.nextInt(_recoveryAlphabet.length)]);
    }
    return buf.toString();
  }

  /// 读取未加密安全头（无需输入密码，用于免解密展示时间、设备、原包体积与密码提示语）。
  static EncryptedBackupHeader? tryReadHeader(Uint8List bytes) {
    if (!isEncryptedContainer(bytes)) return null;
    try {
      final parsed = _parseEnvelope(bytes);
      return parsed.header;
    } catch (_) {
      return null;
    }
  }

  /// 端到端加密原始 ZIP 字节流（在后台 Isolate 中执行 KDF 与 AES-256-GCM，保持 UI 满帧）。
  static Future<Uint8List> encrypt({
    required Uint8List plainBytes,
    required String passphrase,
    required String deviceLabel,
    String passwordHint = '',
    DateTime? createdAt,
    int iterations = defaultPbkdf2Iterations,
  }) async {
    final trimmedPass = passphrase.trim();
    if (trimmedPass.isEmpty) {
      throw const BackupCryptoException('备份密码不能为空');
    }
    final header = EncryptedBackupHeader(
      version: currentVersion,
      kdf: 'pbkdf2-hmac-sha256',
      iterations: iterations,
      cipher: 'aes-256-gcm',
      createdAt: createdAt ?? DateTime.now(),
      deviceLabel: deviceLabel,
      plainBytes: plainBytes.length,
      passwordHint: passwordHint.trim(),
    );
    final headerBytes = Uint8List.fromList(utf8.encode(jsonEncode(header.toJson())));
    final rng = Random.secure();
    final salt = Uint8List.fromList(
      List<int>.generate(saltLength, (_) => rng.nextInt(256)),
    );
    final nonce = Uint8List.fromList(
      List<int>.generate(nonceLength, (_) => rng.nextInt(256)),
    );

    return Isolate.run(
      () => _encryptWorker(
        plainBytes: plainBytes,
        passphrase: trimmedPass,
        headerBytes: headerBytes,
        salt: salt,
        nonce: nonce,
        iterations: iterations,
      ),
    );
  }

  /// 端到端解密 `.slbak.enc` 容器，验证明文头 AAD 与 GCM AuthTag；密码错误立即拒绝。
  static Future<({EncryptedBackupHeader header, Uint8List plainBytes})> decrypt({
    required Uint8List encryptedBytes,
    required String passphrase,
  }) async {
    final trimmedPass = passphrase.trim();
    if (trimmedPass.isEmpty) {
      throw const BackupCryptoException('请输入备份密码', isWrongPassphrase: true);
    }
    final envelope = _parseEnvelope(encryptedBytes);
    final plain = await Isolate.run(
      () => _decryptWorker(
        cipherText: envelope.cipherText,
        macBytes: envelope.macBytes,
        headerBytes: envelope.headerBytes,
        salt: envelope.salt,
        nonce: envelope.nonce,
        iterations: envelope.header.iterations,
        passphrase: trimmedPass,
      ),
    );
    if (plain == null) {
      throw const BackupCryptoException(
        '密码错误或备份文件已损坏，无法解密',
        isWrongPassphrase: true,
      );
    }
    return (header: envelope.header, plainBytes: plain);
  }

  /// 生成用于「随时验证密码记忆」的自测校验载荷（不泄露明文密码本身）。
  static Future<String> createPasswordVerifier(String passphrase) async {
    final encrypted = await encrypt(
      plainBytes: Uint8List.fromList(utf8.encode('slotline-verifier-v1')),
      passphrase: passphrase,
      deviceLabel: 'verifier',
      iterations: 60000,
    );
    return base64Encode(encrypted);
  }

  /// 校验用户输入密码是否与已保存自测校验载荷一致。
  static Future<bool> verifyAgainstVerifier(
    String verifierBase64,
    String candidatePassphrase,
  ) async {
    try {
      final bytes = base64Decode(verifierBase64);
      final out = await decrypt(
        encryptedBytes: bytes,
        passphrase: candidatePassphrase,
      );
      return utf8.decode(out.plainBytes) == 'slotline-verifier-v1';
    } catch (_) {
      return false;
    }
  }

  static Future<Uint8List> _encryptWorker({
    required Uint8List plainBytes,
    required String passphrase,
    required Uint8List headerBytes,
    required Uint8List salt,
    required Uint8List nonce,
    required int iterations,
  }) async {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    final secretKey = await pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(passphrase)),
      nonce: salt,
    );
    final cipher = AesGcm.with256bits();
    final secretBox = await cipher.encrypt(
      plainBytes,
      secretKey: secretKey,
      nonce: nonce,
      aad: headerBytes,
    );

    final totalLen =
        4 +
        1 +
        4 +
        headerBytes.length +
        salt.length +
        nonce.length +
        secretBox.cipherText.length +
        secretBox.mac.bytes.length;
    final out = Uint8List(totalLen);
    final bd = ByteData.sublistView(out);
    var offset = 0;
    out.setRange(offset, offset + 4, magicBytes);
    offset += 4;
    out[offset++] = currentVersion;
    bd.setUint32(offset, headerBytes.length, Endian.big);
    offset += 4;
    out.setRange(offset, offset + headerBytes.length, headerBytes);
    offset += headerBytes.length;
    out.setRange(offset, offset + salt.length, salt);
    offset += salt.length;
    out.setRange(offset, offset + nonce.length, nonce);
    offset += nonce.length;
    out.setRange(
      offset,
      offset + secretBox.cipherText.length,
      secretBox.cipherText,
    );
    offset += secretBox.cipherText.length;
    out.setRange(
      offset,
      offset + secretBox.mac.bytes.length,
      secretBox.mac.bytes,
    );
    return out;
  }

  static Future<Uint8List?> _decryptWorker({
    required Uint8List cipherText,
    required Uint8List macBytes,
    required Uint8List headerBytes,
    required Uint8List salt,
    required Uint8List nonce,
    required int iterations,
    required String passphrase,
  }) async {
    try {
      final pbkdf2 = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: iterations,
        bits: 256,
      );
      final secretKey = await pbkdf2.deriveKey(
        secretKey: SecretKey(utf8.encode(passphrase)),
        nonce: salt,
      );
      final cipher = AesGcm.with256bits();
      final box = SecretBox(
        cipherText,
        nonce: nonce,
        mac: Mac(macBytes),
      );
      final plain = await cipher.decrypt(
        box,
        secretKey: secretKey,
        aad: headerBytes,
      );
      return Uint8List.fromList(plain);
    } on SecretBoxAuthenticationError {
      return null;
    } catch (_) {
      return null;
    }
  }

  static ({
    EncryptedBackupHeader header,
    Uint8List headerBytes,
    Uint8List salt,
    Uint8List nonce,
    Uint8List cipherText,
    Uint8List macBytes,
  })
  _parseEnvelope(Uint8List bytes) {
    if (!isEncryptedContainer(bytes)) {
      throw const BackupCryptoException('不是有效的 .slbak.enc 加密备份文件');
    }
    final version = bytes[4];
    if (version != currentVersion) {
      throw BackupCryptoException('不支持的加密备份版本（v$version），请升级轻刻');
    }
    final bd = ByteData.sublistView(bytes);
    final headerLen = bd.getUint32(5, Endian.big);
    if (headerLen <= 0 || headerLen > maxHeaderBytes) {
      throw const BackupCryptoException('加密备份头长度异常');
    }
    final minTotal = 9 + headerLen + saltLength + nonceLength + macLength;
    if (bytes.length < minTotal) {
      throw const BackupCryptoException('加密备份文件不完整或被截断');
    }
    var offset = 9;
    final headerBytes = Uint8List.sublistView(bytes, offset, offset + headerLen);
    offset += headerLen;
    final decoded = jsonDecode(utf8.decode(headerBytes));
    if (decoded is! Map) {
      throw const BackupCryptoException('加密备份头 JSON 格式损坏');
    }
    final header = EncryptedBackupHeader.fromJson(
      decoded.cast<String, Object?>(),
      version: version,
    );
    final salt = Uint8List.sublistView(bytes, offset, offset + saltLength);
    offset += saltLength;
    final nonce = Uint8List.sublistView(bytes, offset, offset + nonceLength);
    offset += nonceLength;
    final macStart = bytes.length - macLength;
    final cipherText = Uint8List.sublistView(bytes, offset, macStart);
    final macBytes = Uint8List.sublistView(bytes, macStart, bytes.length);
    return (
      header: header,
      headerBytes: headerBytes,
      salt: salt,
      nonce: nonce,
      cipherText: cipherText,
      macBytes: macBytes,
    );
  }
}
