import 'package:flutter/material.dart';

import 'app_constants.dart';

/// 颜色 token 唯一来源（§9.1）。亮／暗严格取两列，外观稿自造的 `#181D23`／`#101317` 一类不采（D45①）。
class AppColors {
  const AppColors._();

  // ---- 亮色 ----
  static const primary = Color(0xFF4A90D9);
  static const primaryDark = Color(0xFF2F6DB3);
  static const secondary = Color(0xFFF5A623);
  static const danger = Color(0xFFE74C3C);
  static const background = Color(0xFFFFFFFF);
  static const surface = Color(0xFFF7F8FA);
  static const divider = Color(0xFFE0E0E0);
  static const textPrimary = Color(0xFF1A1A1A);
  static const textSecondary = Color(0xFF666666);
  static const textDisabled = Color(0xFFBDBDBD);
  static const onPrimary = Color(0xFFFFFFFF);
  static const halfHourLine = Color(0xFFEFEFEF);
  static const eventTimeText = Color(0xFF4F5863);

  // ---- 暗色 ----
  static const primaryDarkTheme = Color(0xFF6AA9E8);
  static const primaryDarkPressed = Color(0xFF4A90D9);
  static const secondaryDarkTheme = Color(0xFFFFB84D);
  static const dangerDarkTheme = Color(0xFFFF6B5A);
  static const backgroundDarkTheme = Color(0xFF121212);
  static const surfaceDarkTheme = Color(0xFF1E1E1E);
  static const dividerDarkTheme = Color(0xFF2C2C2C);
  static const textPrimaryDarkTheme = Color(0xFFF5F5F5);
  static const textSecondaryDarkTheme = Color(0xFFAAAAAA);
  static const textDisabledDarkTheme = Color(0xFF555555);
  static const halfHourLineDarkTheme = Color(0xFF232323);

  /// 事件预设 8 色板（§9.1）
  static const eventPalette = <Color>[
    Color(0xFF4A90D9), // 蓝
    Color(0xFF50C878), // 绿
    Color(0xFFF5A623), // 橙
    Color(0xFFE74C3C), // 红
    Color(0xFF9B59B6), // 紫
    Color(0xFF1ABC9C), // 青
    Color(0xFFE67E22), // 深橙
    Color(0xFF34495E), // 深蓝灰
  ];

  /// 暗色记录块底＝同色相压暗档（D42）；与白字实测 4.62–5.78:1。
  static const darkBlockFills = <int, Color>{
    0xFF4A90D9: Color(0xFF2278BF), // 4.66
    0xFF50C878: Color(0xFF268254), // 4.77
    0xFFF5A623: Color(0xFF9C6911), // 4.73
    0xFFE74C3C: Color(0xFFD33422), // 4.90
    0xFF9B59B6: Color(0xFF963BBA), // 5.78
    0xFF1ABC9C: Color(0xFF21836F), // 4.62
    0xFFE67E22: Color(0xFFBB561B), // 4.71
    0xFF34495E: Color(0xFF5176A4), // 4.69
  };

  /// 非色板色兜底：同色相把 HSL 亮度压到 .52，保证白字对比够。
  static Color darkFillFor(Color c) {
    final exact = darkBlockFills[c.toARGB32()];
    if (exact != null) return exact;
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness(hsl.lightness.clamp(0.0, 0.52)).toColor();
  }
}

/// 记录块两套配方（D42／§9.3）。图标默认不画（D46）。
class EventBlockStyle {
  const EventBlockStyle._();

  /// 亮：底＝色 16% 混白；暗：底＝压暗档实色。
  static Color fill(Color base, {required bool dark}) => dark
      ? AppColors.darkFillFor(base)
      : Color.lerp(Colors.white, base, .16)!;

  /// 亮：1px 色 34% 环；暗：不画环。
  static Color? ring(Color base, {required bool dark}) =>
      dark ? null : Color.lerp(Colors.white, base, .34);

  /// 亮：3dp 本色实条；暗：3dp white .6。
  static Color stripe(Color base, {required bool dark}) => dark
      ? Colors.white.withValues(alpha: AppConstants.blockDarkStripeAlpha)
      : base;

  /// 块内标题：亮＝#1A1A1A，暗＝纯白（onPrimary）
  static Color titleColor(Color base, {required bool dark}) =>
      dark ? AppColors.onPrimary : AppColors.textPrimary;

  /// 块内小字：亮＝#4F5863，暗＝纯白
  static Color metaColor(Color base, {required bool dark}) =>
      dark ? AppColors.onPrimary : AppColors.eventTimeText;
}
