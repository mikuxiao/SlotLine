import 'package:shared_preferences/shared_preferences.dart';

/// 设置模型（§5.2）。存 SharedPreferences，键前缀 `slotline_`，不进 Drift。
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

  static const keyPrefix = 'slotline_';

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
    await Future.wait<Object?>(<Future<Object?>>[
      prefs.setInt('${keyPrefix}defaultDurationMinutes', defaultDurationMinutes),
      prefs.setString('${keyPrefix}snapGranularity', snapGranularity),
      prefs.setInt('${keyPrefix}fixedSnapMinutes', fixedSnapMinutes),
      prefs.setString('${keyPrefix}timelineRange', timelineRange),
      _writeInt(prefs, 'customStartHour', customStartHour),
      _writeInt(prefs, 'customEndHour', customEndHour),
      prefs.setInt('${keyPrefix}firstDayOfWeek', firstDayOfWeek),
      prefs.setString('${keyPrefix}themeMode', themeMode),
      prefs.setInt('${keyPrefix}defaultEventColor', defaultEventColor),
      prefs.setDouble('${keyPrefix}zoomLevel', zoomLevel),
      prefs.setString('${keyPrefix}blockIconMode', blockIconMode),
      prefs.setString('${keyPrefix}deckColorStyle', deckColorStyle),
      prefs.setBool(
        '${keyPrefix}timelineSwipeDayEnabled',
        timelineSwipeDayEnabled,
      ),
      prefs.setString('${keyPrefix}textScaleMode', textScaleMode),
      prefs.setBool('${keyPrefix}checkinStatsEnabled', checkinStatsEnabled),
    ]);
  }

  /// 差量持久化：仅并行写入较 [previous] 实际变更的字段，将单次设置的 I/O 次数从 15 降为 1。
  Future<void> saveDiff(
    SharedPreferences prefs,
    AppSettings previous,
  ) async {
    final ops = <Future<Object?>>[];
    if (defaultDurationMinutes != previous.defaultDurationMinutes) {
      ops.add(
        prefs.setInt(
          '${keyPrefix}defaultDurationMinutes',
          defaultDurationMinutes,
        ),
      );
    }
    if (snapGranularity != previous.snapGranularity) {
      ops.add(prefs.setString('${keyPrefix}snapGranularity', snapGranularity));
    }
    if (fixedSnapMinutes != previous.fixedSnapMinutes) {
      ops.add(prefs.setInt('${keyPrefix}fixedSnapMinutes', fixedSnapMinutes));
    }
    if (timelineRange != previous.timelineRange) {
      ops.add(prefs.setString('${keyPrefix}timelineRange', timelineRange));
    }
    if (customStartHour != previous.customStartHour) {
      ops.add(_writeInt(prefs, 'customStartHour', customStartHour));
    }
    if (customEndHour != previous.customEndHour) {
      ops.add(_writeInt(prefs, 'customEndHour', customEndHour));
    }
    if (firstDayOfWeek != previous.firstDayOfWeek) {
      ops.add(prefs.setInt('${keyPrefix}firstDayOfWeek', firstDayOfWeek));
    }
    if (themeMode != previous.themeMode) {
      ops.add(prefs.setString('${keyPrefix}themeMode', themeMode));
    }
    if (defaultEventColor != previous.defaultEventColor) {
      ops.add(prefs.setInt('${keyPrefix}defaultEventColor', defaultEventColor));
    }
    if (zoomLevel != previous.zoomLevel) {
      ops.add(prefs.setDouble('${keyPrefix}zoomLevel', zoomLevel));
    }
    if (blockIconMode != previous.blockIconMode) {
      ops.add(prefs.setString('${keyPrefix}blockIconMode', blockIconMode));
    }
    if (deckColorStyle != previous.deckColorStyle) {
      ops.add(prefs.setString('${keyPrefix}deckColorStyle', deckColorStyle));
    }
    if (timelineSwipeDayEnabled != previous.timelineSwipeDayEnabled) {
      ops.add(
        prefs.setBool(
          '${keyPrefix}timelineSwipeDayEnabled',
          timelineSwipeDayEnabled,
        ),
      );
    }
    if (textScaleMode != previous.textScaleMode) {
      ops.add(prefs.setString('${keyPrefix}textScaleMode', textScaleMode));
    }
    if (checkinStatsEnabled != previous.checkinStatsEnabled) {
      ops.add(
        prefs.setBool(
          '${keyPrefix}checkinStatsEnabled',
          checkinStatsEnabled,
        ),
      );
    }
    if (ops.isEmpty) return;
    if (ops.length == 1) {
      await ops.first;
    } else {
      await Future.wait<Object?>(ops);
    }
  }

  static Future<bool> _writeInt(
    SharedPreferences prefs,
    String name,
    int? value,
  ) {
    if (value == null) {
      return prefs.remove('$keyPrefix$name');
    }
    return prefs.setInt('$keyPrefix$name', value);
  }

  /// JSON 导出与完整备份里的全部 15 项设置字段（§5.4）
  Map<String, Object?> toJsonMap() => <String, Object?>{
    'defaultDurationMinutes': defaultDurationMinutes,
    'snapGranularity': snapGranularity,
    'fixedSnapMinutes': fixedSnapMinutes,
    'timelineRange': timelineRange,
    if (customStartHour != null) 'customStartHour': customStartHour,
    if (customEndHour != null) 'customEndHour': customEndHour,
    'firstDayOfWeek': firstDayOfWeek,
    'themeMode': themeMode,
    'defaultEventColor': defaultEventColor,
    'zoomLevel': zoomLevel,
    'blockIconMode': blockIconMode,
    'deckColorStyle': deckColorStyle,
    'timelineSwipeDayEnabled': timelineSwipeDayEnabled,
    'textScaleMode': textScaleMode,
    'checkinStatsEnabled': checkinStatsEnabled,
  };

  /// 从 JSON 映射安全反序列化全部 15 项设置，字段缺失或非法时回退至 [fallback]。
  static AppSettings fromJsonMap(
    Map<String, Object?> json, {
    AppSettings fallback = const AppSettings(),
  }) {
    int? parseOptionalHour(Object? raw, int min, int max) {
      if (raw is! num) return null;
      return raw.toInt().clamp(min, max);
    }

    final rawDuration = (json['defaultDurationMinutes'] as num?)?.toInt();
    final duration = rawDuration != null
        ? rawDuration.clamp(5, 120)
        : fallback.defaultDurationMinutes;

    final rawSnapMode = json['snapGranularity'] as String?;
    final snapMode =
        (rawSnapMode == 'fixed' || rawSnapMode == 'zoom_based')
        ? rawSnapMode!
        : fallback.snapGranularity;

    final rawFixedSnap = (json['fixedSnapMinutes'] as num?)?.toInt();
    final fixedSnap =
        (rawFixedSnap == 5 ||
            rawFixedSnap == 10 ||
            rawFixedSnap == 15 ||
            rawFixedSnap == 30)
        ? rawFixedSnap!
        : fallback.fixedSnapMinutes;

    final rawRange = json['timelineRange'] as String?;
    final timelineRange = (rawRange == 'full_24h' || rawRange == 'custom')
        ? rawRange!
        : fallback.timelineRange;

    final startHour = json.containsKey('customStartHour')
        ? parseOptionalHour(json['customStartHour'], 0, 23)
        : fallback.customStartHour;
    final endHour = json.containsKey('customEndHour')
        ? parseOptionalHour(json['customEndHour'], 1, 24)
        : fallback.customEndHour;
    final safeStartHour =
        (startHour != null && endHour != null && startHour >= endHour)
        ? 8
        : startHour;
    final safeEndHour =
        (startHour != null && endHour != null && startHour >= endHour)
        ? 22
        : endHour;

    final rawFirstDay = (json['firstDayOfWeek'] as num?)?.toInt();
    final firstDayOfWeek = rawFirstDay != null
        ? rawFirstDay.clamp(1, 7)
        : fallback.firstDayOfWeek;

    final rawTheme = json['themeMode'] as String?;
    final themeMode =
        (rawTheme == 'light' || rawTheme == 'dark' || rawTheme == 'system')
        ? rawTheme!
        : fallback.themeMode;

    final rawColor = json['defaultEventColor'];
    final defaultEventColor = rawColor is num
        ? rawColor.toInt()
        : (rawColor is String
              ? (int.tryParse(rawColor.replaceFirst('0x', ''), radix: 16) ??
                    fallback.defaultEventColor)
              : fallback.defaultEventColor);

    final rawZoom = (json['zoomLevel'] as num?)?.toDouble();
    final zoomLevel = (rawZoom != null && rawZoom.isFinite)
        ? rawZoom.clamp(0.38, 3.5)
        : fallback.zoomLevel;

    final rawBlockIcon = json['blockIconMode'] as String?;
    final blockIconMode =
        (rawBlockIcon == 'none' ||
            rawBlockIcon == 'svg' ||
            rawBlockIcon == 'emoji')
        ? rawBlockIcon!
        : fallback.blockIconMode;

    final rawDeckStyle = json['deckColorStyle'] as String?;
    final deckColorStyle =
        (rawDeckStyle == 'sidebar_classic' ||
            rawDeckStyle == 'soft_pastel' ||
            rawDeckStyle == 'accent_border')
        ? rawDeckStyle!
        : fallback.deckColorStyle;

    final timelineSwipeDayEnabled = json['timelineSwipeDayEnabled'] is bool
        ? json['timelineSwipeDayEnabled']! as bool
        : fallback.timelineSwipeDayEnabled;

    final rawTextScale = json['textScaleMode'] as String?;
    final textScaleMode =
        (rawTextScale == 'system' ||
            rawTextScale == 'standard' ||
            rawTextScale == 'large')
        ? rawTextScale!
        : fallback.textScaleMode;

    final checkinStatsEnabled = json['checkinStatsEnabled'] is bool
        ? json['checkinStatsEnabled']! as bool
        : fallback.checkinStatsEnabled;

    return AppSettings(
      defaultDurationMinutes: duration,
      snapGranularity: snapMode,
      fixedSnapMinutes: fixedSnap,
      timelineRange: timelineRange,
      customStartHour: safeStartHour,
      customEndHour: safeEndHour,
      firstDayOfWeek: firstDayOfWeek,
      themeMode: themeMode,
      defaultEventColor: defaultEventColor,
      zoomLevel: zoomLevel,
      blockIconMode: blockIconMode,
      deckColorStyle: deckColorStyle,
      timelineSwipeDayEnabled: timelineSwipeDayEnabled,
      textScaleMode: textScaleMode,
      checkinStatsEnabled: checkinStatsEnabled,
    );
  }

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
