import 'package:flutter/material.dart';

import '../widgets/swipe_right_back_scope.dart';

/// 应用级统一动效时长与缓动曲线标准。
///
/// 遵循 Material 3 Motion 规范：所有页面切换、面板弹出与状态指示器
/// 统一复用此处的常量与无障碍减动画解析函数。
abstract final class AppMotion {
  /// 微交互、指示器与图标切换（140ms）。
  static const Duration fast = Duration(milliseconds: 140);

  /// 浮动面板、弹窗与局部过渡（220ms）。
  static const Duration medium = Duration(milliseconds: 220);

  /// 子视图、文件夹层级与弹层页内切换（260ms）。
  static const Duration subPageSlide = Duration(milliseconds: 260);

  /// 主页面与路由级整页横向滑移（300ms）。
  static const Duration pageSlide = Duration(milliseconds: 300);

  /// 入场缓动曲线（Emphasized Decelerate）。
  static const Curve emphasized = Curves.easeOutCubic;

  /// 整页滑动标准缓动曲线（起步利落、停靠柔滑）。
  static const Curve pageSlideCurve = Cubic(0.22, 1.0, 0.36, 1.0);

  /// 退场缓动曲线（Emphasized Accelerate）。
  static const Curve exit = Curves.easeInCubic;

  /// 当系统开启“减弱动画”或测试禁动画时返回 Duration.zero。
  static Duration resolve(BuildContext context, Duration base) {
    return MediaQuery.disableAnimationsOf(context) ? Duration.zero : base;
  }
}

/// 全应用统一的页面切换动画构建器：
/// - 标准横向整页推入 / 右滑退场 + 下层页面轻微视差左移，与 [SwipeBackPageRoute] 保持一致；
/// - 为框架/第三方或未来新增的普通 `MaterialPageRoute` 自动提供丝滑横滑转场与无气泡右滑返回。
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
    final swipeableChild =
        (!route.isFirst &&
            !route.fullscreenDialog &&
            route is! SwipeBackPageRoute)
        ? SwipeRightBackScope(
            translateFactor: 0,
            onSwipeBack: () {
              if (!route.isCurrent) return false;
              return Navigator.of(context).maybePop();
            },
            child: child,
          )
        : child;

    if (MediaQuery.disableAnimationsOf(context)) {
      return swipeableChild;
    }

    final nav = Navigator.maybeOf(context);
    if (nav == null) {
      return _AppRouteSlideTransition(
        animation: animation,
        secondaryAnimation: secondaryAnimation,
        isFirst: route.isFirst,
        fullscreenDialog: route.fullscreenDialog,
        linearTransition: false,
        child: swipeableChild,
      );
    }
    return ValueListenableBuilder<bool>(
      valueListenable: nav.userGestureInProgressNotifier,
      builder: (context, inProgress, builtChild) {
        return _AppRouteSlideTransition(
          animation: animation,
          secondaryAnimation: secondaryAnimation,
          isFirst: route.isFirst,
          fullscreenDialog: route.fullscreenDialog,
          linearTransition: inProgress,
          child: builtChild!,
        );
      },
      child: swipeableChild,
    );
  }
}

class _AppRouteSlideTransition extends StatefulWidget {
  const _AppRouteSlideTransition({
    required this.animation,
    required this.secondaryAnimation,
    required this.isFirst,
    required this.fullscreenDialog,
    required this.linearTransition,
    required this.child,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final bool isFirst;
  final bool fullscreenDialog;
  final bool linearTransition;
  final Widget child;

  @override
  State<_AppRouteSlideTransition> createState() =>
      _AppRouteSlideTransitionState();
}

class _AppRouteSlideTransitionState extends State<_AppRouteSlideTransition> {
  CurvedAnimation? _primaryCurved;
  CurvedAnimation? _secondaryCurved;
  late Animation<double> _primaryEffective;
  late Animation<double> _secondaryEffective;
  late Animation<Offset> _primaryOffset;
  late Animation<Offset> _secondaryOffset;
  late Animation<double> _lightScrimOpacity;
  late Animation<double> _darkScrimOpacity;
  bool _primaryAnimating = false;
  bool _secondaryActive = false;

  static final _lightScrimTween = Tween<double>(begin: 0.0, end: 0.06);
  static final _darkScrimTween = Tween<double>(begin: 0.0, end: 0.16);
  static const _edgeShadowDecoration = BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.centerRight,
      end: Alignment.centerLeft,
      colors: <Color>[Color(0x24000000), Colors.transparent],
    ),
  );

