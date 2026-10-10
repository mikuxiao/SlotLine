import 'package:flutter/material.dart';

import '../constants/app_constants.dart';
import '../constants/colors.dart';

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
  }) =>
      DragShadowTheme(
        drag: drag ?? this.drag,
        input: input ?? this.input,
        bubble: bubble ?? this.bubble,
      );

  @override
  DragShadowTheme lerp(ThemeExtension<DragShadowTheme>? other, double t) {
    if (other is! DragShadowTheme) return this;
    return DragShadowTheme(drag: other.drag, input: other.input, bubble: other.bubble);
  }

  static const light = DragShadowTheme(
    drag: <BoxShadow>[
      BoxShadow(color: Color(0x40000000), blurRadius: 12, offset: Offset(0, 4)),
    ],
    input: <BoxShadow>[
      BoxShadow(color: Color(0x26000000), blurRadius: 8),
    ],
    bubble: <BoxShadow>[
      BoxShadow(color: Color(0x33000000), blurRadius: 4),
    ],
  );

  static const dark = DragShadowTheme(
    drag: <BoxShadow>[
      BoxShadow(color: Color(0x2E000000), blurRadius: 12, offset: Offset(0, 4)),
    ],
    input: <BoxShadow>[
      BoxShadow(color: Color(0x1C000000), blurRadius: 8),
    ],
    bubble: <BoxShadow>[
      BoxShadow(color: Color(0x24000000), blurRadius: 4),
    ],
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
    hourLine: AppColors.divider,
    halfHourLine: AppColors.halfHourLine,
    trackBorder: AppColors.divider,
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
  }) =>
      TimelineTokens(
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
    return other;
  }
}

/// 字号阶梯（§9.2）
class AppTextStyles {
  const AppTextStyles._();

  static const headline = TextStyle(
      fontSize: 20, fontWeight: FontWeight.w600, height: 1.3);
  static const title =
      TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.3);
  static const body = TextStyle(fontSize: 14, height: 1.4);
  static const caption = TextStyle(fontSize: 12, height: 1.3);
  static const overline = TextStyle(
      fontSize: 10, fontWeight: FontWeight.w500, height: 1.2);

  /// 记录块标题（D42；降级单行档用 [blockTitleSmall]）
  static const blockTitle =
      TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.2);
  static const blockTitleSmall =
      TextStyle(fontSize: 12, fontWeight: FontWeight.w600, height: 1.2);
  static const blockMetaBold = TextStyle(
      fontSize: 11.5, fontWeight: FontWeight.w600, height: 1.15);
  static const blockMeta =
      TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, height: 1.15);

  /// 周条（D45③）
  static const weekLabel = TextStyle(fontSize: 9.5, height: 1.2);
  static const weekDayNumber =
      TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.2);
  static const monthLabel = TextStyle(fontSize: 10, height: 1.2);

  /// 底部导航（D45④）
  static const navLabel = TextStyle(fontSize: 10.5, height: 1.2);
  static const navLabelSelected =
      TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, height: 1.2);

  /// 药丸（D40）
  static const pill =
      TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.2);
  static const pillTarget = TextStyle(fontSize: 9, height: 1.2);

  /// 时间轴刻度（10sp 等宽，§9.2）
  static const axisTick = TextStyle(
    fontSize: 10,
    height: 1.2,
    fontFamily: 'monospace',
    fontWeight: FontWeight.w500,
  );

  static TextStyle get densityBar => const TextStyle(height: 1);
}

class AppTheme {
  const AppTheme._();

  static ThemeData light() => _build(
        isDark: false,
        scheme: const ColorScheme.light(
          primary: AppColors.primary,
          onPrimary: AppColors.onPrimary,
          secondary: AppColors.secondary,
          error: AppColors.danger,
          surface: AppColors.surface,
          onSurface: AppColors.textPrimary,
          background: AppColors.background,
        ),
        scaffold: AppColors.background,
      );

  static ThemeData dark() => _build(
        isDark: true,
        scheme: const ColorScheme.dark(
          primary: AppColors.primaryDarkTheme,
          onPrimary: AppColors.onPrimary,
          secondary: AppColors.secondaryDarkTheme,
          error: AppColors.dangerDarkTheme,
          surface: AppColors.surfaceDarkTheme,
          onSurface: AppColors.textPrimaryDarkTheme,
          background: AppColors.backgroundDarkTheme,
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

    return base.copyWith(
      scaffoldBackgroundColor: scaffold,
      canvasColor: scaffold,
      textTheme: base.textTheme.apply(
        bodyColor: isDark ? AppColors.textPrimaryDarkTheme : AppColors.textPrimary,
        displayColor:
            isDark ? AppColors.textPrimaryDarkTheme : AppColors.textPrimary,
        decorationColor: text,
      ),
      extensions: <ThemeExtension<dynamic>>[
        isDark ? DragShadowTheme.dark : DragShadowTheme.light,
        isDark ? TimelineTokens.dark : TimelineTokens.light,
      ],
      inputDecorationTheme: InputDecorationTheme(
        // §9.3：surface 95% 底、圆角 8、无边框、isDense、光标 primary
        filled: true,
        fillColor: Color.alphaBlend(
            scheme.surface.withValues(alpha: .95), scheme.background),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: AppConstants.sm, vertical: 6),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        cursorColor: scheme.primary,
        isDense: true,
        helperStyle: const TextStyle(fontSize: 11),
      ),
      snackBarTheme: base.snackBarTheme.copyWith(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.event)),
      ),
    );
  }
}

extension ThemeContextX on BuildContext {
  TimelineTokens get timelineTokens =>
      Theme.of(this).extension<TimelineTokens>()!;
  DragShadowTheme get dragShadows => Theme.of(this).extension<DragShadowTheme>()!;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}
