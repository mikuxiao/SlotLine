/// 外观与交互常量唯一入口（§9.2 / §9.3）。
/// 改数值只动这里，Widget 不得硬编码颜色与间距。
class AppConstants {
  const AppConstants._();

  // 手势
  static const longPressDragDuration = Duration(milliseconds: 200); // D8
  static const crossDayHoverDuration = Duration(milliseconds: 300); // D12
  static const snapSettleDuration = Duration(milliseconds: 150); // §8.5
  static const undoSnackbarDuration = Duration(seconds: 3); // §7.2
  static const backToNowSettleDelay = Duration(milliseconds: 150); // D40 滚停判定
  static const backToNowFadeIn = Duration(milliseconds: 120);
  static const backToNowFadeOut = Duration(milliseconds: 90);

  // 时间
  static const minEventMinutes = 5; // §11.3
  static const minutesPerDay = 1440;
  static const defaultDurationMinutes = 30; // D7

  // 密度（§11.1：hourHeight = baseHourHeight × zoomLevel）
  static const baseHourHeight = 60.0;
  static const minZoom = 0.5;
  static const maxZoom = 2.5;
  static const defaultZoom = 1.17; // ≈70dp/时（D39→D44）
  static const denseZoom = 0.38; // ≈23dp/时，整日铺满
  static const offScrollHoursBeforeNow = 2; // 打开时滚到「当前时刻 − 2h」

  // 吸附
  static const fixedSnapMinutes = 30; // D29 出厂默认
  static const snapGranularityOptions = <int>[5, 10, 15, 30];

  // 布局尺寸（§9.2）
  static const timeAxisWidth = 52.0; // Q31 收口
  static const weekStripHeight = 62.0;
  static const weekCellWidth = 52.0;
  static const bottomNavHeight = 60.0;
  static const bottomNavItemWidth = 82.0;
  static const edgeHotZone = 12.0; // D9
  static const crossDayZoneWidth = 40.0; // D12
  static const minEventWidth = 40.0; // §6.3 OverlapGroup
  static const minTouchTarget = 48.0;
  static const maxOverlapColumns = 3; // D11

  // 记录块（D42）
  static const blockRadius = 8.0;
  static const blockStripeWidth = 3.0;
  static const blockRingWidth = 1.0;
  static const blockLightFill = 0.16; // 亮色底＝色 16% 混白
  static const blockLightRing = 0.34; // 亮色环＝色 34% 混白
  static const blockDarkStripeAlpha = 0.6; // 暗色左条＝white .6

  // 短块降级阈值（D41/D42，§9.2）
  static const blockFullHeight = 41.5; // ≥ 全信息（标题＋时长／起止两行）
  static const blockRangeHeight = 26.5; // ≥ 标题＋时长
  static const blockTitleOnlyHeight = 17.0; // ≥ 12sp 标题单行
  static const blockThinHeight = 7.0; // < 细条

  // 碎片色带（D41，算法 §11.4b）
  static const fragMergeMinutes = 20;
  static const fragBandHeight = 12.0;
  static const fragBandHeightDense = 8.0;
  static const fragBandRadius = 3.0;
  static const fragBandGapWidth = 1.5;
  static const fragBandExpandWidth = 14.0;

  // 热区不渲染阈值（§十：块高 < 3×12dp 不给拉伸热区）
  static const resizeHandleMinHeight = 36.0;

  // 间距简写（同 AppSpace，供常量表内引用）
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
}

/// 间距阶梯（§9.2）
class AppSpace {
  const AppSpace._();

  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
}

/// 圆角（§9.2）
class AppRadius {
  const AppRadius._();

  static const event = 8.0;
  static const input = 8.0;
}
