import 'package:flutter/material.dart';

/// 应用级统一动效时长与缓动曲线标准。
///
/// 遵循 Material 3 Motion 规范：所有页面切换、面板弹出与状态指示器
/// 统一复用此处的常量与无障碍减动画解析函数。
abstract final class AppMotion {
  /// 微交互、指示器与图标切换（140ms）。
  static const Duration fast = Duration(milliseconds: 140);

  /// 浮动面板、弹窗与页面转场（220ms）。
  static const Duration medium = Duration(milliseconds: 220);

  /// 入场缓动曲线（Emphasized Decelerate）。
  static const Curve emphasized = Curves.easeOutCubic;

  /// 退场缓动曲线（Emphasized Accelerate）。
  static const Curve exit = Curves.easeInCubic;

  /// 当系统开启“减弱动画”或测试禁动画时返回 Duration.zero。
  static Duration resolve(BuildContext context, Duration base) {
    return MediaQuery.disableAnimationsOf(context) ? Duration.zero : base;
  }
}

/// 全应用统一的页面切换动画构建器（轻微纵向淡入位移）。
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    final curved = CurvedAnimation(
      parent: animation,
      curve: AppMotion.emphasized,
      reverseCurve: AppMotion.exit,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.04),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}
