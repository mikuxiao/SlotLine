import 'package:flutter/material.dart';

/// 左侧分类叠层卡片面板可选配色风格（设置 -> 外观 -> 分类卡配色）。
enum DeckColorStyle {
  sidebarClassic('sidebar_classic', '原版边栏'),
  softPastel('soft_pastel', '柔彩极简'),
  accentBorder('accent_border', '彩色描边');

  const DeckColorStyle(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static DeckColorStyle fromStorageKey(String? raw) => values.firstWhere(
    (e) => e.storageKey == raw,
    orElse: () => DeckColorStyle.sidebarClassic,
  );
}

/// 颜色 token 唯一来源（§9.1）。亮／暗严格取两列，外观稿自造的 `#181D23`／`#101317` 一类不采（D45①）。
class AppColors {
  const AppColors._();

  // ---- 亮色（Material 3 中性为主 + 单主色克制点缀） ----
  static const primary = Color(0xFF1A73E8);
  static const primaryDark = Color(0xFF174EA6);
  static const primaryContainer = Color(0xFFE8F0FE);
  static const onPrimaryContainer = Color(0xFF174EA6);
  static const secondary = Color(0xFFF5A623);
  static const danger = Color(0xFFE74C3C);
  static const background = Color(0xFFFFFFFF);
  static const listCanvas = Color(0xFFF5F6F8); // 文件栏与时段视图画布底色
  static const cardSurface = Color(0xFFFFFFFF); // 纯白卡片表面
  static const surface = Color(0xFFF7F8FA);
  static const divider = Color(0xFFE5E7EB);
  static const timelineHourLine = Color(0xFFEEF0F3); // 时间轴小时网格线
  static const halfHourLine = Color(0xFFF4F5F7);
  static const timelineGuideLine = Color(0xFFD1D5DB); // 时段视图左侧 1dp 竖线
  static const titleDark = Color(0xFF111827); // 顶栏标题色
  static const textPrimary = Color(0xFF1F2937); // 文件夹/待办正文色
  static const textSecondary = Color(0xFF6B7280); // 辅助信息、时间刻度
  static const textMuted = Color(0xFF9CA3AF); // 默认勾选框边框、计数、箭头
  static const textDisabled = Color(0xFFBDBDBD);
  static const onPrimary = Color(0xFFFFFFFF);
  static const eventTimeText = Color(0xFF4B5563); // 时间轴日程块副标题时间
  static const timelineBlueTitle = Color(0xFF174EA6); // 时间轴蓝色日程块标题深蓝黑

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

  /// 事件预设 6 核心色板（蓝、绿、黄/橙、红、紫、深灰；色盘圆点与左色条保留饱和度）
  static const eventPalette = <Color>[
    Color(0xFF4A90D9), // 蓝
    Color(0xFF50C878), // 绿
    Color(0xFFF5A623), // 黄/橙
    Color(0xFFE74C3C), // 红
    Color(0xFF9B59B6), // 紫
    Color(0xFF34495E), // 深灰
  ];

  /// 同上，ARGB int 形式（Event.color 存这个）
  static const eventPaletteArgb = <int>[
    0xFF4A90D9,
    0xFF50C878,
    0xFFF5A623,
    0xFFE74C3C,
    0xFF9B59B6,
    0xFF34495E,
  ];

  /// 亮色高明度、低饱和浅色底（白底透出淡淡色彩感，同时兼容历史 8 色数据）。
  static const lightBlockFills = <int, Color>{
    0xFF4A90D9: Color(0xFFE8F0FE), // 兼容旧默认蓝 -> Google Calendar 主蓝浅容器
    0xFF1A73E8: Color(0xFFE8F0FE),
    0xFF50C878: Color(0xFFF2FBF5),
    0xFFF5A623: Color(0xFFFFF8EB),
    0xFFE74C3C: Color(0xFFFFF3F2),
    0xFF9B59B6: Color(0xFFF8F2FC),
    0xFF34495E: Color(0xFFF3F5F8),
    // 历史色兼容兜底
    0xFF1ABC9C: Color(0xFFF0FAF8),
    0xFFE67E22: Color(0xFFFFF5EC),
  };

  /// 亮色浅色同色系微边框。
  static const lightBlockRings = <int, Color>{
    0xFF4A90D9: Color(0xFFD2E3FC),
    0xFF1A73E8: Color(0xFFD2E3FC),
    0xFF50C878: Color(0xFFCDEFD9),
    0xFFF5A623: Color(0xFFFBE4BD),
    0xFFE74C3C: Color(0xFFFAD7D3),
    0xFF9B59B6: Color(0xFFE9D8F2),
    0xFF34495E: Color(0xFFD8DFE8),
    // 历史色兼容兜底
    0xFF1ABC9C: Color(0xFFC7EDE4),
    0xFFE67E22: Color(0xFFFADCC4),
  };

