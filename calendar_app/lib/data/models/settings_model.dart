import 'package:shared_preferences/shared_preferences.dart';

/// 设置模型（§5.2）。存 SharedPreferences，键前缀 `calendar_app_`，不进 Drift。
class AppSettings {
  const AppSettings({
    this.defaultDurationMinutes = 30,
    this.snapGranularity = 'fixed',
    this.fixedSnapMinutes = 30,
    this.timelineRange = 'full_24h',
    this.customStartHour,
    this.customEndHour,
    this.firstDayOfWeek = 1,
    this.themeMode = 'system',
    this.defaultEventColor = 0xFF4A90D9,
    this.zoomLevel = 1.17,
    this.blockIconMode = 'none',
  });

  static const keyPrefix = 'calendar_app_';

  final int defaultDurationMinutes;

  /// "zoom_based" / "fixed"（D29：出厂固定 30min）
  final String snapGranularity;
  final int fixedSnapMinutes;

  /// "full_24h" / "custom"
  final String timelineRange;
  final int? customStartHour;
  final int? customEndHour;

  /// Demo 仅存值
  final int firstDayOfWeek;

  /// light / dark / system
  final String themeMode;
  final int defaultEventColor;

  /// 出厂 1.17 ≈70dp/时（D44）；第二档 0.38 ≈23dp/时
  final double zoomLevel;

  /// none / svg / emoji（D46：Demo 期恒 "none"，开关属 P1）
  final String blockIconMode;

  bool get isFull24h => timelineRange != 'custom';

  static AppSettings load(SharedPreferences prefs) => AppSettings(
        defaultDurationMinutes:
            _int(prefs, 'defaultDurationMinutes', 30),
        snapGranularity: prefs.getString('${keyPrefix}snapGranularity') ?? 'fixed',
        fixedSnapMinutes: _int(prefs, 'fixedSnapMinutes', 30),
        timelineRange: prefs.getString('${keyPrefix}timelineRange') ?? 'full_24h',
        customStartHour: prefs.containsKey('${keyPrefix}customStartHour')
            ? prefs.getInt('${keyPrefix}customStartHour')
            : null,
        customEndHour: prefs.containsKey('${keyPrefix}customEndHour')
            ? prefs.getInt('${keyPrefix}customEndHour')
            : null,
        firstDayOfWeek: _int(prefs, 'firstDayOfWeek', 1),
        themeMode: prefs.getString('${keyPrefix}themeMode') ?? 'system',
        defaultEventColor: _int(prefs, 'defaultEventColor', 0xFF4A90D9),
        zoomLevel: prefs.containsKey('${keyPrefix}zoomLevel')
            ? prefs.getDouble('${keyPrefix}zoomLevel')!
            : 1.17,
        blockIconMode: prefs.getString('${keyPrefix}blockIconMode') ?? 'none',
      );

  static int _int(SharedPreferences prefs, String name, int fallback) =>
      prefs.containsKey('$keyPrefix$name')
          ? prefs.getInt('$keyPrefix$name')!
          : fallback;

  /// 改了即生效并立即回写，无保存按钮（§6.4）
  Future<void> save(SharedPreferences prefs) async {
    await prefs.setInt('${keyPrefix}defaultDurationMinutes', defaultDurationMinutes);
    await prefs.setString('${keyPrefix}snapGranularity', snapGranularity);
    await prefs.setInt('${keyPrefix}fixedSnapMinutes', fixedSnapMinutes);
    await prefs.setString('${keyPrefix}timelineRange', timelineRange);
    _writeInt(prefs, 'customStartHour', customStartHour);
    _writeInt(prefs, 'customEndHour', customEndHour);
    await prefs.setInt('${keyPrefix}firstDayOfWeek', firstDayOfWeek);
    await prefs.setString('${keyPrefix}themeMode', themeMode);
    await prefs.setInt('${keyPrefix}defaultEventColor', defaultEventColor);
    await prefs.setDouble('${keyPrefix}zoomLevel', zoomLevel);
    await prefs.setString('${keyPrefix}blockIconMode', blockIconMode);
  }

  static void _writeInt(SharedPreferences prefs, String name, int? value) {
    if (value == null) {
      prefs.remove('$keyPrefix$name');
    } else {
      prefs.setInt('$keyPrefix$name', value);
    }
  }

  /// JSON 导出里的 settings 节（§5.4）
  Map<String, Object> toJsonMap() => <String, Object>{
        'defaultDurationMinutes': defaultDurationMinutes,
        'snapGranularity': snapGranularity,
        'fixedSnapMinutes': fixedSnapMinutes,
        'timelineRange': timelineRange,
        'themeMode': themeMode,
      };

  AppSettings copyWith({
    int? defaultDurationMinutes,
    String? snapGranularity,
    int? fixedSnapMinutes,
    String? timelineRange,
    int? customStartHour,
    int? customEndHour,
    int? firstDayOfWeek,
    String? themeMode,
    int? defaultEventColor,
    double? zoomLevel,
    String? blockIconMode,
  }) =>
      AppSettings(
        defaultDurationMinutes:
            defaultDurationMinutes ?? this.defaultDurationMinutes,
        snapGranularity: snapGranularity ?? this.snapGranularity,
        fixedSnapMinutes: fixedSnapMinutes ?? this.fixedSnapMinutes,
        timelineRange: timelineRange ?? this.timelineRange,
        customStartHour: customStartHour ?? this.customStartHour,
        customEndHour: customEndHour ?? this.customEndHour,
        firstDayOfWeek: firstDayOfWeek ?? this.firstDayOfWeek,
        themeMode: themeMode ?? this.themeMode,
        defaultEventColor: defaultEventColor ?? this.defaultEventColor,
        zoomLevel: zoomLevel ?? this.zoomLevel,
        blockIconMode: blockIconMode ?? this.blockIconMode,
      );

  @override
  bool operator ==(Object other) =>
      other is AppSettings &&
      other.defaultDurationMinutes == defaultDurationMinutes &&
      other.snapGranularity == snapGranularity &&
      other.fixedSnapMinutes == fixedSnapMinutes &&
      other.timelineRange == timelineRange &&
      other.customStartHour == customStartHour &&
      other.customEndHour == customEndHour &&
      other.firstDayOfWeek == firstDayOfWeek &&
      other.themeMode == themeMode &&
      other.defaultEventColor == defaultEventColor &&
      other.zoomLevel == zoomLevel &&
      other.blockIconMode == blockIconMode;

  @override
  int get hashCode => Object.hash(defaultDurationMinutes, snapGranularity,
      fixedSnapMinutes, timelineRange, customStartHour, customEndHour,
      firstDayOfWeek, themeMode, defaultEventColor, zoomLevel, blockIconMode);
}
