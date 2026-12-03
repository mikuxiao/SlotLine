/// 外观与交互常量唯一入口（§9.2 / §9.3）。
/// 改数值只动这里，Widget 不得硬编码颜色与间距。
class AppConstants {
  const AppConstants._();

  // 手势
  static const longPressDragDuration = Duration(milliseconds: 200); // D8
  static const dragCopyScale = 1.05; // §8.5 浮层副本
  static const dragSourceOpacity = 0.4; // §8.5 原块压淡
  static const dragBubbleGap = 6.0; // 气泡与副本间距
  static const crossDayHoverDuration = Duration(milliseconds: 300); // D12
  static const snapSettleDuration = Duration(milliseconds: 150); // §8.5
  static const weekSnapDuration = Duration(milliseconds: 220); // D47 周条吸附到中心格
  static const navIndicatorDuration = Duration(
    milliseconds: 180,
  ); // D57 下划线滑到当前项
  static const undoSnackbarDuration = Duration(seconds: 3); // §7.2
  static const backToNowSettleDelay = Duration(milliseconds: 150); // D40 滚停判定
  static const backToNowFadeIn = Duration(milliseconds: 120);
  static const backToNowFadeOut = Duration(milliseconds: 90);

  // 时间
  static const minEventMinutes = 5; // §11.3
  static const minutesPerDay = 1440;
  static const defaultDurationMinutes = 60; // D50（取代 D7 的 30min 默认）

  // 密度（§11.1：hourHeight = baseHourHeight × zoomLevel）
  static const baseHourHeight = 60.0;
  static const minZoom = 0.5;
  static const maxZoom = 3.5; // D76：210dp/时，10 分钟格高 35dp
  static const defaultZoom = 1.17; // ≈70dp/时（D39→D44）
  static const denseZoom = 0.38; // ≈23dp/时，整日铺满
  static const minHeightPerMinute = denseZoom * baseHourHeight / 60; // 库缩放下限
  static const offScrollHoursBeforeNow = 2; // 打开时滚到「当前时刻 − 2h」

  // 吸附
  static const fixedSnapMinutes = 30; // D29 出厂默认
  static const snapGranularityOptions = <int>[5, 10, 15, 30];

  // 整体 UI 缩放（历史兼容常量，供旧测试/调用点引用）
  static const uiScaleRefFontSize = 14.0; // 线性缩放参照字号＝记录块标题 14sp
  static const uiScaleMin = 0.9;
  static const uiScaleMax = 1.8; // 手机实测 font_scale＝1.6

  // 方案 A：保住真实屏宽，仅对文字做分层限幅缩放
  static const textScaleMin = 0.9;
  static const textScaleMax = 1.30; // 普通页面 / 弹层 / 列表 / 设置安全上限
  static const timelineTextScaleMax = 1.15; // 日视图时间轴（短块与刻度）上限
  static const textScaleLargeFixed = 1.20; // 设置页「偏大」固定倍率

  // 布局尺寸（§9.2）
  static const timeAxisWidth = 52.0; // Q31 收口
  static const weekStripHeight =
      74.0; // D58＝3 顶垫 ＋ 24 月份行（左角让给抽屉入口）＋ 46 周条 ＋ 1 分隔线
  static const weekMonthTopPad = 3.0;
  static const weekMonthBottomPad = 0.0;
  static const weekMonthRowHeight = 24.0; // D58：10sp「10月」行独立成带，左上角入口按整带走
  static const drawerMenuIconSize = 20.0; // D52 左上角抽屉入口
  static const drawerMenuHitWidth = 44.0;
  static const weekCellWidth = 52.0;
  static const weekCellPadding = 2.0; // 格内左右内边距
  static const weekCellVPadding = 3.0; // 格内上下内边距（行高已含月份行，余量紧）
  static const densityBarWidth = 16.0; // D45③ 记录密度条
  static const densityBarHeight = 3.0;
  static const densityBarRadius = 2.0;
  static const densityBarGap = 3.0; // 日号与密度条间距
  static const todayDotSize = 4.0; // D45③ 今日红点
  static const todayDotOffset = 8.0; // 红点距日号中心（CSS: calc(50% + 8px)）
  static const todayDotTop = 3.0;
  static const todayDotRing = 1.5; // 选中格底是主色，红点要描边才压得住
  static const weekEdgeFadeWidth = 24.0;
  static const bottomNavHeight = 60.0;
  static const navIndicatorWidth = 20.0; // D57 一条横线下滑到当前项（参考 SimpleTime）
  static const navIndicatorHeight = 2.0;
  static const navIndicatorBottom = 6.0;
  static const edgeHotZone = 12.0; // D9
  static const crossDayZoneWidth = 40.0; // D12
  static const crossDayZoneAlpha = 0.15; // §12.4 皮＝secondary 15% 底
  static const crossDayZoneHoverAlpha = 0.28; // 手指停在区内＝加深，提示计时中
  static const crossDayZoneChevronSize = 20.0; // §12.4 chevron 指向翻页方向
  static const dragAutoScrollZone = 28.0; // 上下边缘自动滚动热区高度（避开正常半小时内短距调整）
  static const dragAutoScrollMinSpeed = 140.0; // 热区入口速度（dp/s）
  static const dragAutoScrollMaxSpeed = 640.0; // 贴边最高滚动速度（dp/s）
  static const dragAutoScrollZoneAlpha = 0.16; // 边缘自动滚动渐变提示透明度
  static const minEventWidth = 40.0; // §6.3 OverlapGroup
  static const minTouchTarget = 48.0;
  static const maxOverlapColumns = 3; // D11

