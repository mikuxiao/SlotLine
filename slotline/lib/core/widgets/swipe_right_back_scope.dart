import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_motion.dart';

/// 右滑返回前置回调：返回 `true` 允许弹出返回，返回 `false` 中止返回并弹回原位。
typedef SwipeBackWillPopCallback = Future<bool> Function();

/// 仅响应向右滑动（左 → 右）的水平拖拽识别器。
///
/// 当检测到明确的向左移动（`< -touchSlop`）时立即主动弃权退出手势竞技场，
/// 确保绝不干扰 `Slidable` 左滑删除、横向列表、滑杆、月历翻页等既有手势。
class _RightSwipeGestureRecognizer extends HorizontalDragGestureRecognizer {
  _RightSwipeGestureRecognizer({super.debugOwner}) {
    // 严格等手指明确向右越过 touchSlop 后才触发拖拽，避免在无竞争手势的空白/顶栏区域单击就提前进入拖拽态。
    onlyAcceptDragOnThreshold = true;
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final slop = computeHitSlop(pointerDeviceKind, gestureSettings);
    if (globalDistanceMoved < -slop) {
      resolve(GestureDisposition.rejected);
      return false;
    }
    return globalDistanceMoved > slop;
  }
}

/// 支持「全屏任意非横滚区域 1:1 跟手右滑返回」的页面路由。
///
/// - 静止态维持 `opaque = true`，零额外渲染开销；
/// - 右滑拖动瞬间通知 `Navigator.didStartUserGesture()`，平滑露出真实的上一页（无黑边、无假底衬、无悬浮气泡）；
/// - 页面可通过 [setSwipeBackHandler] 挂载自定义右滑前逻辑（例如编辑页右滑时先自动保存再弹出）。
class SwipeBackPageRoute<T> extends PageRoute<T> {
  SwipeBackPageRoute({
    required this.builder,
    super.settings,
    this.maintainState = true,
    super.fullscreenDialog = false,
    this.distanceThresholdPx = 48.0,
    this.velocityThresholdPx = 260.0,
    this.swipeAreaKey,
  });

  final WidgetBuilder builder;
  final double distanceThresholdPx;
  final double velocityThresholdPx;
  final Key? swipeAreaKey;

  @override
  final bool maintainState;

  bool _swipeEnabled = true;
  SwipeBackWillPopCallback? _onBeforeSwipePop;

  bool get swipeEnabled => _swipeEnabled;

  AnimationController? get _routeController => controller;

  static SwipeBackPageRoute<dynamic>? maybeOf(BuildContext context) {
    final route = ModalRoute.of(context);
    return route is SwipeBackPageRoute ? route : null;
  }

  void setSwipeBackHandler({
    bool? enabled,
    SwipeBackWillPopCallback? onBeforeSwipePop,
  }) {
    if (enabled != null) _swipeEnabled = enabled;
    _onBeforeSwipePop = onBeforeSwipePop;
  }

  void setSwipeBackEnabled(bool enabled) {
    _swipeEnabled = enabled;
  }

  void clearSwipeBackHandler() {
    _onBeforeSwipePop = null;
    _swipeEnabled = true;
  }

  @override
  Duration get transitionDuration => AppMotion.pageSlide;

  @override
  Duration get reverseTransitionDuration => AppMotion.pageSlide;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => _delegatedTransition;

