import 'package:flutter/material.dart';

import '../constants/app_constants.dart';

/// 方案 A：保留真实屏宽与真实 dp 坐标系，仅对文字做分层限幅缩放。
///
/// - 默认外层按 `textScaleMode` 收敛文字倍率（跟随系统时限幅在 0.9 ~ 1.30x），
///   避免系统超高字体倍率（如 1.6x）把窄屏挤成“手表宽度”或撑爆按钮；
/// - 时间轴主舞台可通过 [timelineScope] 进一步收敛到 1.15x，保证短块档位稳定。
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
  /// 通过依赖 [_UiScaleScope] 确保文字模式切换时相关监听方能感知重建。
  static double factorOf(BuildContext context) {
    context.dependOnInheritedWidgetOfExactType<_UiScaleScope>();
    return 1.0;
  }

  /// 当前上下文实际生效的文字缩放倍率（相对基准字号 14sp）。
  static double textScaleOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(AppConstants.uiScaleRefFontSize) /
      AppConstants.uiScaleRefFontSize;

  /// 触控最小命中尺寸：真实 dp 下直接返回标准 48dp。
  static double minTouchTargetOf(BuildContext context) =>
      AppConstants.minTouchTarget;

  /// 屏幕坐标 → 子树 dp 坐标（真实坐标系下恒等映射）。
  static Offset screenToLocal(BuildContext context, Offset global) =>
      global / factorOf(context);

  /// 时间轴主舞台局部字号护栏：在当前生效文字缩放的基础上进一步限幅至 0.9 ~ 1.15x。
  static Widget timelineScope({
    required BuildContext context,
    required Widget child,
  }) {
    final mq = MediaQuery.of(context);
    final clamped = mq.textScaler.clamp(
      minScaleFactor: AppConstants.textScaleMin,
      maxScaleFactor: AppConstants.timelineTextScaleMax,
    );
    return MediaQuery(
      data: mq.copyWith(textScaler: clamped),
      child: child,
    );
  }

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
    final mq = MediaQuery.of(context);
    final resolvedScaler = _resolveTextScaler(mq.textScaler);
    final effectiveTextScale =
        resolvedScaler.scale(AppConstants.uiScaleRefFontSize) /
        AppConstants.uiScaleRefFontSize;

    return _UiScaleScope(
      textScale: effectiveTextScale,
      child: MediaQuery(
        data: mq.copyWith(textScaler: resolvedScaler),
        child: child,
      ),
    );
  }
}

class _UiScaleScope extends InheritedWidget {
  const _UiScaleScope({required this.textScale, required super.child});

  final double textScale;

  @override
  bool updateShouldNotify(_UiScaleScope oldWidget) =>
      oldWidget.textScale != textScale;
}