  // 记录块（D42）
  static const blockRadius = 8.0;
  static const blockRadiusTiny = 6.0; // 17–26.5dp 单行档
  static const blockRadiusSliver = 4.0; // <17dp 色条
  static const blockStripeWidth = 3.0;
  static const blockRingWidth = 1.0;
  static const blockLightFill = 0.16; // 亮色底＝色 16% 混白
  static const blockSliverFill = 0.55; // 亮色色条底＝色 55% 混白
  static const blockLightRing = 0.34; // 亮色环＝色 34% 混白
  static const blockDarkStripeAlpha = 0.6; // 暗色左条＝white .6
  static const blockPaddingHorizontal = 8.0;
  static const blockPaddingVertical = 4.0;
  static const blockPaddingVerticalTiny = 1.0; // 单行档上下各 1dp
  static const blockTextGap = 6.0; // 标题与时长同行间距
  static const blockGap = 2.0;
  static const blockHorizontalGap = 4.0; // 时间轴并排日程块间隙 4dp

  // Material 3 列表卡片与 8dp 网格规范
  static const cardRadius = 12.0; // 常规列表大卡片圆角 12dp
  static const cardMinHeight = 56.0; // 常规大卡片最小高度 56dp
  static const cardGap = 8.0; // 卡片间垂直间距 8dp
  static const groupGap = 16.0; // 分组间距 16dp
  static const checkCircleSize = 20.0; // 勾选圆圈直径 20dp（20~22dp 规范区间）
  static const hairlineDivider = 0.5; // 顶栏/底栏极细分割线 0.5dp

  // 选中态与顶/底拉伸手柄条（替代块中三点与隐形热区）
  static const resizeBarWidth = 32.0;
  static const resizeBarHeight = 5.0;
  static const resizeBarBorderWidth = 1.5;
  static const resizeHandleHitWidth = 56.0;
  static const resizeHandleOutward = 10.0;
  static const resizeHandleMaxInward = 10.0;
  static const selectedBorderWidth = 2.0;

  // 短块降级阈值（D41/D42，§9.2；备案5 实算：14sp 单行 18.2＋8＝26.2，  // 再加起止行 15＝41.2，12sp 单行 15.6＋2＝17.6）
  static const blockFullHeight = 41.5; // ≥ 标题＋时长同行 ＋ 起止行
  static const blockRangeHeight = 26.5; // ≥ 标题＋时长同行（14sp）
  static const blockTitleOnlyHeight = 17.0; // ≥ 12sp 标题单行，再低＝色条不写字
  static const blockThinHeight = 7.0; // < 细条

  // 碎片色带（D41，算法 §11.4b）
  static const fragMergeMinutes = 20;
  static const fragBandHeight = 12.0;
  static const fragBandHeightDense = 8.0;
  static const fragBandDenseHourHeight = 34.0; // hourHeight 低于此＝23dp 档，色带压到 8dp
  static const fragBandRadius = 3.0;
  static const fragBandGapWidth = 1.5;
  static const fragBandExpandWidth = 14.0;
  static const fragExpandDuration = Duration(milliseconds: 180); // 点按展开/收起

  // 当前时间线（§9.3）
  static const nowTriangleSize = 7.0;
  static const nowCapsuleLeft = 9.0; // 胶囊在刻度列内的左边距
  static const nowCapsuleHeight = 16.0;

  // 内联输入（§8.1，M2／T8）
  static const inlineHandleHeight = 10.0; // 库的上下拉伸热区，只留手势不画皮
  static const inlineBarGap = 8.0; // 输入工具条与导航／键盘的间距

  // BackToNow 双态药丸（D40／§9.2）
  static const backToNowHeight = 34.0;
  static const backToNowRight = 14.0;
  static const backToNowBottom = 78.0; // ＝导航 60 ＋ 8
  static const backToNowHitPadding = 6.0; // 命中区外扩
  static const backToNowNowGap = 0.33; // 回现在后，时间线落在视口上 1/3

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