  /// 亮色选中/编辑外边框：同色系加深一档。
  static const lightSelectedBorders = <int, Color>{
    0xFF4A90D9: Color(0xFF1A73E8),
    0xFF1A73E8: Color(0xFF174EA6),
    0xFF50C878: Color(0xFF2D9A56),
    0xFFF5A623: Color(0xFFD4840A),
    0xFFE74C3C: Color(0xFFC63628),
    0xFF9B59B6: Color(0xFF7D3C98),
    0xFF34495E: Color(0xFF243444),
    // 历史色兼容兜底
    0xFF1ABC9C: Color(0xFF148F77),
    0xFFE67E22: Color(0xFFBA6216),
  };

  /// 暗色选中/编辑外边框：同色系提亮一档。
  static const darkSelectedBorders = <int, Color>{
    0xFF4A90D9: Color(0xFF8CC4FF),
    0xFF50C878: Color(0xFF7BE5A0),
    0xFFF5A623: Color(0xFFFFCA6B),
    0xFFE74C3C: Color(0xFFFF8F82),
    0xFF9B59B6: Color(0xFFD49EEB),
    0xFF34495E: Color(0xFFA3BEDB),
    // 历史色兼容兜底
    0xFF1ABC9C: Color(0xFF6FE3CC),
    0xFFE67E22: Color(0xFFFFAE6B),
  };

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

  static Color lightFillFor(Color c) {
    final exact = lightBlockFills[c.toARGB32()];
    if (exact != null) return exact;
    return Color.lerp(Colors.white, c, 0.08)!;
  }

  static Color lightRingFor(Color c) {
    final exact = lightBlockRings[c.toARGB32()];
    if (exact != null) return exact;
    return Color.lerp(Colors.white, c, 0.24)!;
  }

  static Color selectedBorderFor(Color c, {required bool dark}) {
    final argb = c.toARGB32();
    if (dark) {
      final exact = darkSelectedBorders[argb];
      if (exact != null) return exact;
      final hsl = HSLColor.fromColor(c);
      return hsl.withLightness(hsl.lightness.clamp(0.70, 0.82)).toColor();
    }
    final exact = lightSelectedBorders[argb];
    if (exact != null) return exact;
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness((hsl.lightness - 0.12).clamp(0.18, 0.65)).toColor();
  }

  /// 非色板色兜底：同色相把 HSL 亮度压到 .52，保证白字对比够。
  static Color darkFillFor(Color c) {
    final exact = darkBlockFills[c.toARGB32()];
    if (exact != null) return exact;
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness(hsl.lightness.clamp(0.0, 0.52)).toColor();
  }

  /// 参考视频原版左侧栏配色：清透糖果/马卡龙卡片底与同色相圆形图标底盒（亮色）。
  static const sidebarAllFill = Color(0xFFE4F0F0);
  static const sidebarAllIconBg = Color(0xFFC9DFDF);
  static const sidebarUnassignedFill = Color(0xFFE3ECF6);
  static const sidebarUnassignedIconBg = Color(0xFFC7D7E9);
  static const sidebarSelectedBorder = Color(0xFF1F3B36);

  static const sidebarClassicFills = <int, Color>{
    0xFF4A90D9: Color(0xFFA4E9F8), // 蓝（清透水青蓝）
    0xFF50C878: Color(0xFFB6F0CE), // 绿（清透薄荷青绿）
    0xFFF5A623: Color(0xFFFFE3AC), // 黄/橙（清透奶油杏黄）
    0xFFE74C3C: Color(0xFFFCCCD3), // 红（清透樱花粉）
    0xFF9B59B6: Color(0xFFE3CBFA), // 紫（清透丁香淡紫）
    0xFF34495E: Color(0xFFD5E2EE), // 深灰（清透雾霾浅蓝灰）
    // 历史色兼容兜底
    0xFF1ABC9C: Color(0xFFB2EFE3),
    0xFFE67E22: Color(0xFFFDD6B5),
  };

  static const sidebarClassicIconBgs = <int, Color>{
    0xFF4A90D9: Color(0xFF74D3EA),
    0xFF50C878: Color(0xFF82DCA8),
    0xFFF5A623: Color(0xFFF7CA72),
    0xFFE74C3C: Color(0xFFF49DA9),
    0xFF9B59B6: Color(0xFFC9A4F0),
    0xFF34495E: Color(0xFFB2C6D8),
    // 历史色兼容兜底
    0xFF1ABC9C: Color(0xFF7EDBCD),
    0xFFE67E22: Color(0xFFF3B37F),
  };

  static Color sidebarClassicFillFor(Color c) {
    final exact = sidebarClassicFills[c.toARGB32()];
    if (exact != null) return exact;
    return Color.lerp(Colors.white, c, 0.34)!;
  }

