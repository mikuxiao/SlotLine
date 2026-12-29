import 'package:flutter/material.dart';

import '../constants/app_constants.dart';
import '../constants/colors.dart';
import 'app_motion.dart';

/// 拖拽／气泡／输入框阴影，暗色自动降透明度（§9.3）。
class DragShadowTheme extends ThemeExtension<DragShadowTheme> {
  const DragShadowTheme({
    required this.drag,
    required this.input,
    required this.bubble,
  });

  final List<BoxShadow>? drag;
  final List<BoxShadow>? input;
  final List<BoxShadow>? bubble;

  @override
  DragShadowTheme copyWith({
    List<BoxShadow>? drag,
    List<BoxShadow>? input,
    List<BoxShadow>? bubble,
  }) => DragShadowTheme(
    drag: drag ?? this.drag,
    input: input ?? this.input,
    bubble: bubble ?? this.bubble,
  );

  @override
  DragShadowTheme lerp(ThemeExtension<DragShadowTheme>? other, double t) {
    if (other is! DragShadowTheme) return this;
    return DragShadowTheme(
      drag: BoxShadow.lerpList(drag, other.drag, t),
      input: BoxShadow.lerpList(input, other.input, t),
      bubble: BoxShadow.lerpList(bubble, other.bubble, t),
    );
  }

  static const light = DragShadowTheme(
    drag: <BoxShadow>[
      BoxShadow(color: Color(0x40000000), blurRadius: 12, offset: Offset(0, 4)),
    ],
    input: <BoxShadow>[BoxShadow(color: Color(0x26000000), blurRadius: 8)],
    bubble: <BoxShadow>[BoxShadow(color: Color(0x33000000), blurRadius: 4)],
  );

  static const dark = DragShadowTheme(
    drag: <BoxShadow>[
      BoxShadow(color: Color(0x2E000000), blurRadius: 12, offset: Offset(0, 4)),
    ],
    input: <BoxShadow>[BoxShadow(color: Color(0x1C000000), blurRadius: 8)],
    bubble: <BoxShadow>[BoxShadow(color: Color(0x24000000), blurRadius: 4)],
  );
}

/// 时间轴／记录块的语义色入口（避免 Widget 里散落 if(dark)）。
class TimelineTokens extends ThemeExtension<TimelineTokens> {
  const TimelineTokens({
    required this.axisLabel,
    required this.hourLine,
    required this.halfHourLine,
    required this.trackBorder,
    required this.nowLine,
    required this.nowCapsule,
    required this.nowCapsuleText,
    required this.selectedCell,
    required this.selectedCellText,
    required this.unselectedText,
    required this.fadedText,
    required this.stripe,
    required this.blockTitle,
    required this.blockMeta,
  });

  final Color axisLabel;
  final Color hourLine;
  final Color halfHourLine;
  final Color trackBorder;
  final Color nowLine;

  /// 刻度列内的当前时间胶囊
  final Color nowCapsule;
  final Color nowCapsuleText;

  /// 周条选中格（D45③）
  final Color selectedCell;
  final Color selectedCellText;
  final Color unselectedText;

  /// 无记录日的日号与密度条（tx3）
  final Color fadedText;

  /// 暗色块左条＝white .6，亮色＝本色（由 EventBlock 按事件色覆盖）
  final Color stripe;
  final Color blockTitle;
  final Color blockMeta;

  static const light = TimelineTokens(
    axisLabel: AppColors.textSecondary,
    hourLine: AppColors.timelineHourLine,
    halfHourLine: AppColors.halfHourLine,
    trackBorder: AppColors.timelineHourLine,
    nowLine: AppColors.danger,
    nowCapsule: AppColors.danger,
    nowCapsuleText: AppColors.onPrimary,
    selectedCell: AppColors.primary,
    selectedCellText: AppColors.onPrimary,
    unselectedText: AppColors.textPrimary,
    fadedText: AppColors.textDisabled,
    stripe: AppColors.primary,
    blockTitle: AppColors.textPrimary,
    blockMeta: AppColors.eventTimeText,
  );

  static const dark = TimelineTokens(
    axisLabel: AppColors.textSecondaryDarkTheme,
    hourLine: AppColors.dividerDarkTheme,
    halfHourLine: AppColors.halfHourLineDarkTheme,
    trackBorder: AppColors.dividerDarkTheme,
    nowLine: AppColors.dangerDarkTheme,
    nowCapsule: AppColors.dangerDarkTheme,
    nowCapsuleText: AppColors.onPrimary,
    selectedCell: AppColors.primaryDarkTheme,
    selectedCellText: AppColors.onPrimary,
    unselectedText: AppColors.textPrimaryDarkTheme,
    fadedText: AppColors.textDisabledDarkTheme,
    stripe: Colors.white,
    blockTitle: AppColors.onPrimary,
    blockMeta: AppColors.onPrimary,
  );

