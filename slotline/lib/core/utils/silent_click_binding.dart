import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 拦截 Material 控件默认点击音效（`Feedback.forTap` -> `SystemSound.play(click)`），
/// 避免 Android 开启系统触摸提示音时所有按键/Chip/列表点击都发出清脆“哒”声，
/// 同时完整保留 `HapticFeedback` 触感反馈与其他平台通道调用。
///
/// 热路径零分配优化：
/// - 预编码目标消息字节序列与空成功信封；
/// - 每次平台通道调用仅做 O(1) 长度检查与定长字节比对，彻底避免对高频
///   `HapticFeedback` 或大体积 `Clipboard.setData` 执行 UTF-8 + `jsonDecode`。
class SilentClickBinaryMessenger extends BinaryMessenger {
  const SilentClickBinaryMessenger(this._inner);

  final BinaryMessenger _inner;
  static const JSONMethodCodec _codec = JSONMethodCodec();
  static final Uint8List _clickPayloadBytes = _buildClickPayloadBytes();
  static final ByteData _emptySuccessEnvelope = _codec.encodeSuccessEnvelope(
    null,
  );
  static final Future<ByteData?> _emptySuccessFuture = Future<ByteData?>.value(
    _emptySuccessEnvelope,
  );

  static Uint8List _buildClickPayloadBytes() {
    final encoded = _codec.encodeMethodCall(
      MethodCall('SystemSound.play', SystemSoundType.click.toString()),
    );
    return encoded.buffer.asUint8List(
      encoded.offsetInBytes,
      encoded.lengthInBytes,
    );
  }

  static bool _matchesClickPayload(ByteData message) {
    final expected = _clickPayloadBytes;
    if (message.lengthInBytes != expected.length) return false;
    final actual = message.buffer.asUint8List(
      message.offsetInBytes,
      message.lengthInBytes,
    );
    for (int i = 0; i < expected.length; i++) {
      if (actual[i] != expected[i]) return false;
    }
    return true;
  }

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    if (message != null &&
        channel == SystemChannels.platform.name &&
        _matchesClickPayload(message)) {
      return _emptySuccessFuture;
    }
    return _inner.send(channel, message);
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {
    _inner.setMessageHandler(channel, handler);
  }

  @override
  @Deprecated(
    'Instead of calling this method, use ServicesBinding.instance.channelBuffers.push.',
  )
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    ui.PlatformMessageResponseCallback? callback,
  ) {
    // ignore: deprecated_member_use
    return _inner.handlePlatformMessage(channel, data, callback);
  }
}

/// 在应用启动阶段注入 [SilentClickBinaryMessenger] 的自定义绑定。
class SilentClickWidgetsFlutterBinding extends WidgetsFlutterBinding {
  static SilentClickWidgetsFlutterBinding? _self;

  @override
  BinaryMessenger createBinaryMessenger() {
    return SilentClickBinaryMessenger(super.createBinaryMessenger());
  }

  static WidgetsBinding ensureInitialized() {
    try {
      return WidgetsBinding.instance;
    } catch (_) {
      _self ??= SilentClickWidgetsFlutterBinding();
      return WidgetsBinding.instance;
    }
  }
}
