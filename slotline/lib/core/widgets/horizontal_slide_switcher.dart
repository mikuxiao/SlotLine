import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/app_motion.dart';

/// 横向滑动切页风格。
enum HorizontalSlideStyle {
  /// 同级页面并排整页滑移（适合主导航 Tab：时间轴 ↔ 文件栏 ↔ 未来主页面，
  /// 以及同级视图模式切换）：
  /// - direction > 0（切去右侧页 / 手指向左滑）：新页从 +1.0 → 0，旧页同步从 0 → -1.0；
  /// - direction < 0（切去左侧页 / 手指向右滑）：新页从 -1.0 → 0，旧页同步从 0 → +1.0。
  carousel,

  /// 父子层级钻入/返回滑移（适合文件夹进入/返回、列表 ↔ 编辑子页等）：
  /// - direction > 0（钻入）：新页居上层从 +1.0 → 0（带柔和左侧投影），旧页居下层视差退让至 -0.24 并微压暗；
  /// - direction < 0（返回）：旧页居上层从 0 → +1.0 滑走，新页居下层从 -0.24 视差复位至 0。
  drill,
}

const Animation<Offset> _kZeroOffsetAnimation = AlwaysStoppedAnimation<Offset>(
  Offset.zero,
);

/// 零 Widget 重建的 RenderObject 级百分比位移动画容器：
/// 直接在 `RenderFractionalTranslation` 上监听 `Animation<Offset>`，
/// 配合子树 `RepaintBoundary` 让整页滑动在过渡期做到 0 次 Widget `build`、
/// 仅由合成器每帧更新 GPU `TransformLayer` 偏移。
class _AnimatedFractionalTranslation extends SingleChildRenderObjectWidget {
  const _AnimatedFractionalTranslation({
    required this.translation,
    super.child,
  });

  final Animation<Offset> translation;

  @override
  _RenderAnimatedFractionalTranslation createRenderObject(
    BuildContext context,
  ) {
    return _RenderAnimatedFractionalTranslation(translation: translation);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderAnimatedFractionalTranslation renderObject,
  ) {
    renderObject.animation = translation;
  }
}

class _RenderAnimatedFractionalTranslation extends RenderFractionalTranslation {
  _RenderAnimatedFractionalTranslation({
    required Animation<Offset> translation,
  }) : _animation = translation,
       super(translation: translation.value, transformHitTests: true);

  Animation<Offset> _animation;

  set animation(Animation<Offset> value) {
    if (identical(_animation, value)) return;
    if (attached) {
      _animation.removeListener(_handleTick);
    }
    _animation = value;
    if (attached) {
      _animation.addListener(_handleTick);
    }
    translation = _animation.value;
  }

  void _handleTick() {
    translation = _animation.value;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _animation.addListener(_handleTick);
    translation = _animation.value;
  }

  @override
  void detach() {
    _animation.removeListener(_handleTick);
    super.detach();
  }
}

/// 静态预置的 14dp 边缘渐隐投影条：
/// 梯度着色器固定为常量，仅通过 `FadeTransition`（GPU `OpacityLayer`）平滑淡出，
/// 彻底消除全屏 `BoxShadow` 高斯模糊与每帧重建 `LinearGradient` 着色器的开销。
class _EdgeShadowStrip extends StatelessWidget {
  const _EdgeShadowStrip({
    required this.opacity,
    required this.onRight,
    required this.peakAlpha,
  });