  @override
  void initState() {
    super.initState();
    _setupAnimations();
  }

  @override
  void didUpdateWidget(covariant _AppRouteSlideTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation ||
        oldWidget.secondaryAnimation != widget.secondaryAnimation ||
        oldWidget.fullscreenDialog != widget.fullscreenDialog ||
        oldWidget.linearTransition != widget.linearTransition) {
      oldWidget.animation.removeStatusListener(_onPrimaryStatus);
      oldWidget.secondaryAnimation.removeStatusListener(_onSecondaryStatus);
      _disposeCurves();
      _setupAnimations();
    }
  }

  void _onPrimaryStatus(AnimationStatus status) {
    final active =
        status == AnimationStatus.forward || status == AnimationStatus.reverse;
    if (active != _primaryAnimating && mounted) {
      setState(() => _primaryAnimating = active);
    }
  }

  void _onSecondaryStatus(AnimationStatus status) {
    final active = status != AnimationStatus.dismissed;
    if (active != _secondaryActive && mounted) {
      setState(() => _secondaryActive = active);
    }
  }

  void _disposeCurves() {
    _primaryCurved?.dispose();
    _primaryCurved = null;
    _secondaryCurved?.dispose();
    _secondaryCurved = null;
  }

  void _setupAnimations() {
    widget.animation.addStatusListener(_onPrimaryStatus);
    widget.secondaryAnimation.addStatusListener(_onSecondaryStatus);
    final pStatus = widget.animation.status;
    _primaryAnimating =
        pStatus == AnimationStatus.forward ||
        pStatus == AnimationStatus.reverse;
    _secondaryActive =
        widget.secondaryAnimation.status != AnimationStatus.dismissed;

    if (widget.linearTransition) {
      _primaryEffective = widget.animation;
      _secondaryEffective = widget.secondaryAnimation;
    } else {
      _primaryCurved = CurvedAnimation(
        parent: widget.animation,
        curve: AppMotion.pageSlideCurve,
        reverseCurve: AppMotion.pageSlideCurve.flipped,
      );
      _secondaryCurved = CurvedAnimation(
        parent: widget.secondaryAnimation,
        curve: AppMotion.pageSlideCurve,
        reverseCurve: AppMotion.pageSlideCurve.flipped,
      );
      _primaryEffective = _primaryCurved!;
      _secondaryEffective = _secondaryCurved!;
    }
    _primaryOffset = Tween<Offset>(
      begin: widget.fullscreenDialog
          ? const Offset(0, 0.14)
          : const Offset(1.0, 0),
      end: Offset.zero,
    ).animate(_primaryEffective);
    _secondaryOffset = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(-0.24, 0),
    ).animate(_secondaryEffective);
    _lightScrimOpacity = _lightScrimTween.animate(_secondaryEffective);
    _darkScrimOpacity = _darkScrimTween.animate(_secondaryEffective);
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onPrimaryStatus);
    widget.secondaryAnimation.removeStatusListener(_onSecondaryStatus);
    _disposeCurves();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.fullscreenDialog) {
      return SlideTransition(
        position: _primaryOffset,
        child: FadeTransition(
          opacity: _primaryEffective,
          child: RepaintBoundary(child: widget.child),
        ),
      );
    }

    final showScrim = _secondaryActive || widget.linearTransition;
    final showEdgeShadow =
        !widget.isFirst && (_primaryAnimating || widget.linearTransition);

    Widget content = RepaintBoundary(child: widget.child);
    if (showScrim || showEdgeShadow) {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      content = Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: <Widget>[
          content,
          if (showScrim)
            Positioned.fill(
              child: IgnorePointer(
                child: FadeTransition(
                  opacity: isDark ? _darkScrimOpacity : _lightScrimOpacity,
                  child: const ColoredBox(color: Colors.black),
                ),
              ),
            ),
          if (showEdgeShadow)
            Positioned(
              top: 0,
              bottom: 0,
              left: -14,
              width: 14,
              child: IgnorePointer(
                child: FadeTransition(
                  opacity: _primaryEffective,
                  child: const DecoratedBox(decoration: _edgeShadowDecoration),
                ),
              ),
            ),
        ],
      );
    }

    if (!widget.isFirst) {
      content = SlideTransition(position: _primaryOffset, child: content);
    }

    return SlideTransition(position: _secondaryOffset, child: content);
  }
}
