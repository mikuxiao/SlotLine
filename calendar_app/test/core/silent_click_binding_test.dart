import 'dart:ui' as ui;

import 'package:calendar_app/core/utils/silent_click_binding.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingBinaryMessenger extends BinaryMessenger {
  final List<(String channel, ByteData? message)> sent =
      <(String, ByteData?)>[];
  static const JSONMethodCodec _codec = JSONMethodCodec();

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    sent.add((channel, message));
    return Future<ByteData?>.value(_codec.encodeSuccessEnvelope(null));
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {}

  @override
  @Deprecated('Use channelBuffers.push instead.')
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    ui.PlatformMessageResponseCallback? callback,
  ) async {}
}

void main() {
  test('拦截 SystemSound.play(click) 并透传触感反馈与其他平台调用', () async {
    const codec = JSONMethodCodec();
    final inner = _RecordingBinaryMessenger();
    final messenger = SilentClickBinaryMessenger(inner);

    // 1. 点击音效被拦截，不会下发到底层平台通道
    final clickResp = await messenger.send(
      SystemChannels.platform.name,
      codec.encodeMethodCall(
        MethodCall('SystemSound.play', SystemSoundType.click.toString()),
      ),
    );
    expect(inner.sent, isEmpty);
    expect(codec.decodeEnvelope(clickResp!), isNull);

    // 2. 告警音仍透传
    await messenger.send(
      SystemChannels.platform.name,
      codec.encodeMethodCall(
        MethodCall('SystemSound.play', SystemSoundType.alert.toString()),
      ),
    );
    expect(inner.sent.length, 1);

    // 3. HapticFeedback 触感反馈正常透传
    await messenger.send(
      SystemChannels.platform.name,
      codec.encodeMethodCall(
        const MethodCall('HapticFeedback.vibrate', 'HapticFeedbackType.selectionClick'),
      ),
    );
    expect(inner.sent.length, 2);

    // 4. 其他通道正常透传
    await messenger.send('calendar_app/media_picker', null);
    expect(inner.sent.length, 3);
  });
}