  final Animation<double> opacity;
  final bool onRight;
  final double peakAlpha;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      bottom: 0,
      left: onRight ? null : -14,
      right: onRight ? -14 : null,
      width: 14,
      child: IgnorePointer(
        child: FadeTransition(
          opacity: opacity,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: onRight ? Alignment.centerLeft : Alignment.centerRight,
                end: onRight ? Alignment.centerRight : Alignment.centerLeft,
                colors: <Color>[
                  Colors.black.withValues(alpha: peakAlpha),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 静态预置的下层视差压暗层：通过 `FadeTransition` 直接驱动合成层透明度，
/// 不触发下层整页重绘。
class _ScrimOverlay extends StatelessWidget {
  const _ScrimOverlay({required this.opacity});

  final Animation<double> opacity;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: FadeTransition(
          opacity: opacity,
          child: const ColoredBox(color: Colors.black),
        ),
      ),
    );
  }
}

/// 面向主工作区平级页面（如时间轴 ↔ 文件栏 ↔ 未来新增主页面）的持久保活横向滑移容器。
///
/// 性能与体验要点：
/// 1. **懒挂载 + 永久保活**：冷启动仅构建首屏页（零启动回归）；任意页面首次访问后即以
///    `Offstage + TickerMode + RepaintBoundary` 保活，后续来回切换零 `initState`/`dispose`、
///    零整页重建、并自动保留滚动位置与浏览目录；
/// 2. **冷建首帧防吞动画**：仅当目标页历史上首次冷挂载时，先在屏幕外完成 1 帧布局建树，
///    下一帧再启动整段 300ms 平滑滑移，避免冷建耗时吞掉动画前段导致“瞬移卡顿”；
///    二次及以后切换在 Frame 0 零延迟立刻起滑；
/// 3. **过渡期 0 次 Widget 重建**：槽位位移与接缝阴影全部由 RenderObject / 合成层直接驱动，
///    且同一页面缓存稳定的根 Widget 实例，切页瞬间不触发双页子树 diff。
class KeepAliveSlideTabs<K extends Object> extends StatefulWidget {
  const KeepAliveSlideTabs({
    super.key,
    required this.activeKey,
    required this.tabs,
    required this.tabBuilder,
    this.explicitDirection,
    this.directionSerial = 0,
    this.duration = AppMotion.pageSlide,
    this.curve = AppMotion.pageSlideCurve,
  });

  /// 当前激活的页面键。
  final K activeKey;

  /// 同级页面按顺序排列的完整列表（用于自动判定左右滑向）。
  final List<K> tabs;

  /// 页面懒构建器：每个标签首次挂载时仅调用一次；通过 [activeListenable] 感知前后台切换
  /// （用于停用后台页 `PopScope` 或收起行内编辑），无需因切页重建整棵页面树。
  final Widget Function(
    BuildContext context,
    K tab,
    ValueListenable<bool> activeListenable,
  )
  tabBuilder;

  /// 手势显式方向：`> 0` 表示新页从右侧滑入（手指左滑），`< 0` 表示新页从左侧滑入（手指右滑）。
  final int? explicitDirection;

  /// 每次手势触发时递增该序号；仅当序号变化时才消费 [explicitDirection]。
  final int directionSerial;

  /// 动画基准时长（自动通过 [AppMotion.resolve] 兼容“减弱动画”）。
  final Duration duration;

  /// 滑动缓动曲线。
  final Curve curve;

