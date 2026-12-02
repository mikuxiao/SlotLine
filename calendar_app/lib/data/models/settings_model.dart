import 'package:shared_preferences/shared_preferences.dart';

/// 设置模型（§5.2）。存 SharedPreferences，键前缀 `calendar_app_`，不进 Drift。
class AppSettings {
  const AppSettings({
    this.defaultDurationMinutes = 60,
    this.snapGranularity = 'zoom_based',
    this.fixedSnapMinutes = 30,
    this.timelineRange = 'full_24h',
    this.customStartHour,
    this.customEndHour,
    this.firstDayOfWeek = 1,
    this.themeMode = 'system',
    this.defaultEventColor = 0xFF4A90D9,
    this.zoomLevel = 1.17,
    this.blockIconMode = 'none',
    this.deckColorStyle = 'sidebar_classic',
    this.timelineSwipeDayEnabled = true,
    this.textScaleMode = 'system',
    this.checkinStatsEnabled = false,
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

  /// sidebar_classic / soft_pastel / accent_border
  final String deckColorStyle;

  /// 是否允许在时间轴页内左右滑动切换日期（默认开启，优先于页外滑动切页）
  final bool timelineSwipeDayEnabled;

  /// 文字大小模式：system（跟随系统并限幅）/ standard（标准 1.0x）/ large（偏大 1.2x）
  final String textScaleMode;

  /// 是否开启打卡统计入口与顶部汇总条（默认关闭）
  final bool checkinStatsEnabled;

  bool get isFull24h => timelineRange != 'custom';

  static AppSettings load(SharedPreferences prefs) => AppSettings(
    defaultDurationMinutes: _int(prefs, 'defaultDurationMinutes', 60),
    snapGranularity:
        prefs.getString('${keyPrefix}snapGranularity') ?? 'zoom_based',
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
    deckColorStyle:
        prefs.getString('${keyPrefix}deckColorStyle') ?? 'sidebar_classic',
    timelineSwipeDayEnabled:
        prefs.getBool('${keyPrefix}timelineSwipeDayEnabled') ?? true,
    textScaleMode:
        prefs.getString('${keyPrefix}textScaleMode') ?? 'system',
    checkinStatsEnabled:
        prefs.getBool('${keyPrefix}checkinStatsEnabled') ?? false,
  );

  static int _int(SharedPreferences prefs, String name, int fallback) =>
      prefs.containsKey('$keyPrefix$name')
      ? prefs.getInt('$keyPrefix$name')!
      : fallback;

  /// 改了即生效并立即回写，无保存按钮（§6.4）
  Future<void> save(SharedPreferences prefs) async {
    await prefs.setInt(
      '${keyPrefix}defaultDurationMinutes',
      defaultDurationMinutes,
    );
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
    await prefs.setString('${keyPrefix}deckColorStyle', deckColorStyle);
    await prefs.setBool(
      '${keyPrefix}timelineSwipeDayEnabled',
      timelineSwipeDayEnabled,
    );
    await prefs.setString('${keyPrefix}textScaleMode', textScaleMode);
    await prefs.setBool(
      '${keyPrefix}checkinStatsEnabled',
      checkinStatsEnabled,
    );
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
    'timelineSwipeDayEnabled': timelineSwipeDayEnabled,
    'textScaleMode': textScaleMode,
    'checkinStatsEnabled': checkinStatsEnabled,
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
    String? deckColorStyle,
    bool? timelineSwipeDayEnabled,
    String? textScaleMode,
    bool? checkinStatsEnabled,
  }) => AppSettings(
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
    deckColorStyle: deckColorStyle ?? this.deckColorStyle,
    timelineSwipeDayEnabled:
        timelineSwipeDayEnabled ?? this.timelineSwipeDayEnabled,
    textScaleMode: textScaleMode ?? this.textScaleMode,
    checkinStatsEnabled: checkinStatsEnabled ?? this.checkinStatsEnabled,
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
      other.blockIconMode == blockIconMode &&
      other.deckColorStyle == deckColorStyle &&
      other.timelineSwipeDayEnabled == timelineSwipeDayEnabled &&
      other.textScaleMode == textScaleMode &&
      other.checkinStatsEnabled == checkinStatsEnabled;

  @override
  int get hashCode => Object.hash(
    defaultDurationMinutes,
    snapGranularity,
    fixedSnapMinutes,
    timelineRange,
    customStartHour,
    customEndHour,
    firstDayOfWeek,
    themeMode,
    defaultEventColor,
    zoomLevel,
    blockIconMode,
    deckColorStyle,
    timelineSwipeDayEnabled,
    textScaleMode,
    checkinStatsEnabled,
  );
}