  @override
  TimelineTokens copyWith({
    Color? axisLabel,
    Color? hourLine,
    Color? halfHourLine,
    Color? trackBorder,
    Color? nowLine,
    Color? nowCapsule,
    Color? nowCapsuleText,
    Color? selectedCell,
    Color? selectedCellText,
    Color? unselectedText,
    Color? fadedText,
    Color? stripe,
    Color? blockTitle,
    Color? blockMeta,
  }) => TimelineTokens(
    axisLabel: axisLabel ?? this.axisLabel,
    hourLine: hourLine ?? this.hourLine,
    halfHourLine: halfHourLine ?? this.halfHourLine,
    trackBorder: trackBorder ?? this.trackBorder,
    nowLine: nowLine ?? this.nowLine,
    nowCapsule: nowCapsule ?? this.nowCapsule,
    nowCapsuleText: nowCapsuleText ?? this.nowCapsuleText,
    selectedCell: selectedCell ?? this.selectedCell,
    selectedCellText: selectedCellText ?? this.selectedCellText,
    unselectedText: unselectedText ?? this.unselectedText,
    fadedText: fadedText ?? this.fadedText,
    stripe: stripe ?? this.stripe,
    blockTitle: blockTitle ?? this.blockTitle,
    blockMeta: blockMeta ?? this.blockMeta,
  );

  @override
  TimelineTokens lerp(ThemeExtension<TimelineTokens>? other, double t) {
    if (other is! TimelineTokens) return this;
    return TimelineTokens(
      axisLabel: Color.lerp(axisLabel, other.axisLabel, t)!,
      hourLine: Color.lerp(hourLine, other.hourLine, t)!,
      halfHourLine: Color.lerp(halfHourLine, other.halfHourLine, t)!,
      trackBorder: Color.lerp(trackBorder, other.trackBorder, t)!,
      nowLine: Color.lerp(nowLine, other.nowLine, t)!,
      nowCapsule: Color.lerp(nowCapsule, other.nowCapsule, t)!,
      nowCapsuleText: Color.lerp(nowCapsuleText, other.nowCapsuleText, t)!,
      selectedCell: Color.lerp(selectedCell, other.selectedCell, t)!,
      selectedCellText: Color.lerp(selectedCellText, other.selectedCellText, t)!,
      unselectedText: Color.lerp(unselectedText, other.unselectedText, t)!,
      fadedText: Color.lerp(fadedText, other.fadedText, t)!,
      stripe: Color.lerp(stripe, other.stripe, t)!,
      blockTitle: Color.lerp(blockTitle, other.blockTitle, t)!,
      blockMeta: Color.lerp(blockMeta, other.blockMeta, t)!,
    );
  }
}

/// 全应用统一字阶：1 套系统无衬线字体 ＋ 等宽数字特性，收敛为 4 档整数标准字号（16 / 14 / 12 / 11 sp）。
class AppTextStyles {
  const AppTextStyles._();

  static const tabularFigures = <FontFeature>[FontFeature.tabularFigures()];

  /// 顶栏标题（19sp SemiBold，18~20sp 规范）
  static const topBarTitle = TextStyle(
    fontSize: 19,
    fontWeight: FontWeight.w600,
    height: 1.25,
  );

  /// 文件夹/主标题（16sp Medium）
  static const folderTitle = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w500,
    height: 1.3,
  );

  /// 待办正文（15sp Regular）
  static const todoBody = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w400,
    height: 1.35,
  );

  /// 辅助信息：时间、计数、时长（12.5sp Regular 等宽数字，12~13sp 规范）
  static const metaText = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w400,
    height: 1.25,
    fontFeatures: tabularFigures,
  );

  /// 状态标签，如「下一步」（11sp Medium）
  static const statusBadge = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w500,
    height: 1.1,
  );

  /// 跨日热区、次要说明与兜底标注（三级 12sp）
  static const caption = TextStyle(fontSize: 12, height: 1.3);

  /// 拖拽悬浮时间气泡（微标 11sp，等宽数字）
  static const overline = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w600,
    height: 1.2,
    fontFeatures: tabularFigures,
  );

  /// 记录块标题（二级 14sp；极矮单行档降为 12sp [blockTitleSmall]）
  static const blockTitle = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w600,
    height: 1.2,
  );
  static const blockTitleSmall = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w600,
    height: 1.2,
  );

  /// 记录块持续时长（三级 12sp w600，等宽数字）
  static const blockMetaBold = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w600,
    height: 1.2,
    fontFeatures: tabularFigures,
  );

  /// 记录块起止时间（三级 12sp w400，等宽数字）
  static const blockMeta = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 1.2,
    fontFeatures: tabularFigures,
  );

  /// 时间轴整点刻度（微标 11sp，同字体等宽数字）
  static const axisTick = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w500,
    height: 1.2,
    fontFeatures: tabularFigures,
  );

  /// 当前时间红色胶囊（微标 11sp w600，等宽数字）
  static const axisCapsule = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w600,
    height: 1.0,
    fontFeatures: tabularFigures,
  );
}

class AppTheme {
  const AppTheme._();

  static ThemeData? _lightCache;
  static ThemeData? _darkCache;