  static Color sidebarClassicIconBgFor(Color c) {
    final exact = sidebarClassicIconBgs[c.toARGB32()];
    if (exact != null) return exact;
    return Color.lerp(Colors.white, c, 0.54)!;
  }

  /// 统一解析分类叠层卡片与激活胶囊的亮/暗双主题视觉配方。
  static ({
    Color fill,
    Color border,
    double borderWidth,
    Color iconBg,
    BoxShape iconShape,
    Color iconColor,
    Color textColor,
  })
  resolveDeckVisual({
    required DeckColorStyle style,
    required Color? accent,
    required bool dark,
    required bool selected,
    required ColorScheme scheme,
    bool isUnassigned = false,
  }) {
    switch (style) {
      case DeckColorStyle.sidebarClassic:
        final textColor = dark
            ? (accent == null ? scheme.onSurface : onPrimary)
            : const Color(0xFF1A1C1E);
        final fill = accent == null
            ? (dark
                  ? (isUnassigned
                        ? scheme.surfaceContainerHigh
                        : scheme.surfaceContainer)
                  : (isUnassigned ? sidebarUnassignedFill : sidebarAllFill))
            : (dark ? darkFillFor(accent) : sidebarClassicFillFor(accent));
        final iconBg = accent == null
            ? (dark
                  ? Colors.white.withValues(alpha: 0.14)
                  : (isUnassigned ? sidebarUnassignedIconBg : sidebarAllIconBg))
            : (dark
                  ? Colors.white.withValues(alpha: 0.18)
                  : sidebarClassicIconBgFor(accent));
        final border = selected
            ? (dark ? Colors.white : sidebarSelectedBorder)
            : (dark
                  ? scheme.outlineVariant.withValues(alpha: 0.30)
                  : Colors.white.withValues(alpha: 0.45));
        return (
          fill: fill,
          border: border,
          borderWidth: selected ? 1.6 : 0.8,
          iconBg: iconBg,
          iconShape: BoxShape.circle,
          iconColor: textColor,
          textColor: textColor,
        );
      case DeckColorStyle.softPastel:
        final textColor = accent == null
            ? scheme.onSurface
            : (dark ? onPrimary : const Color(0xFF1A1C1E));
        final fill = accent == null
            ? (dark
                  ? (isUnassigned
                        ? scheme.surfaceContainerHigh
                        : scheme.surfaceContainer)
                  : (isUnassigned ? const Color(0xFFF0F2F6) : Colors.white))
            : (dark
                  ? darkFillFor(accent)
                  : Color.lerp(Colors.white, accent, 0.24)!);
        final iconBg = dark
            ? Colors.white.withValues(alpha: 0.14)
            : Colors.white.withValues(alpha: 0.78);
        final border = selected
            ? (dark ? Colors.white : const Color(0xFF1A1C1E))
            : scheme.outlineVariant.withValues(alpha: dark ? 0.35 : 0.45);
        return (
          fill: fill,
          border: border,
          borderWidth: selected ? 1.8 : 0.8,
          iconBg: iconBg,
          iconShape: BoxShape.rectangle,
          iconColor: textColor,
          textColor: textColor,
        );
      case DeckColorStyle.accentBorder:
        final textColor = accent == null
            ? scheme.onSurface
            : (dark ? onPrimary : const Color(0xFF1A1C1E));
        final fill = accent == null
            ? (dark
                  ? (isUnassigned
                        ? scheme.surfaceContainerHigh
                        : scheme.surfaceContainer)
                  : (isUnassigned ? const Color(0xFFF0F2F6) : Colors.white))
            : (dark
                  ? darkFillFor(accent)
                  : Color.lerp(Colors.white, accent, 0.22)!);
        final iconBg = dark
            ? Colors.white.withValues(alpha: 0.14)
            : (accent != null
                  ? Colors.white.withValues(alpha: 0.85)
                  : Colors.white.withValues(alpha: 0.78));
        final iconColor = (!dark && accent != null)
            ? selectedBorderFor(accent, dark: false)
            : textColor;
        final border = selected
            ? (dark
                  ? Colors.white
                  : (accent != null
                        ? selectedBorderFor(accent, dark: false)
                        : const Color(0xFF1A1C1E)))
            : (accent != null && !dark
                  ? Color.lerp(Colors.white, accent, 0.48)!
                  : scheme.outlineVariant.withValues(
                      alpha: dark ? 0.35 : 0.45,
                    ));
        return (
          fill: fill,
          border: border,
          borderWidth: selected ? 1.8 : 0.9,
          iconBg: iconBg,
          iconShape: BoxShape.rectangle,
          iconColor: iconColor,
          textColor: textColor,
        );
    }
  }
}
