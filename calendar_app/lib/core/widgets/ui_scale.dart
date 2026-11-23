import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../constants/app_constants.dart';

/// 系统字体放大 → 整棵 UI 等比放大（用户口径：不只字变大，块、周条、刻度一起变大）。
///
/// 做法＝在外壳把子树按 font_scale 放大，同时把子树的 dp 坐标系等比缩小，
/// 于是备案5 的相对比例（17／26.5／41.5dp 短块档位、52dp 刻度列、62dp 周条）原样保持，
/// 不需要重算任何常量。子树内部仍锁 [TextScaler.noScaling]，缩放只在这一处发生。
class UiScale extends StatelessWidget {
  const UiScale({super.key, required this.child});

  final Widget child;

  /// 系统字体缩放系数，限幅后即为整棵 UI 的缩放系数
  static double factorOfTextScaler(TextScaler scaler) =>
      (scaler.scale(AppConstants.uiScaleRefFontSize) /
              AppConstants.uiScaleRefFontSize)
          .clamp(AppConstants.uiScaleMin, AppConstants.uiScaleMax)
          .toDouble();

  /// 子树内的实际缩放系数（无 UiScale＝1）。
  ///
  /// 原点相同（都＝屏幕左上角）但单位不同：[localToGlobal]、指针 `position` 出来的是**屏幕**
  /// 坐标，子树里的布局值（块矩形、heightPerMinute、Positioned）是**子树 dp**＝屏幕 ÷ 本系数。
  /// 两者混用就会在 font_scale 1.6 的手机上差出 1.6 倍——拖拽浮层不跟手就是这么来的（D54）。
  static double factorOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_UiScaleScope>()?.factor ??
      1.0;

  static double minTouchTargetOf(BuildContext context) =>
      math.max(48, 48 / factorOf(context));

  /// 屏幕坐标 → 子树 dp 坐标
  static Offset screenToLocal(BuildContext context, Offset global) =>
      global / factorOf(context);

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final scale = factorOfTextScaler(mq.textScaler);

    return LayoutBuilder(
      builder: (context, constraints) {
        // 子树拿到的尺寸／安全区／键盘高都要除以 scale，否则物理高度被放大两遍
        final size = Size(
          constraints.maxWidth / scale,
          constraints.maxHeight / scale,
        );
        // 不能用 Transform＋SizedBox：父级给的是 tight 约束，子层缩不到 size，
        // 结果整棵子树按 800dp 布局再乘 scale，直接溢出。
        // FittedBox 给子层无界约束、自身铺满，缩放比例正好＝scale。
        return FittedBox(
          fit: BoxFit.fill,
          alignment: Alignment.topLeft,
          child: _UiScaleScope(
            factor: scale,
            child: MediaQuery(
              data: mq.copyWith(
                size: size,
                padding: mq.padding / scale,
                viewPadding: mq.viewPadding / scale,
                viewInsets: mq.viewInsets / scale,
                textScaler: TextScaler.noScaling,
              ),
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _UiScaleScope extends InheritedWidget {
  const _UiScaleScope({required this.factor, required super.child});

  final double factor;

  @override
  bool updateShouldNotify(_UiScaleScope oldWidget) =>
      oldWidget.factor != factor;
}
