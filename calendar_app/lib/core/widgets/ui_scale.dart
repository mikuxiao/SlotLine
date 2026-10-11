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
        );
      },
    );
  }
}
