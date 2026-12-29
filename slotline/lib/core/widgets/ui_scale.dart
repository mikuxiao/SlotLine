import 'package:flutter/material.dart';

import '../constants/app_constants.dart';

/// 方案 A：保留真实屏宽与真实 dp 坐标系，仅对文字做分层限幅缩放。
///
/// 零重建性能优化：
/// - 优先通过细粒度 `MediaQuery.textScalerOf(context)` 仅订阅文字缩放，
///   彻底阻断软键盘升降（`viewInsets` 每帧变化）触发全应用与 `DayViewPage` 重建；
/// - 当系统缩放值已处于合法限幅区间时直接透传 `child`，零多余 `MediaQuery` 包装；
/// - [timelineScope] 返回独立 Widget，避免把 `MediaQuery` 依赖泄露给调用方 `BuildContext`。
class UiScale extends StatelessWidget {
  const UiScale({super.key, this.textScaleMode = 'system', required this.child});

  final String textScaleMode;
  final Widget child;

  /// 将任意 [TextScaler] 换算并限幅到安全文字缩放区间（0.9 ~ 1.30x）
  static double factorOfTextScaler(TextScaler scaler) =>
      (scaler.scale(AppConstants.uiScaleRefFontSize) /
              AppConstants.uiScaleRefFontSize)
          .clamp(AppConstants.textScaleMin, AppConstants.textScaleMax)
          .toDouble();

  /// 画布缩放系数：方案 A 不再对整棵 UI 做画布压缩/拉伸，坐标系恒为 1.0 真实 dp。
  /// 零 InheritedWidget 树遍历，确保拖拽/滚动热路径 O(1) 无开销。
  static double factorOf(BuildContext context) => 1.0;

  /// 当前上下文实际生效的文字缩放倍率（相对基准字号 14sp）。
  static double textScaleOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(AppConstants.uiScaleRefFontSize) /
      AppConstants.uiScaleRefFontSize;

  /// 触控最小命中尺寸：真实 dp 下直接返回标准 48dp。
  static double minTouchTargetOf(BuildContext context) =>
      AppConstants.minTouchTarget;

  /// 屏幕坐标 → 子树 dp 坐标（真实坐标系下恒等映射）。
  static Offset screenToLocal(BuildContext context, Offset global) => global;

  /// 时间轴主舞台局部字号护栏：独立隔离 `BuildContext`，不向调用方泄漏 `MediaQuery` 依赖。
  static Widget timelineScope({
    required BuildContext context,
    required Widget child,
  }) => _TimelineTextScaleScope(child: child);

  TextScaler _resolveTextScaler(TextScaler systemScaler) =>
      switch (textScaleMode) {
        'standard' => TextScaler.noScaling,
        'large' => const TextScaler.linear(AppConstants.textScaleLargeFixed),
        _ => systemScaler.clamp(
          minScaleFactor: AppConstants.textScaleMin,
          maxScaleFactor: AppConstants.textScaleMax,
        ),
      };

  @override
  Widget build(BuildContext context) {
    final systemScaler = MediaQuery.textScalerOf(context);
    final resolvedScaler = _resolveTextScaler(systemScaler);
    // 系统缩放已在安全区间且无需覆写时直接透传，键盘动画期间 0 次顶层重建。
    if (resolvedScaler == systemScaler) {
      return child;
    }
    return _TextScalerOverride(textScaler: resolvedScaler, child: child);
  }
}

class _TimelineTextScaleScope extends StatelessWidget {
  const _TimelineTextScaleScope({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final current = MediaQuery.textScalerOf(context);
    final clamped = current.clamp(
      minScaleFactor: AppConstants.textScaleMin,
      maxScaleFactor: AppConstants.timelineTextScaleMax,
    );
    if (clamped == current) return child;
    return _TextScalerOverride(textScaler: clamped, child: child);
  }
}

class _TextScalerOverride extends StatelessWidget {
  const _TextScalerOverride({required this.textScaler, required this.child});

  final TextScaler textScaler;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(textScaler: textScaler),
      child: child,
    );
  }
}