  static ThemeData light() => _lightCache ??= _build(
    isDark: false,
    scheme: const ColorScheme.light(
      primary: AppColors.primary,
      onPrimary: AppColors.onPrimary,
      primaryContainer: AppColors.primaryContainer,
      onPrimaryContainer: AppColors.onPrimaryContainer,
      secondary: AppColors.secondary,
      onSecondary: AppColors.textPrimary,
      secondaryContainer: AppColors.primaryContainer,
      onSecondaryContainer: AppColors.onPrimaryContainer,
      error: AppColors.danger,
      onError: AppColors.onPrimary,
      errorContainer: Color(0xFFFDECEC),
      onErrorContainer: Color(0xFF9E1F1F),
      surface: AppColors.surface,
      onSurface: AppColors.textPrimary,
      onSurfaceVariant: AppColors.textSecondary,
      surfaceContainerLowest: Color(0xFFFFFFFF),
      surfaceContainerLow: Color(0xFFF7F8FA),
      surfaceContainer: Color(0xFFF1F4F8),
      surfaceContainerHigh: Color(0xFFE9EEF4),
      outline: AppColors.textSecondary,
      outlineVariant: AppColors.divider,
    ),
    scaffold: AppColors.background,
  );

  static ThemeData dark() => _darkCache ??= _build(
    isDark: true,
    scheme: const ColorScheme.dark(
      primary: AppColors.primaryDarkTheme,
      onPrimary: AppColors.onPrimary,
      primaryContainer: Color(0xFF1D3B5E),
      onPrimaryContainer: Color(0xFFCDE4FF),
      secondary: AppColors.secondaryDarkTheme,
      onSecondary: AppColors.textPrimary,
      secondaryContainer: Color(0xFF1D3B5E),
      onSecondaryContainer: Color(0xFFCDE4FF),
      error: AppColors.dangerDarkTheme,
      onError: AppColors.onPrimary,
      errorContainer: Color(0xFF5C1F22),
      onErrorContainer: Color(0xFFFFDAD6),
      surface: Color(0xFF181A1E),
      onSurface: AppColors.textPrimaryDarkTheme,
      onSurfaceVariant: AppColors.textSecondaryDarkTheme,
      surfaceContainerLowest: Color(0xFF121212),
      surfaceContainerLow: Color(0xFF1A1C20),
      surfaceContainer: Color(0xFF202328),
      surfaceContainerHigh: Color(0xFF272B32),
      outline: AppColors.textSecondaryDarkTheme,
      outlineVariant: Color(0xFF2C3038),
    ),
    scaffold: AppColors.backgroundDarkTheme,
  );

  static ThemeData _build({
    required bool isDark,
    required ColorScheme scheme,
    required Color scaffold,
  }) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffold,
      brightness: isDark ? Brightness.dark : Brightness.light,
    );
    final text = isDark ? Colors.white : Colors.black;
    const minTouchButtonStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        Size(AppConstants.minTouchTarget, AppConstants.minTouchTarget),
      ),
      visualDensity: VisualDensity.standard,
    );

    return base.copyWith(
      scaffoldBackgroundColor: scaffold,
      canvasColor: scaffold,
      textButtonTheme: TextButtonThemeData(
        style: (base.textButtonTheme.style ?? const ButtonStyle()).merge(
          minTouchButtonStyle,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: (base.iconButtonTheme.style ?? const ButtonStyle()).merge(
          minTouchButtonStyle,
        ),
      ),
      textTheme: base.textTheme.apply(
        bodyColor: isDark
            ? AppColors.textPrimaryDarkTheme
            : AppColors.textPrimary,
        displayColor: isDark
            ? AppColors.textPrimaryDarkTheme
            : AppColors.textPrimary,
        decorationColor: text,
      ),
      extensions: <ThemeExtension<dynamic>>[
        isDark ? DragShadowTheme.dark : DragShadowTheme.light,
        isDark ? TimelineTokens.dark : TimelineTokens.light,
      ],
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: AppPageTransitionsBuilder(),
          TargetPlatform.iOS: AppPageTransitionsBuilder(),
          TargetPlatform.windows: AppPageTransitionsBuilder(),
          TargetPlatform.linux: AppPageTransitionsBuilder(),
          TargetPlatform.macOS: AppPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scaffold,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: AppConstants.xl,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isDark
            ? scheme.surfaceContainer
            : scheme.surfaceContainerLowest,
        elevation: 0,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark ? scaffold : AppColors.listCanvas,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        elevation: 6,
        shadowColor: scheme.shadow.withValues(alpha: 0.18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: scheme.outlineVariant, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        // §9.3：surface 95% 底、圆角 8、无边框、isDense；光标默认取 colorScheme.primary
        filled: true,
        fillColor: Color.alphaBlend(
          scheme.surface.withValues(alpha: .95),
          scaffold,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppConstants.sm,
          vertical: 6,
        ),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        isDense: true,
        helperStyle: const TextStyle(fontSize: 12),
      ),
      snackBarTheme: base.snackBarTheme.copyWith(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.event),
        ),
      ),
    );
  }
}

extension ThemeContextX on BuildContext {
  TimelineTokens get timelineTokens =>
      Theme.of(this).extension<TimelineTokens>()!;
  DragShadowTheme get dragShadows =>
      Theme.of(this).extension<DragShadowTheme>()!;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}
