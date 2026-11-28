import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel mediaPickerChannel = MethodChannel('calendar_app/media_picker');

/// 零权限调起系统相册/文件选择器，将所选图片复制到应用私有缓存并返回本地绝对路径。
/// `supported == false` 表示当前平台或测试环境未挂载原生通道，调用方可弹出路径输入兜底。
Future<({bool supported, String? path})> pickLocalImagePath() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return (supported: false, path: null);
  }
  try {
    final path = await mediaPickerChannel.invokeMethod<String>('pickImage');
    if (path == null || path.trim().isEmpty) {
      return (supported: true, path: null);
    }
    return (supported: true, path: path.trim());
  } on MissingPluginException {
    return (supported: false, path: null);
  } on PlatformException {
    return (supported: true, path: null);
  }
}
