import 'package:flutter/foundation.dart';

/// 应用版本信息单一真源：
/// - 静态常量与 `slotline/pubspec.yaml` 保持一致（推荐使用 `slotline/tool/bump_version.ps1` 同步更新）；
/// - Android 运行时还会通过原生 `PackageManager` 校验实际安装包版本，防止命令行覆盖参数导致显示不一致。
@immutable
class AppVersionInfo {
  const AppVersionInfo({
    required this.versionName,
    required this.buildNumber,
  });

  final String versionName;
  final int buildNumber;

  /// 完整版本标识（如 `0.2.0+2`）。
  String get fullVersion => '$versionName+$buildNumber';

  /// 展示标签（如 `v0.2.0`）。
  String get displayTag => 'v$versionName';

  /// WebDAV 等网络请求的 User-Agent 产品标识。
  String get webDavUserAgent => 'SlotLine/$versionName WebDAV';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppVersionInfo &&
          other.versionName == versionName &&
          other.buildNumber == buildNumber;

  @override
  int get hashCode => Object.hash(versionName, buildNumber);
}

/// 轻刻（SlotLine）静态版本真源（对齐 `slotline/pubspec.yaml` 的 `version: 0.2.1+3`）。
abstract final class AppVersion {
  static const String versionName = '0.2.1';
  static const int buildNumber = 3;

  static const String fullVersion = '$versionName+$buildNumber';
  static const String displayTag = 'v$versionName';
  static const String webDavUserAgent = 'SlotLine/$versionName WebDAV';

  static const AppVersionInfo fallback = AppVersionInfo(
    versionName: versionName,
    buildNumber: buildNumber,
  );
}
