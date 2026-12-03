import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 拦截 Material 控件默认点击音效（`Feedback.forTap` -> `SystemSound.play(click)`），
/// 避免 Android 开启系统触摸提示音时所有按键/Chip/列表点击都发出清脆“哒”声，
/// 同时完整保留 `HapticFeedback` 触感反馈与其他平台通道调用。
class SilentClickBinaryMessenger extends BinaryMessenger {
  const SilentClickBinaryMessenger(this._inner);

  final BinaryMessenger _inner;
  static const JSONMethodCodec _codec = JSONMethodCodec();

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    if (channel == SystemChannels.platform.name && message != null) {
      try {
        final call = _codec.decodeMethodCall(message);
        if (call.method == 'SystemSound.play' &&
            call.arguments == SystemSoundType.click.toString()) {
          return Future<ByteData?>.value(_codec.encodeSuccessEnvelope(null));
        }
      } catch (_) {
        // 非标准载荷透传给底层 messenger
      }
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
    _self ??= SilentClickWidgetsFlutterBinding();
    return WidgetsBinding.instance;
  }
}