  @override
  State<KeepAliveSlideTabs<K>> createState() => _KeepAliveSlideTabsState<K>();
}

class _KeepAliveSlideTabsState<K extends Object>
    extends State<KeepAliveSlideTabs<K>>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1.0,
  )..addStatusListener(_onAnimationStatus);

  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _controller,
    curve: widget.curve,
  );

  final Map<K, Widget> _mountedWidgets = <K, Widget>{};
  final Map<K, ValueNotifier<bool>> _activeNotifiers =
      <K, ValueNotifier<bool>>{};

  late K _currentKey = widget.activeKey;
  K? _outgoingKey;
  int _direction = 1;
  int _lastHandledDirectionSerial = 0;
  int _coldStartSerial = 0;

  Animation<Offset> _incomingOffset = _kZeroOffsetAnimation;
  Animation<Offset> _outgoingOffset = _kZeroOffsetAnimation;
  Animation<double>? _incomingShadowOpacity;

  @override
  void initState() {
    super.initState();
    _lastHandledDirectionSerial = widget.directionSerial;
    _ensureMounted(_currentKey, active: true);
  }

  @override
  void dispose() {
    _coldStartSerial++;
    _controller.removeStatusListener(_onAnimationStatus);
    _curved.dispose();
    _controller.dispose();
    for (final notifier in _activeNotifiers.values) {
      notifier.dispose();
    }
    _activeNotifiers.clear();
    _mountedWidgets.clear();
    super.dispose();
  }

  bool _ensureMounted(K key, {required bool active}) {
    final alreadyMounted = _mountedWidgets.containsKey(key);
    final notifier = _activeNotifiers.putIfAbsent(
      key,
      () => ValueNotifier<bool>(active),
    );
    if (notifier.value != active) {
      notifier.value = active;
    }
    if (!alreadyMounted) {
      _mountedWidgets[key] = RepaintBoundary(
        child: widget.tabBuilder(context, key, notifier),
      );
    }
    return alreadyMounted;
  }

  void _setTabActive(K key, bool active) {
    final notifier = _activeNotifiers[key];
    if (notifier != null && notifier.value != active) {
      notifier.value = active;
    }
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _outgoingKey != null) {
      if (mounted) {
        setState(() {
          _outgoingKey = null;
          _incomingOffset = _kZeroOffsetAnimation;
          _outgoingOffset = _kZeroOffsetAnimation;
          _incomingShadowOpacity = null;
        });
      }
    }
  }

  int _resolveDirection({required bool isReversingOutgoing}) {
    final hasFreshExplicit =
        widget.explicitDirection != null &&
        widget.explicitDirection != 0 &&
        widget.directionSerial != _lastHandledDirectionSerial;
    if (hasFreshExplicit) {
      return widget.explicitDirection! > 0 ? 1 : -1;
    }
    final oldIdx = widget.tabs.indexOf(_currentKey);
    final newIdx = widget.tabs.indexOf(widget.activeKey);
    if (oldIdx >= 0 && newIdx >= 0 && oldIdx != newIdx) {
      return newIdx > oldIdx ? 1 : -1;
    }
    if (isReversingOutgoing) {
      return -_direction;
    }
    return 1;
  }

  void _configureCarouselAnimations(int direction) {
    _incomingOffset = Tween<Offset>(
      begin: Offset(direction > 0 ? 1.0 : -1.0, 0.0),
      end: Offset.zero,
    ).animate(_curved);
    _outgoingOffset = Tween<Offset>(
      begin: Offset.zero,
      end: Offset(direction > 0 ? -1.0 : 1.0, 0.0),
    ).animate(_curved);
    _incomingShadowOpacity = Tween<double>(
      begin: 1.0,
      end: 0.0,
    ).animate(_curved);
  }

  @override
  void didUpdateWidget(covariant KeepAliveSlideTabs<K> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.curve != widget.curve) {
      _curved.curve = widget.curve;
    }

    // 清理已从 tabs 列表移除的陈旧槽位
    if (oldWidget.tabs != widget.tabs) {
      final valid = widget.tabs.toSet();
      final stale = _mountedWidgets.keys
          .where((k) => !valid.contains(k) && k != widget.activeKey)
          .toList(growable: false);
      for (final key in stale) {
        _mountedWidgets.remove(key);
        _activeNotifiers.remove(key)?.dispose();
      }
    }

    if (widget.activeKey == _currentKey) {
      _lastHandledDirectionSerial = widget.directionSerial;
      return;
    }

    final resolvedDuration = AppMotion.resolve(context, widget.duration);
    final isReversingOutgoing =
        _outgoingKey != null && widget.activeKey == _outgoingKey;
    final nextDirection = _resolveDirection(
      isReversingOutgoing: isReversingOutgoing,
    );
    _lastHandledDirectionSerial = widget.directionSerial;

    final prevKey = _currentKey;
    final nextKey = widget.activeKey;
    final previousProgress = _controller.value;
    final previousDirection = _direction;
    final wasWaitingColdStart = _outgoingKey != null && !_controller.isAnimating && previousProgress == 0.0;

    _coldStartSerial++;
    _setTabActive(prevKey, false);
    final wasMounted = _ensureMounted(nextKey, active: true);

    if (resolvedDuration == Duration.zero) {
      _controller
        ..stop()
        ..value = 1.0;
      _outgoingKey = null;
      _currentKey = nextKey;
      _direction = nextDirection;
      _incomingOffset = _kZeroOffsetAnimation;
      _outgoingOffset = _kZeroOffsetAnimation;
      _incomingShadowOpacity = null;
      return;
    }

    // 正在等待首次冷挂载下一帧起滑时用户立刻折返原页：直接复位，避免空等闪烁。
    if (wasWaitingColdStart && isReversingOutgoing) {
      _controller
        ..stop()
        ..value = 1.0;
      _outgoingKey = null;
      _currentKey = nextKey;
      _direction = nextDirection;
      _incomingOffset = _kZeroOffsetAnimation;
      _outgoingOffset = _kZeroOffsetAnimation;
      _incomingShadowOpacity = null;
      return;
    }

    _outgoingKey = prevKey;
    _currentKey = nextKey;
    _direction = nextDirection;
    _configureCarouselAnimations(nextDirection);

    // 正在滑出期间用户反向切回原页面：无缝从剩余进度折返。
    if (isReversingOutgoing &&
        previousDirection == -nextDirection &&
        previousProgress > 0.01 &&
        previousProgress < 0.99) {
      final startFrom = (1.0 - previousProgress).clamp(0.0, 0.98);
      final remainingMs = (resolvedDuration.inMilliseconds * (1.0 - startFrom))
          .round()
          .clamp(120, resolvedDuration.inMilliseconds);
      _controller.duration = Duration(milliseconds: remainingMs);
      _controller.forward(from: startFrom);
      return;
    }

    _controller.duration = resolvedDuration;
    if (!wasMounted) {
      // 目标页历史上首次冷挂载：本帧先在屏幕外完成建树与布局，下一帧再丝滑起滑，
      // 避免首次冷建耗时吞掉动画前半段。
      _controller
        ..stop()
        ..value = 0.0;
      final token = _coldStartSerial;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || token != _coldStartSerial || _outgoingKey == null) {
          return;
        }
        _controller.forward(from: 0.0);
      });
      return;
    }

    _controller.forward(from: 0.0);
  }

  Widget _buildTabSlot(K tab, {required bool isTransitioning}) {
    final isCurrent = tab == _currentKey;
    final isOutgoing = isTransitioning && tab == _outgoingKey;
    final isVisible = isCurrent || isOutgoing;

    final Animation<Offset> offsetAnim;
    Animation<double>? shadowOpacity;
    bool shadowOnRight = false;

    if (!isTransitioning || !isVisible) {
      offsetAnim = _kZeroOffsetAnimation;
    } else if (isOutgoing) {
      offsetAnim = _outgoingOffset;
    } else {
      offsetAnim = _incomingOffset;
      shadowOpacity = _incomingShadowOpacity;
      shadowOnRight = _direction < 0;
    }

    return KeyedSubtree(
      key: ValueKey<Object>(tab),
      child: Offstage(
        offstage: !isVisible,
        child: TickerMode(
          enabled: isVisible,
          child: IgnorePointer(
            ignoring: !isCurrent,
            child: ExcludeSemantics(
              excluding: !isCurrent,
              child: _AnimatedFractionalTranslation(
                translation: offsetAnim,
                child: Stack(
                  fit: StackFit.expand,
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    _mountedWidgets[tab]!,
                    if (shadowOpacity != null)
                      _EdgeShadowStrip(
                        opacity: shadowOpacity,
                        onRight: shadowOnRight,
                        peakAlpha: 0.08,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final outgoingKey = _outgoingKey;
    final isTransitioning = outgoingKey != null;

    // 渲染顺序：隐藏的保活页在底 → 滑出页在中 → 当前滑入页在顶（保证接缝投影自然压在滑出页之上）。
    // 所有槽位均带稳定 ValueKey，重排不卸载任何 Element/State。
    final orderedKeys = <K>[
      for (final tab in _mountedWidgets.keys)
        if (tab != _currentKey && tab != outgoingKey) tab,
      if (isTransitioning && _mountedWidgets.containsKey(outgoingKey))
        outgoingKey,
      if (_mountedWidgets.containsKey(_currentKey)) _currentKey,
    ];

    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          for (final tab in orderedKeys)
            _buildTabSlot(tab, isTransitioning: isTransitioning),
        ],
      ),
    );
  }
}

/// 全应用通用的高性能横向滑动切页容器（用于同级子视图、文件夹钻入/返回与弹层子页）。
///
/// 设计要点：
/// 1. 静止态与过渡态保持完全一致的 Widget 树层级，滑出页自动复用原 Element/State，不闪屏、不重置滚动位置；
/// 2. 任意时刻同一 [pageKey] 在树中绝不同时存在两份（中途快速折返时无缝反滑），彻底规避内部 `GlobalKey` 冲突；
/// 3. 支持通过 [orderIndex] 自动判定左右滑动方向（未来新增任意数量页面无需手写方向分支），
///    也支持通过 [explicitDirection] + [directionSerial] 让手势翻页始终贴合手指移动方向；
/// 4. 过渡期位移、边缘投影与压暗遮罩均由 RenderObject / 合成层直接驱动，0 次每帧 Widget 重建，
///    内置 `RepaintBoundary` 合成层优化与无障碍“减弱动画”降级。
class HorizontalSlideSwitcher extends StatefulWidget {
  const HorizontalSlideSwitcher({
    super.key,
    required this.pageKey,
    required this.child,
    this.orderIndex,
    this.explicitDirection,
    this.directionSerial = 0,
    this.style = HorizontalSlideStyle.carousel,
    this.duration = AppMotion.pageSlide,
    this.curve = AppMotion.pageSlideCurve,
    this.parallaxRatio = 0.24,
  });

  /// 唯一标识当前页面的逻辑键（如 `TimelineViewMode`、文件夹 ID）。
  final Object pageKey;

  /// 当前页面子树。
  final Widget child;

  /// 页面在同级或层级中的序号：未提供显式手势方向时，自动按 `newOrder > oldOrder` 判右滑入/左滑入。
  final int? orderIndex;

  /// 手势显式方向：`> 0` 表示新页从右侧滑入（手指左滑），`< 0` 表示新页从左侧滑入（手指右滑）。
  final int? explicitDirection;

  /// 每次手势触发时递增该序号；仅当序号变化时才消费 [explicitDirection]，避免普通点击沿用旧手势方向。
  final int directionSerial;

  /// 滑动风格：同级并排 [HorizontalSlideStyle.carousel] 或层级钻入 [HorizontalSlideStyle.drill]。
  final HorizontalSlideStyle style;

  /// 动画基准时长（自动通过 [AppMotion.resolve] 兼容“减弱动画”）。
  final Duration duration;

  /// 滑动缓动曲线。
  final Curve curve;

  /// [HorizontalSlideStyle.drill] 模式下下层页面的视差偏移比例。
  final double parallaxRatio;

  @override
  State<HorizontalSlideSwitcher> createState() =>
      _HorizontalSlideSwitcherState();
}

class _HorizontalSlideSwitcherState extends State<HorizontalSlideSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1.0,
  )..addStatusListener(_onAnimationStatus);

  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _controller,
    curve: widget.curve,
  );

  late Object _currentKey = widget.pageKey;
  late int? _currentOrderIndex = widget.orderIndex;
  late Widget _currentChild = widget.child;

  Object? _outgoingKey;
  Widget? _outgoingChild;
  int _direction = 1;
  int _lastHandledDirectionSerial = 0;

  Animation<Offset> _incomingOffset = _kZeroOffsetAnimation;
  Animation<Offset> _outgoingOffset = _kZeroOffsetAnimation;
  Animation<double>? _incomingShadowOpacity;
  Animation<double>? _outgoingShadowOpacity;
  Animation<double>? _incomingScrimOpacity;
  Animation<double>? _outgoingScrimOpacity;
  bool _incomingShadowOnRight = false;
  double _shadowPeakAlpha = 0.08;

  @override
  void initState() {
    super.initState();
    _lastHandledDirectionSerial = widget.directionSerial;
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onAnimationStatus);
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _clearTransitionAnimations() {
    _incomingOffset = _kZeroOffsetAnimation;
    _outgoingOffset = _kZeroOffsetAnimation;
    _incomingShadowOpacity = null;
    _outgoingShadowOpacity = null;
    _incomingScrimOpacity = null;
    _outgoingScrimOpacity = null;
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _outgoingChild != null) {
      if (mounted) {
        setState(() {
          _outgoingKey = null;
          _outgoingChild = null;
          _clearTransitionAnimations();
        });
      }
    }
  }

  int _resolveDirection({required bool isReversingOutgoing}) {
    final hasFreshExplicit =
        widget.explicitDirection != null &&
        widget.explicitDirection != 0 &&
        widget.directionSerial != _lastHandledDirectionSerial;
    if (hasFreshExplicit) {
      return widget.explicitDirection! > 0 ? 1 : -1;
    }
    if (widget.orderIndex != null &&
        _currentOrderIndex != null &&
        widget.orderIndex != _currentOrderIndex) {
      return widget.orderIndex! > _currentOrderIndex! ? 1 : -1;
    }
    if (isReversingOutgoing) {
      return -_direction;
    }
    return 1;
  }

  void _configureAnimations({
    required int direction,
    required bool isDark,
  }) {
    _clearTransitionAnimations();
    switch (widget.style) {
      case HorizontalSlideStyle.carousel:
        _shadowPeakAlpha = 0.08;
        _incomingShadowOnRight = direction < 0;
        _incomingOffset = Tween<Offset>(
          begin: Offset(direction > 0 ? 1.0 : -1.0, 0.0),
          end: Offset.zero,
        ).animate(_curved);
        _outgoingOffset = Tween<Offset>(
          begin: Offset.zero,
          end: Offset(direction > 0 ? -1.0 : 1.0, 0.0),
        ).animate(_curved);
        _incomingShadowOpacity = Tween<double>(
          begin: 1.0,
          end: 0.0,
        ).animate(_curved);
      case HorizontalSlideStyle.drill:
        _shadowPeakAlpha = 0.12;
        _incomingShadowOnRight = false;
        final maxScrim = isDark ? 0.16 : 0.06;
        if (direction > 0) {
          _outgoingOffset = Tween<Offset>(
            begin: Offset.zero,
            end: Offset(-widget.parallaxRatio, 0.0),
          ).animate(_curved);
          _outgoingScrimOpacity = Tween<double>(
            begin: 0.0,
            end: maxScrim,
          ).animate(_curved);
          _incomingOffset = Tween<Offset>(
            begin: const Offset(1.0, 0.0),
            end: Offset.zero,
          ).animate(_curved);
          _incomingShadowOpacity = Tween<double>(
            begin: 1.0,
            end: 0.0,
          ).animate(_curved);
        } else {
          _outgoingOffset = Tween<Offset>(
            begin: Offset.zero,
            end: const Offset(1.0, 0.0),
          ).animate(_curved);
          _outgoingShadowOpacity = Tween<double>(
            begin: 1.0,
            end: 0.0,
          ).animate(_curved);
          _incomingOffset = Tween<Offset>(
            begin: Offset(-widget.parallaxRatio, 0.0),
            end: Offset.zero,
          ).animate(_curved);
          _incomingScrimOpacity = Tween<double>(
            begin: maxScrim,
            end: 0.0,
          ).animate(_curved);
        }
    }
  }

  @override
  void didUpdateWidget(covariant HorizontalSlideSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.curve != widget.curve) {
      _curved.curve = widget.curve;
    }

    if (widget.pageKey == _currentKey) {
      _currentChild = widget.child;
      _currentOrderIndex = widget.orderIndex;
      _lastHandledDirectionSerial = widget.directionSerial;
      return;
    }

    final resolvedDuration = AppMotion.resolve(context, widget.duration);
    final isReversingOutgoing =
        _outgoingKey != null && widget.pageKey == _outgoingKey;
    final nextDirection = _resolveDirection(
      isReversingOutgoing: isReversingOutgoing,
    );
    _lastHandledDirectionSerial = widget.directionSerial;

    if (resolvedDuration == Duration.zero) {
      _controller
        ..stop()
        ..value = 1.0;
      _outgoingKey = null;
      _outgoingChild = null;
      _currentKey = widget.pageKey;
      _currentOrderIndex = widget.orderIndex;
      _currentChild = widget.child;
      _direction = nextDirection;
      _clearTransitionAnimations();
      return;
    }

    final previousProgress = _controller.value;
    final previousDirection = _direction;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    _outgoingKey = _currentKey;
    _outgoingChild = _currentChild;
    _currentKey = widget.pageKey;
    _currentOrderIndex = widget.orderIndex;
    _currentChild = widget.child;
    _direction = nextDirection;
    _configureAnimations(direction: nextDirection, isDark: isDark);

    // 正在滑出期间用户反向切回原页面：无缝从剩余进度折返，避免闪跳与重复 Key。
    if (isReversingOutgoing &&
        previousDirection == -nextDirection &&
        previousProgress > 0.01 &&
        previousProgress < 0.99) {
      final startFrom = (1.0 - previousProgress).clamp(0.0, 0.98);
      final remainingMs = (resolvedDuration.inMilliseconds * (1.0 - startFrom))
          .round()
          .clamp(120, resolvedDuration.inMilliseconds);
      _controller.duration = Duration(milliseconds: remainingMs);
      _controller.forward(from: startFrom);
      return;
    }

    _controller.duration = resolvedDuration;
    _controller.forward(from: 0.0);
  }

  Widget _buildSlot({
    required Object pageKey,
    required Widget child,
    required bool isOutgoing,
    required bool isTransitioning,
  }) {
    final Animation<Offset> offsetAnim;
    Animation<double>? shadowOpacity;
    Animation<double>? scrimOpacity;
    bool shadowOnRight = false;

    if (!isTransitioning) {
      offsetAnim = _kZeroOffsetAnimation;
    } else if (isOutgoing) {
      offsetAnim = _outgoingOffset;
      shadowOpacity = _outgoingShadowOpacity;
      scrimOpacity = _outgoingScrimOpacity;
      shadowOnRight = false;
    } else {
      offsetAnim = _incomingOffset;
      shadowOpacity = _incomingShadowOpacity;
      scrimOpacity = _incomingScrimOpacity;
      shadowOnRight = _incomingShadowOnRight;
    }

    // 静止态与过渡态保持完全一致的 KeyedSubtree -> IgnorePointer ->
    // _AnimatedFractionalTranslation -> Stack -> RepaintBoundary 树层级，
    // 确保滑出页 100% 复用原 Element/State。
    return KeyedSubtree(
      key: ValueKey<Object>(pageKey),
      child: IgnorePointer(
        ignoring: isOutgoing,
        child: _AnimatedFractionalTranslation(
          translation: offsetAnim,
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: <Widget>[
              RepaintBoundary(child: child),
              if (scrimOpacity != null) _ScrimOverlay(opacity: scrimOpacity),
              if (shadowOpacity != null)
                _EdgeShadowStrip(
                  opacity: shadowOpacity,
                  onRight: shadowOnRight,
                  peakAlpha: _shadowPeakAlpha,
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final outgoingChild = _outgoingChild;
    final outgoingKey = _outgoingKey;
    final isTransitioning = outgoingChild != null && outgoingKey != null;

    final currentSlot = _buildSlot(
      pageKey: _currentKey,
      child: _currentChild,
      isOutgoing: false,
      isTransitioning: isTransitioning,
    );

    if (!isTransitioning) {
      return ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[currentSlot],
        ),
      );
    }

    final outgoingSlot = _buildSlot(
      pageKey: outgoingKey,
      child: outgoingChild,
      isOutgoing: true,
      isTransitioning: true,
    );

    final putOutgoingOnTop =
        widget.style == HorizontalSlideStyle.drill && _direction < 0;

    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: putOutgoingOnTop
            ? <Widget>[currentSlot, outgoingSlot]
            : <Widget>[outgoingSlot, currentSlot],
      ),
    );
  }
}