  static Widget? _delegatedTransition(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    bool allowSnapshotting,
    Widget? child,
  ) {
    if (child == null || MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    final nav = Navigator.maybeOf(context);
    if (nav == null) {
      return _DelegatedParallaxTransition(
        secondaryAnimation: secondaryAnimation,
        linearTransition: false,
        child: child,
      );
    }
    return ValueListenableBuilder<bool>(
      valueListenable: nav.userGestureInProgressNotifier,
      builder: (context, inProgress, builtChild) {
        return _DelegatedParallaxTransition(
          secondaryAnimation: secondaryAnimation,
          linearTransition: inProgress,
          child: builtChild!,
        );
      },
      child: child,
    );
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: builder(context),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final Widget transitioned;
    if (MediaQuery.disableAnimationsOf(context)) {
      transitioned = child;
    } else {
      final nav = Navigator.maybeOf(context);
      if (nav == null) {
        transitioned = _SwipeRouteTransition(
          animation: animation,
          linearTransition: popGestureInProgress,
          child: child,
        );
      } else {
        transitioned = ValueListenableBuilder<bool>(
          valueListenable: nav.userGestureInProgressNotifier,
          builder: (context, inProgress, builtChild) {
            return _SwipeRouteTransition(
              animation: animation,
              linearTransition: inProgress || popGestureInProgress,
              child: builtChild!,
            );
          },
          child: child,
        );
      }
    }

    // 将手势探测层放在 SlideTransition 外层，确保拖动期间全屏命中范围稳定不漂移。
    return _RouteSwipeBackDetector<T>(
      route: this,
      gestureKey: swipeAreaKey,
      child: transitioned,
    );
  }
}

class _DelegatedParallaxTransition extends StatefulWidget {
  const _DelegatedParallaxTransition({
    required this.secondaryAnimation,
    required this.linearTransition,
    required this.child,
  });

  final Animation<double> secondaryAnimation;
  final bool linearTransition;
  final Widget child;

  @override
  State<_DelegatedParallaxTransition> createState() =>
      _DelegatedParallaxTransitionState();
}

class _DelegatedParallaxTransitionState
    extends State<_DelegatedParallaxTransition> {
  CurvedAnimation? _curved;
  late Animation<double> _effective;
  late Animation<Offset> _position;
  late Animation<double> _lightScrimOpacity;
  late Animation<double> _darkScrimOpacity;
  bool _inTransition = false;

  static final _lightScrimTween = Tween<double>(begin: 0.0, end: 0.06);
  static final _darkScrimTween = Tween<double>(begin: 0.0, end: 0.16);

  @override
  void initState() {
    super.initState();
    _setupAnimation();
  }

  @override
  void didUpdateWidget(covariant _DelegatedParallaxTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.secondaryAnimation != widget.secondaryAnimation ||
        oldWidget.linearTransition != widget.linearTransition) {
      oldWidget.secondaryAnimation.removeStatusListener(_onStatusChanged);
      _curved?.dispose();
      _curved = null;
      _setupAnimation();
    }
  }

  void _onStatusChanged(AnimationStatus status) {
    final active = status != AnimationStatus.dismissed;
    if (active != _inTransition && mounted) {
      setState(() => _inTransition = active);
    }
  }

  void _setupAnimation() {
    widget.secondaryAnimation.addStatusListener(_onStatusChanged);
    _inTransition =
        widget.secondaryAnimation.status != AnimationStatus.dismissed;
    if (widget.linearTransition) {
      _effective = widget.secondaryAnimation;
    } else {
      _curved = CurvedAnimation(
        parent: widget.secondaryAnimation,
        curve: AppMotion.pageSlideCurve,
        reverseCurve: AppMotion.pageSlideCurve.flipped,
      );
      _effective = _curved!;
    }
    _position = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(-0.24, 0.0),
    ).animate(_effective);
    _lightScrimOpacity = _lightScrimTween.animate(_effective);
    _darkScrimOpacity = _darkScrimTween.animate(_effective);
  }

  @override
  void dispose() {
    widget.secondaryAnimation.removeStatusListener(_onStatusChanged);
    _curved?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = RepaintBoundary(child: widget.child);
    if (!_inTransition) return content;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SlideTransition(
      position: _position,
      transformHitTests: false,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          content,
          Positioned.fill(
            child: IgnorePointer(
              child: FadeTransition(
                opacity: isDark ? _darkScrimOpacity : _lightScrimOpacity,
                child: const ColoredBox(color: Colors.black),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SwipeRouteTransition extends StatefulWidget {
  const _SwipeRouteTransition({
    required this.animation,
    required this.linearTransition,
    required this.child,
  });

  final Animation<double> animation;
  final bool linearTransition;
  final Widget child;

  @override
  State<_SwipeRouteTransition> createState() => _SwipeRouteTransitionState();
}

class _SwipeRouteTransitionState extends State<_SwipeRouteTransition> {
  CurvedAnimation? _curved;
  late Animation<double> _effective;
  late Animation<Offset> _position;
  bool _isAnimating = false;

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
    _setupAnimation();
  }

  @override
  void didUpdateWidget(covariant _SwipeRouteTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation ||
        oldWidget.linearTransition != widget.linearTransition) {
      oldWidget.animation.removeStatusListener(_onStatusChanged);
      _curved?.dispose();
      _curved = null;
      _setupAnimation();
    }
  }

  void _onStatusChanged(AnimationStatus status) {
    final active =
        status == AnimationStatus.forward || status == AnimationStatus.reverse;
    if (active != _isAnimating && mounted) {
      setState(() => _isAnimating = active);
    }
  }

  void _setupAnimation() {
    widget.animation.addStatusListener(_onStatusChanged);
    final status = widget.animation.status;
    _isAnimating =
        status == AnimationStatus.forward || status == AnimationStatus.reverse;
    if (widget.linearTransition) {
      _effective = widget.animation;
    } else {
      _curved = CurvedAnimation(
        parent: widget.animation,
        curve: AppMotion.pageSlideCurve,
        reverseCurve: AppMotion.pageSlideCurve.flipped,
      );
      _effective = _curved!;
    }
    _position = Tween<Offset>(
      begin: const Offset(1.0, 0.0),
      end: Offset.zero,
    ).animate(_effective);
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatusChanged);
    _curved?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = RepaintBoundary(child: widget.child);
    if (!_isAnimating && !widget.linearTransition) {
      return SlideTransition(position: _position, child: content);
    }
    return SlideTransition(
      position: _position,
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: <Widget>[
          content,
          Positioned(
            top: 0,
            bottom: 0,
            left: -14,
            width: 14,
            child: IgnorePointer(
              child: FadeTransition(
                opacity: _effective,
                child: const DecoratedBox(decoration: _edgeShadowDecoration),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RouteSwipeBackDetector<T> extends StatefulWidget {
  const _RouteSwipeBackDetector({
    required this.route,
    required this.child,
    this.gestureKey,
  });

  final SwipeBackPageRoute<T> route;
  final Widget child;
  final Key? gestureKey;

  @override
  State<_RouteSwipeBackDetector<T>> createState() =>
      _RouteSwipeBackDetectorState<T>();
}

class _RouteSwipeBackDetectorState<T>
    extends State<_RouteSwipeBackDetector<T>> {
  final Set<int> _activePointers = <int>{};
  bool _isDragging = false;
  bool _sawMultiTouch = false;
  bool _isCommittingPop = false;
  bool _userGestureStarted = false;
  double _dragDistancePx = 0;

  NavigatorState? _gestureNavigator;
  AnimationController? _listeningController;
  AnimationStatusListener? _activeStatusListener;

  void _clearStatusListener() {
    final ctrl = _listeningController;
    final listener = _activeStatusListener;
    if (ctrl != null && listener != null) {
      ctrl.removeStatusListener(listener);
    }
    _listeningController = null;
    _activeStatusListener = null;
  }

  void _startUserGesture(NavigatorState navigator) {
    if (_userGestureStarted) return;
    _userGestureStarted = true;
    _gestureNavigator = navigator;
    navigator.didStartUserGesture();
  }

  void _stopUserGesture() {
    _clearStatusListener();
    if (!_userGestureStarted) return;
    _userGestureStarted = false;
    final nav = _gestureNavigator;
    _gestureNavigator = null;
    nav?.didStopUserGesture();
  }

  void _stopGestureWhenSettled(AnimationController controller) {
    _clearStatusListener();
    if (!controller.isAnimating) {
      _stopUserGesture();
      return;
    }
    late AnimationStatusListener listener;
    listener = (AnimationStatus status) {
      if (status == AnimationStatus.completed ||
          status == AnimationStatus.dismissed) {
        _stopUserGesture();
      }
    };
    _listeningController = controller;
    _activeStatusListener = listener;
    controller.addStatusListener(listener);
  }

  @override
  void dispose() {
    _clearStatusListener();
    if (_userGestureStarted) {
      final nav = _gestureNavigator;
      _userGestureStarted = false;
      _gestureNavigator = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        nav?.didStopUserGesture();
      });
    }
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    if (_activePointers.length > 1) {
      _sawMultiTouch = true;
    }
  }

  void _onPointerEnd(PointerEvent event) {
    _activePointers.remove(event.pointer);
  }

  bool get _canStartGesture {
    final route = widget.route;
    final nav = route.navigator;
    return !route.isFirst &&
        route.isCurrent &&
        route.swipeEnabled &&
        route._routeController != null &&
        nav != null &&
        !nav.userGestureInProgress &&
        !_isCommittingPop &&
        _activePointers.length <= 1;
  }

  void _handleDragStart(DragStartDetails details) {
    if (!_canStartGesture) return;
    final nav = widget.route.navigator!;
    _clearStatusListener();
    _isDragging = true;
    _sawMultiTouch = _activePointers.length > 1;
    _dragDistancePx = 0;
    _startUserGesture(nav);
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (!_isDragging) return;
    final controller = widget.route._routeController;
    if (controller == null) return;
    if (_activePointers.length > 1) {
      _sawMultiTouch = true;
    }
    if (_sawMultiTouch) return;
    final width = context.size?.width ?? MediaQuery.sizeOf(context).width;
    if (width <= 0) return;
    _dragDistancePx = (_dragDistancePx + details.delta.dx).clamp(0.0, width);
    if (!MediaQuery.disableAnimationsOf(context)) {
      controller.value = (1.0 - _dragDistancePx / width).clamp(0.001, 1.0);
    }
  }

  void _handleDragEnd(DragEndDetails details) {
    if (!_isDragging) return;
    _isDragging = false;
    final sawMultiTouch = _sawMultiTouch;
    _sawMultiTouch = false;
    final vx = details.primaryVelocity ?? 0;
    final canceledByBackFlick = vx < -180;
    final shouldPop =
        !sawMultiTouch &&
        !canceledByBackFlick &&
        widget.route.swipeEnabled &&
        (_dragDistancePx >= widget.route.distanceThresholdPx ||
            vx >= widget.route.velocityThresholdPx);
    _dragDistancePx = 0;
    unawaited(_finishGesture(shouldPop: shouldPop));
  }

  void _handleDragCancel() {
    if (!_isDragging) return;
    _isDragging = false;
    _sawMultiTouch = false;
    _dragDistancePx = 0;
    unawaited(_finishGesture(shouldPop: false));
  }

  void _animateRestore(AnimationController controller) {
    final duration = AppMotion.resolve(context, AppMotion.fast);
    if (duration == Duration.zero) {
      controller.value = 1.0;
      _stopUserGesture();
      return;
    }
    controller.animateTo(
      1.0,
      duration: duration,
      curve: Curves.easeOutCubic,
    );
    _stopGestureWhenSettled(controller);
  }

  Future<void> _finishGesture({required bool shouldPop}) async {
    final route = widget.route;
    final controller = route._routeController;
    final navigator = route.navigator;
    if (controller == null || navigator == null) {
      _stopUserGesture();
      return;
    }

    if (!shouldPop || !route.isCurrent) {
      if (route.isActive) {
        _animateRestore(controller);
      } else {
        _stopUserGesture();
      }
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();

    final beforePop = route._onBeforeSwipePop;
    if (beforePop != null) {
      _isCommittingPop = true;
      bool allowPop = false;
      try {
        allowPop = await beforePop();
      } finally {
        _isCommittingPop = false;
      }
      if (!mounted || !route.isActive) {
        _stopUserGesture();
        return;
      }
      if (!allowPop || !route.isCurrent) {
        _animateRestore(controller);
        return;
      }
      unawaited(HapticFeedback.selectionClick());
      navigator.pop();
    } else {
      final popped = await navigator.maybePop();
      if (!mounted) {
        _stopUserGesture();
        return;
      }
      if (!popped) {
        _animateRestore(controller);
        return;
      }
      unawaited(HapticFeedback.selectionClick());
    }

    if (controller.isAnimating) {
      final base = AppMotion.resolve(context, AppMotion.pageSlide);
      if (base == Duration.zero) {
        controller.value = 0.0;
      } else {
        final ms = (base.inMilliseconds * controller.value)
            .round()
            .clamp(90, base.inMilliseconds);
        unawaited(
          controller.animateBack(
            0.0,
            duration: Duration(milliseconds: ms),
            curve: AppMotion.pageSlideCurve,
          ),
        );
      }
    }
    _stopGestureWhenSettled(controller);
  }

  @override
  Widget build(BuildContext context) {
    final gestures = <Type, GestureRecognizerFactory>{
      _RightSwipeGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<_RightSwipeGestureRecognizer>(
            () => _RightSwipeGestureRecognizer(debugOwner: this),
            (_RightSwipeGestureRecognizer instance) {
              instance
                ..onStart = _handleDragStart
                ..onUpdate = _handleDragUpdate
                ..onEnd = _handleDragEnd
                ..onCancel = _handleDragCancel;
            },
          ),
    };

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerUp: _onPointerEnd,
      onPointerCancel: _onPointerEnd,
      child: RawGestureDetector(
        key: widget.gestureKey,
        behavior: HitTestBehavior.translucent,
        gestures: gestures,
        child: widget.child,
      ),
    );
  }
}

/// 轻量级「任意非横滚区域右滑返回」交互包装器（用于各类底部弹层、浮动菜单面板、
/// 页内子视图以及第三方/框架 `MaterialPageRoute` 兜底）。
///
/// 无多余悬浮提示胶囊：右滑达阈值或轻甩即直接触发返回，未达阈值平滑复位。
/// 回调 [onSwipeBack] 返回 `false` 时（如页内子页切回列表或被拦截），自动复位偏移。
class SwipeRightBackScope extends StatefulWidget {
  const SwipeRightBackScope({
    super.key,
    required this.child,
    required this.onSwipeBack,
    this.enabled = true,
    this.distanceThreshold = 48.0,
    this.velocityThreshold = 260.0,
    this.maxVisualOffset = 100.0,
    this.translateFactor = 0.25,
    this.gestureKey,
    this.resetImmediatelyOnFalse = false,
  });

  /// 便捷构造：右滑直接尝试关闭当前弹层/面板（`Navigator.maybePop`）。
  factory SwipeRightBackScope.pop({
    Key? key,
    required BuildContext context,
    required Widget child,
    bool enabled = true,
    double translateFactor = 0.25,
    VoidCallback? beforePop,
    Key? gestureKey,
  }) {
    return SwipeRightBackScope(
      key: key,
      enabled: enabled,
      translateFactor: translateFactor,
      gestureKey: gestureKey,
      onSwipeBack: () async {
        beforePop?.call();
        if (!context.mounted) return true;
        return Navigator.of(context).maybePop();
      },
      child: child,
    );
  }

  final Widget child;
  final FutureOr<bool?> Function() onSwipeBack;
  final bool enabled;
  final double distanceThreshold;
  final double velocityThreshold;
  final double maxVisualOffset;
  final double translateFactor;
  final Key? gestureKey;
  final bool resetImmediatelyOnFalse;

  @override
  State<SwipeRightBackScope> createState() => _SwipeRightBackScopeState();
}

class _SwipeRightBackScopeState extends State<SwipeRightBackScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _resetController = AnimationController(
    vsync: this,
  )..addListener(_onResetTick);

  /// 零 setState 驱动横向合成层平移：右滑与回弹 60/120Hz 期间 0 次 Widget 重建。
  final ValueNotifier<double> _dxNotifier = ValueNotifier<double>(0.0);
  late final Map<Type, GestureRecognizerFactory> _enabledGestures =
      <Type, GestureRecognizerFactory>{
        _RightSwipeGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<_RightSwipeGestureRecognizer>(
              () => _RightSwipeGestureRecognizer(debugOwner: this),
              (_RightSwipeGestureRecognizer instance) {
                instance
                  ..onStart = _handleDragStart
                  ..onUpdate = _handleDragUpdate
                  ..onEnd = _handleDragEnd
                  ..onCancel = _handleDragCancel;
              },
            ),
      };

  final Set<int> _activePointers = <int>{};
  double _offset = 0;
  double _resetStartOffset = 0;
  bool _isDragging = false;
  bool _sawMultiTouch = false;
  bool _disableAnimations = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
    _syncVisualDx();
  }

  @override
  void didUpdateWidget(covariant SwipeRightBackScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled && _isDragging) {
      _isDragging = false;
      _sawMultiTouch = false;
      _animateOffsetToZero();
    }
    if (oldWidget.translateFactor != widget.translateFactor) {
      _syncVisualDx();
    }
  }

  @override
  void dispose() {
    _resetController
      ..removeListener(_onResetTick)
      ..dispose();
    _dxNotifier.dispose();
    super.dispose();
  }

  void _syncVisualDx() {
    final nextDx = (_disableAnimations || widget.translateFactor <= 0)
        ? 0.0
        : _offset * widget.translateFactor;
    if (_dxNotifier.value != nextDx) {
      _dxNotifier.value = nextDx;
    }
  }

  void _setOffset(double next) {
    if (_offset == next) return;
    _offset = next;
    _syncVisualDx();
  }

  void _onPointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    if (_activePointers.length > 1) {
      _sawMultiTouch = true;
    }
  }

  void _onPointerEnd(PointerEvent event) {
    _activePointers.remove(event.pointer);
  }

  void _onResetTick() {
    if (!mounted) return;
    final t = Curves.easeOutCubic.transform(_resetController.value);
    final next = _resetStartOffset * (1.0 - t);
    _setOffset(next < 0.1 ? 0 : next);
  }

  void _animateOffsetToZero() {
    if (_offset == 0) return;
    if (_disableAnimations || widget.translateFactor <= 0) {
      _setOffset(0);
      return;
    }
    _resetStartOffset = _offset;
    _resetController
      ..duration = AppMotion.fast
      ..forward(from: 0);
  }

  void _handleDragStart(DragStartDetails details) {
    if (!widget.enabled) return;
    _resetController.stop();
    _isDragging = true;
    _sawMultiTouch = _activePointers.length > 1;
    _setOffset(0);
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (!_isDragging || !widget.enabled) return;
    if (_activePointers.length > 1) {
      _sawMultiTouch = true;
      _setOffset(0);
      return;
    }
    if (_sawMultiTouch) return;
    final dx = details.delta.dx;
    if (dx <= 0 && _offset == 0) return;
    final next = (_offset + dx).clamp(0.0, widget.maxVisualOffset).toDouble();
    _setOffset(next);
  }

  void _handleDragEnd(DragEndDetails details) {
    if (!_isDragging) return;
    _isDragging = false;
    final sawMultiTouch = _sawMultiTouch;
    _sawMultiTouch = false;
    if (sawMultiTouch || !widget.enabled) {
      _animateOffsetToZero();
      return;
    }
    final vx = details.primaryVelocity ?? 0;
    final canceledByBackFlick = vx < -180;
    final shouldTrigger =
        !canceledByBackFlick &&
        (_offset >= widget.distanceThreshold ||
            vx >= widget.velocityThreshold);
    if (!shouldTrigger) {
      _animateOffsetToZero();
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    unawaited(_triggerBack());
  }

  void _handleDragCancel() {
    if (!_isDragging) return;
    _isDragging = false;
    _sawMultiTouch = false;
    _animateOffsetToZero();
  }

  Future<void> _triggerBack() async {
    final result = await widget.onSwipeBack();
    if (!mounted) return;
    if (result == false) {
      if (widget.resetImmediatelyOnFalse) {
        _resetController.stop();
        _setOffset(0);
      } else {
        _animateOffsetToZero();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final gestures = widget.enabled
        ? _enabledGestures
        : const <Type, GestureRecognizerFactory>{};

    final Widget content = widget.translateFactor <= 0
        ? widget.child
        : ValueListenableBuilder<double>(
            valueListenable: _dxNotifier,
            child: RepaintBoundary(child: widget.child),
            builder: (context, dx, child) {
              if (dx == 0.0) return child!;
              return Transform.translate(offset: Offset(dx, 0), child: child);
            },
          );

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerUp: _onPointerEnd,
      onPointerCancel: _onPointerEnd,
      child: RawGestureDetector(
        key: widget.gestureKey,
        behavior: HitTestBehavior.translucent,
        gestures: gestures,
        child: content,
      ),
    );
  }
}
