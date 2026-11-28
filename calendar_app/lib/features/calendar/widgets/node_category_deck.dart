import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:motor/motor.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/settings_provider.dart';
import 'behavior_chain_view.dart';

/// 时段节点预设图标（固定常量集合，兼容 Release `--tree-shake-icons`）。
const kPeriodSlotIcons = <IconData>[
  Icons.wb_twilight_rounded,
  Icons.wb_sunny_outlined,
  Icons.light_mode_outlined,
  Icons.nights_stay_outlined,
  Icons.coffee_outlined,
  Icons.work_outline_rounded,
  Icons.fitness_center_rounded,
  Icons.bedtime_outlined,
];

IconData periodSlotIconAt(int index) =>
    kPeriodSlotIcons[index.clamp(0, kPeriodSlotIcons.length - 1)];

/// 外部控制右滑悬浮叠层卡片面板展开与收起的控制器。
class SwipeNodeDeckController {
  VoidCallback? _openHandler;
  VoidCallback? _closeHandler;

  void _attach({required VoidCallback onOpen, required VoidCallback onClose}) {
    _openHandler = onOpen;
    _closeHandler = onClose;
  }

  void _detach() {
    _openHandler = null;
    _closeHandler = null;
  }

  void open() => _openHandler?.call();

  void close() => _closeHandler?.call();
}

/// 当在「时段」或「行为链」视图选中单个节点聚焦时，在日期栏下方展示激活胶囊。
class ActiveDeckFilterBar extends ConsumerWidget {
  const ActiveDeckFilterBar({
    super.key,
    required this.viewMode,
    required this.day,
    required this.onOpenDeck,
  });

  final TimelineViewMode viewMode;
  final DateTime day;
  final VoidCallback onOpenDeck;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (viewMode != TimelineViewMode.period &&
        viewMode != TimelineViewMode.chain) {
      return const SizedBox.shrink();
    }

    final axisState = ref.watch(eventAxisProvider);
    final colorStyle = DeckColorStyle.fromStorageKey(
      ref.watch(settingsProvider.select((s) => s.deckColorStyle)),
    );
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final theme = Theme.of(context);

    final Color bgColor;
    final Color fgColor;
    final IconData icon;
    final String label;

    if (viewMode == TimelineViewMode.period) {
      final activeSlotId = ref.watch(activePeriodSlotIdProvider);
      if (activeSlotId == null) return const SizedBox.shrink();
      final slot = axisState.activePeriodSlots
          .where((s) => s.id == activeSlotId)
          .firstOrNull;
      if (slot == null) return const SizedBox.shrink();
      final visual = AppColors.resolveDeckVisual(
        style: colorStyle,
        accent: Color(slot.colorArgb),
        dark: dark,
        selected: false,
        scheme: scheme,
      );
      bgColor = visual.fill;
      fgColor = visual.textColor;
      icon = periodSlotIconAt(slot.iconIndex);
      label = '${slot.label} · ${slot.rangeLabel}';
    } else {
      final activeNodeId = ref.watch(activeChainNodeIdProvider);
      if (activeNodeId == null) return const SizedBox.shrink();
      final dayData = ref.read(eventAxisProvider.notifier).resolveDay(day);
      final activeNodes = dayData.activeNodes;
      final nodeIdx = activeNodes.indexWhere((n) => n.id == activeNodeId);
      if (nodeIdx < 0) return const SizedBox.shrink();
      final node = activeNodes[nodeIdx];
      final base = Color(node.colorArgb ?? AppColors.eventPaletteArgb[0]);
      final visual = AppColors.resolveDeckVisual(
        style: colorStyle,
        accent: base,
        dark: dark,
        selected: false,
        scheme: scheme,
      );
      bgColor = visual.fill;
      fgColor = visual.textColor;
      icon = Icons.bolt_rounded;
      label = node.title;
    }

    return Padding(
      key: const Key('activeDeckFilterBar'),
      padding: const EdgeInsets.fromLTRB(
        AppConstants.lg,
        6,
        AppConstants.lg,
        2,
      ),
      child: Row(
        children: <Widget>[
          Flexible(
            child: Material(
              color: bgColor,
              borderRadius: BorderRadius.circular(999),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const Key('activeDeckFilterChip'),
                onTap: onOpenDeck,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(icon, size: 15, color: fgColor),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: fgColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.arrow_drop_down_rounded,
                        size: 18,
                        color: fgColor,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 无静止把手的 1:1 全区域右滑弹性形变叠加层：
/// - 空闲态完全隐身，左侧不留任何静态把手；
/// - 在「时段 / 行为链」视图非卡片区域向右拖动时，胶囊把手随手指从左边缘弹出并平滑形变为左下角叠层卡片面板；
/// - 使用 `motor` 物理弹簧承接拖拽初速度实现自然回弹/落位，使用 `flutter_animate` 编排卡片微动效。
class InteractiveSwipeNodeDeck extends ConsumerStatefulWidget {
  const InteractiveSwipeNodeDeck({
    super.key,
    required this.viewMode,
    required this.day,
    required this.dayEvents,
    required this.enabled,
    required this.child,
    this.controller,
    this.onSwipeLeft,
  });

  final TimelineViewMode viewMode;
  final DateTime day;
  final List<Event> dayEvents;
  final bool enabled;
  final Widget child;
  final SwipeNodeDeckController? controller;
  final VoidCallback? onSwipeLeft;

  @override
  ConsumerState<InteractiveSwipeNodeDeck> createState() =>
      _InteractiveSwipeNodeDeckState();
}

class _InteractiveSwipeNodeDeckState
    extends ConsumerState<InteractiveSwipeNodeDeck>
    with SingleTickerProviderStateMixin {
  static const double _dragSpanPx = 185.0;
  static const double _pillThreshold = 0.32;
  static const double _openSnapThreshold = 0.24;

  late final SingleMotionController _motion = SingleMotionController.bounded(
    motion: const CupertinoMotion.smooth(),
    vsync: this,
    initialValue: 0.0,
    lowerBound: 0.0,
    upperBound: 1.0,
  )..addListener(_onMotionChanged);

  bool _isDragging = false;
  bool _dragAccepted = false;
  bool _crossedMorphHaptic = false;
  double _anchorY = 0;
  double _accumDx = 0;
  double? _dragStartX;
  final Set<int> _activePointers = <int>{};
  bool _dragSawMultiTouch = false;
  bool _manageMode = false;
  String? _colorPickerEntryId;
  bool _archivedExpanded = false;

  bool get _supportsDeck =>
      widget.viewMode == TimelineViewMode.period ||
      widget.viewMode == TimelineViewMode.chain;

  bool get _supportsSwipeLeft => widget.onSwipeLeft != null;

  bool get _contentDragEnabled =>
      widget.enabled && (_supportsDeck || _supportsSwipeLeft);

  bool get _isVisuallyActive => _motion.value > 0.002 || _isDragging;

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(
      onOpen: () => _openWithSpring(forceFromController: true),
      onClose: _closeWithSpring,
    );
  }

  @override
  void didUpdateWidget(covariant InteractiveSwipeNodeDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach();
      widget.controller?._attach(
        onOpen: () => _openWithSpring(forceFromController: true),
        onClose: _closeWithSpring,
      );
    }
    if (oldWidget.viewMode != widget.viewMode ||
        (!widget.enabled && _motion.value > 0.01)) {
      _manageMode = false;
      _colorPickerEntryId = null;
      _archivedExpanded = false;
      _snapClosedImmediate();
    }
  }

  @override
  void dispose() {
    widget.controller?._detach();
    _motion.removeListener(_onMotionChanged);
    _motion.dispose();
    super.dispose();
  }

  void _onMotionChanged() {
    if (mounted) setState(() {});
  }

  void _snapClosedImmediate() {
    _isDragging = false;
    _dragAccepted = false;
    _motion.value = 0.0;
  }

  Motion _springFor(BuildContext context, {required bool opening}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return const NoMotion();
    }
    return opening
        ? const CupertinoMotion.bouncy(
            duration: Duration(milliseconds: 420),
            extraBounce: 0.04,
            snapToEnd: true,
          )
        : const CupertinoMotion.snappy(
            duration: Duration(milliseconds: 300),
            snapToEnd: true,
          );
  }

  void _openWithSpring({
    double velocityProgressPerSec = 0,
    bool forceFromController = false,
  }) {
    if (!_supportsDeck || (!forceFromController && !widget.enabled) || !mounted) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final box = context.findRenderObject() as RenderBox?;
    if (_anchorY <= 0 && box != null) {
      _anchorY = box.size.height * 0.62;
    }
    _motion.motion = _springFor(context, opening: true);
    _motion.animateTo(1.0, withVelocity: velocityProgressPerSec);
  }

  void _closeWithSpring({double velocityProgressPerSec = 0}) {
    if (!mounted) return;
    _manageMode = false;
    _colorPickerEntryId = null;
    _archivedExpanded = false;
    _motion.motion = _springFor(context, opening: false);
    _motion.animateTo(0.0, withVelocity: velocityProgressPerSec);
  }

  void _onPointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    if (_activePointers.length > 1) {
      _dragSawMultiTouch = true;
    }
  }

  void _onPointerEnd(PointerEvent event) {
    _activePointers.remove(event.pointer);
  }

  void _onContentDragDown(DragDownDetails details) {
    if (!_contentDragEnabled || (_supportsDeck && _motion.value > 0.12)) {
      _dragStartX = null;
      _accumDx = 0;
      _dragAccepted = false;
      return;
    }
    _dragStartX = details.localPosition.dx;
    _accumDx = 0;
    _dragSawMultiTouch = _activePointers.length > 1;
  }

  void _onContentDragStart(DragStartDetails details) {
    if (!_contentDragEnabled || (_supportsDeck && _motion.value > 0.12)) {
      _dragAccepted = false;
      return;
    }
    _isDragging = true;
    _dragAccepted = false;
    _crossedMorphHaptic = false;
    _dragStartX ??= details.localPosition.dx;
    _accumDx = details.localPosition.dx - _dragStartX!;
    if (_activePointers.length > 1) {
      _dragSawMultiTouch = true;
    }
    final box = context.findRenderObject() as RenderBox?;
    final localY = box == null
        ? details.localPosition.dy
        : box.globalToLocal(details.globalPosition).dy;
    _anchorY = localY;
  }

  void _onContentDragUpdate(DragUpdateDetails details) {
    if (!_isDragging || !_contentDragEnabled) return;
    if (_activePointers.length > 1) {
      _dragSawMultiTouch = true;
    }
    _accumDx = _dragStartX != null
        ? (details.localPosition.dx - _dragStartX!)
        : (_accumDx + details.delta.dx);
    if (!_supportsDeck || _dragSawMultiTouch) return;
    if (!_dragAccepted) {
      // 只响应明确的右滑动作，左滑绝不触发左侧把手显现
      if (_accumDx <= 6) return;
      _dragAccepted = true;
      FocusManager.instance.primaryFocus?.unfocus();
      unawaited(HapticFeedback.lightImpact());
    }
    final next = ((_accumDx - 6) / _dragSpanPx).clamp(0.0, 1.0);
    if (!_crossedMorphHaptic && next >= _pillThreshold) {
      _crossedMorphHaptic = true;
      unawaited(HapticFeedback.selectionClick());
    }
    _motion.value = next;
  }

  void _onContentDragEnd(DragEndDetails details) {
    final sawMultiTouch = _dragSawMultiTouch;
    _dragStartX = null;
    _dragSawMultiTouch = false;
    if (!_isDragging) {
      _accumDx = 0;
      return;
    }
    final wasAccepted = _dragAccepted;
    final dx = _accumDx;
    _isDragging = false;
    _dragAccepted = false;
    _accumDx = 0;
    final vxPx = details.primaryVelocity ?? 0;
    if (!wasAccepted) {
      if (!sawMultiTouch &&
          widget.enabled &&
          _supportsSwipeLeft &&
          (!_supportsDeck || _motion.value <= 0.05) &&
          (vxPx < -260 || dx <= -48)) {
        widget.onSwipeLeft?.call();
      }
      if (_supportsDeck && _motion.value > 0.001) _closeWithSpring();
      return;
    }
    if (!_supportsDeck) return;
    final vxProgress = (vxPx / _dragSpanPx).clamp(-6.0, 6.0);
    if (_motion.value >= _openSnapThreshold || vxPx > 320) {
      _openWithSpring(velocityProgressPerSec: math.max(0.0, vxProgress));
    } else {
      _closeWithSpring(velocityProgressPerSec: math.min(0.0, vxProgress));
    }
  }

  void _onContentDragCancel() {
    _dragStartX = null;
    _dragSawMultiTouch = false;
    _accumDx = 0;
    if (!_isDragging) return;
    _isDragging = false;
    _dragAccepted = false;
    if (!_supportsDeck) return;
    if (_motion.value >= _openSnapThreshold) {
      _openWithSpring();
    } else {
      _closeWithSpring();
    }
  }

  void _onOverlayDragStart(DragStartDetails details) {
    _isDragging = true;
  }

  void _onOverlayDragUpdate(DragUpdateDetails details) {
    if (!_isDragging) return;
    final next = (_motion.value + details.delta.dx / _dragSpanPx).clamp(
      0.0,
      1.0,
    );
    _motion.value = next;
  }

  void _onOverlayDragEnd(DragEndDetails details) {
    if (!_isDragging) return;
    _isDragging = false;
    final vxPx = details.primaryVelocity ?? 0;
    final vxProgress = (vxPx / _dragSpanPx).clamp(-6.0, 6.0);
    if (vxPx < -260 || _motion.value < 0.65) {
      _closeWithSpring(velocityProgressPerSec: math.min(0.0, vxProgress));
    } else {
      _openWithSpring(velocityProgressPerSec: math.max(0.0, vxProgress));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _motion.value.clamp(0.0, 1.0);
    final isOpen = _motion.value > 0.5;
    final showOverlay = _supportsDeck && _isVisuallyActive;

    final bodyWithGesture = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerUp: _onPointerEnd,
      onPointerCancel: _onPointerEnd,
      child: GestureDetector(
        key: const Key('swipeDeckContentGesture'),
        behavior: HitTestBehavior.translucent,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragDown: _contentDragEnabled ? _onContentDragDown : null,
        onHorizontalDragStart:
            _contentDragEnabled ? _onContentDragStart : null,
        onHorizontalDragUpdate:
            _contentDragEnabled ? _onContentDragUpdate : null,
        onHorizontalDragEnd: _contentDragEnabled ? _onContentDragEnd : null,
        onHorizontalDragCancel:
            _contentDragEnabled ? _onContentDragCancel : null,
        child: widget.child,
      ),
    );

    // 始终维持 PopScope -> LayoutBuilder -> Stack 稳定树结构，
    // 防止从 0 启动拖拽激活叠层时销毁外层 GestureDetector 触发 cancel。
    return PopScope(
      canPop: !showOverlay || !isOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && showOverlay && isOpen) {
          _closeWithSpring();
        }
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              bodyWithGesture,
              if (showOverlay) _buildScrimLayer(context, p, isOpen),
              if (showOverlay) _buildMorphingDeckLayer(context, size, p),
            ],
          );
        },
      ),
    );
  }

  Widget _buildScrimLayer(BuildContext context, double p, bool isOpen) {
    final scrimAlpha = 0.18 * Curves.easeOut.transform(p);
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: !isOpen && !_isDragging,
        child: GestureDetector(
          key: const Key('nodeDeckScrim'),
          behavior: HitTestBehavior.opaque,
          onTap: isOpen ? () => _closeWithSpring() : null,
          onHorizontalDragStart: _onOverlayDragStart,
          onHorizontalDragUpdate: _onOverlayDragUpdate,
          onHorizontalDragEnd: _onOverlayDragEnd,
          onHorizontalDragCancel: () {
            _isDragging = false;
            if (_motion.value < 0.65) _closeWithSpring();
          },
          child: ColoredBox(color: Colors.black.withValues(alpha: scrimAlpha)),
        ),
      ),
    );
  }

  Widget _buildMorphingDeckLayer(
    BuildContext context,
    Size viewport,
    double p,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);
    final bottomGap = math.max(82.0, minTarget + 24.0);

    final deckData = _collectDeckData();
    final archivedExtraHeight = deckData.archivedEntries.isEmpty
        ? 0.0
        : (_archivedExpanded
              ? 44.0 + deckData.archivedEntries.length * 56.0
              : 42.0);
    final naturalContentHeight = _manageMode
        ? (deckData.pinnedEntries.length * 64.0 +
              deckData.editableEntries.length * 76.0 +
              (_colorPickerEntryId != null ? 46.0 : 0.0) +
              archivedExtraHeight)
        : (deckData.naturalCardsHeight + archivedExtraHeight);
    final naturalDeckHeight = 70.0 + naturalContentHeight + 16.0;
    final maxDeckHeight = math.max(220.0, viewport.height * 0.72);
    final deckWidth = math.min(
      math.max(viewport.width * 0.78, math.min(viewport.width - 16, 220.0)),
      314.0,
    );
    final deckHeight = math.min(naturalDeckHeight, maxDeckHeight);

    final deckLeft = 12.0;
    final deckTop = math.max(
      24.0,
      viewport.height - bottomGap - deckHeight,
    );
    final deckRect = Rect.fromLTWH(deckLeft, deckTop, deckWidth, deckHeight);

    // 阶段 1：左边缘层叠图标胶囊把手从无到有伸展
    final safeAnchorY = (_anchorY <= 0 ? viewport.height * 0.62 : _anchorY)
        .clamp(120.0, math.max(140.0, viewport.height - bottomGap - 44.0));
    final stage1 = (p / _pillThreshold).clamp(0.0, 1.0);
    final stage1Curve = Curves.easeOutCubic.transform(stage1);
    final pillW = lerpDouble(18.0, 62.0, stage1Curve)!;
    final pillH = lerpDouble(46.0, 66.0, stage1Curve)!;
    final pillRect = Rect.fromLTWH(
      0,
      safeAnchorY - pillH / 2,
      pillW,
      pillH,
    );

    // 阶段 2：胶囊把手 1:1 弹性形变为左下角悬浮叠层卡片面板
    final stage2Raw = ((p - _pillThreshold) / (1.0 - _pillThreshold)).clamp(
      0.0,
      1.0,
    );
    final morphT = Curves.easeOutCubic.transform(stage2Raw);

    final currentRect = Rect.lerp(pillRect, deckRect, morphT)!;
    // 贴边胶囊态左侧保持直角避免露缝；一旦进入阶段 2 离边即前置缓出补齐左圆角
    final leftRadiusT = Curves.easeOutCubic.transform(
      (stage2Raw / 0.28).clamp(0.0, 1.0),
    );
    final leftRadius = lerpDouble(0.0, 24.0, leftRadiusT)!;
    final rightRadius = lerpDouble(28.0, 24.0, morphT)!;
    final borderRadius = BorderRadius.horizontal(
      left: Radius.circular(leftRadius),
      right: Radius.circular(rightRadius),
    );

    final pillBg = scheme.surfaceContainerHigh.withValues(
      alpha: dark ? 0.90 : 0.94,
    );
    final panelBg = dark ? scheme.surfaceContainerHigh : const Color(0xFFF7F8FA);
    final containerColor = Color.lerp(pillBg, panelBg, morphT)!;

    final shellOpacity = stage2Raw > 0 ? 1.0 : stage1Curve;
    final pillIconOpacity = (1.0 - stage2Raw * 2.8).clamp(0.0, 1.0);
    final contentOpacity = ((stage2Raw - 0.08) / 0.72).clamp(0.0, 1.0);
    final iconScale = lerpDouble(0.62, 1.06, stage1Curve)!;

    return Positioned(
      left: currentRect.left,
      top: currentRect.top,
      width: math.max(1.0, currentRect.width),
      height: math.max(1.0, currentRect.height),
      child: Opacity(
        opacity: shellOpacity,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: _manageMode ? null : _onOverlayDragStart,
          onHorizontalDragUpdate: _manageMode ? null : _onOverlayDragUpdate,
          onHorizontalDragEnd: _manageMode ? null : _onOverlayDragEnd,
          onHorizontalDragCancel: _manageMode
              ? null
              : () {
                  _isDragging = false;
                  if (_motion.value < 0.65) _closeWithSpring();
                },
          child: Material(
            key: const ValueKey<String>('nodeCategoryDeckPanel'),
            // 关闭 Material 默认 200ms 隐式动画，避免逐帧弹簧形变时 shape 被反复打断导致圆角滞后
            animationDuration: Duration.zero,
            color: containerColor,
            elevation: lerpDouble(4, 10, morphT)!,
            shadowColor: Colors.black.withValues(alpha: dark ? 0.44 : 0.18),
            shape: RoundedRectangleBorder(
              borderRadius: borderRadius,
              side: BorderSide(
                color: scheme.outlineVariant.withValues(
                  alpha: lerpDouble(0.55, 0.78, morphT)!,
                ),
                width: 0.9,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                // 过渡期胶囊层叠图标（随形变展开淡出）
                if (pillIconOpacity > 0.01)
                  IgnorePointer(
                    child: Center(
                      child: Opacity(
                        opacity: pillIconOpacity,
                        child: Transform.scale(
                          scale: iconScale,
                          child: Icon(
                            Icons.layers_outlined,
                            size: 24,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                // 目标悬浮叠层卡片面板内容（以目标宽度固定排版 + 裁剪缩放，防止过渡途中布局溢出）
                if (contentOpacity > 0.01)
                  IgnorePointer(
                    ignoring: p < 0.55,
                    child: Opacity(
                      opacity: contentOpacity,
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: deckWidth,
                        maxWidth: deckWidth,
                        minHeight: deckHeight,
                        maxHeight: deckHeight,
                        child: Transform.scale(
                          scale: lerpDouble(0.84, 1.0, morphT)!,
                          alignment: Alignment.bottomLeft,
                          child: _buildDeckPanelBody(
                            context: context,
                            deckData: deckData,
                            spreadFactor: lerpDouble(0.76, 1.0, morphT)!,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  _DeckData _collectDeckData() {
    final axisState = ref.watch(eventAxisProvider);
    final colorStyle = DeckColorStyle.fromStorageKey(
      ref.watch(settingsProvider.select((s) => s.deckColorStyle)),
    );
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;

    if (widget.viewMode == TimelineViewMode.period) {
      final activeSlotId = ref.watch(activePeriodSlotIdProvider);
      final activeSlots = axisState.activePeriodSlots;
      final archivedSlots = axisState.archivedPeriodSlots;
      final countsBySlot = <String, int>{};
      for (final ev in widget.dayEvents) {
        final matched = EventAxisNotifier.matchPeriodSlot(
          ev.startTime,
          activeSlots,
        );
        countsBySlot[matched.id] = (countsBySlot[matched.id] ?? 0) + 1;
      }

      _DeckEntry buildPeriodEntry(PeriodSlot slot, int index, int count) {
        final accent = Color(slot.colorArgb);
        final visual = AppColors.resolveDeckVisual(
          style: colorStyle,
          accent: accent,
          dark: dark,
          selected: false,
          scheme: scheme,
        );
        return _DeckEntry(
          id: slot.id,
          title: slot.label,
          subtitle: '${slot.rangeLabel} · ${countsBySlot[slot.id] ?? 0} 项',
          icon: periodSlotIconAt(slot.iconIndex),
          fillColor: visual.fill,
          textColor: visual.textColor,
          accentColor: accent,
          periodSlot: slot,
          itemIndex: index,
          itemCount: count,
        );
      }

      final allVisual = AppColors.resolveDeckVisual(
        style: colorStyle,
        accent: null,
        dark: dark,
        selected: false,
        scheme: scheme,
      );
      final pinnedEntries = <_DeckEntry>[
        _DeckEntry(
          id: null,
          title: '全部时段',
          subtitle:
              '${widget.dayEvents.length} 条日程 · ${activeSlots.length} 个时段',
          icon: Icons.layers_outlined,
          fillColor: allVisual.fill,
          textColor: allVisual.textColor,
        ),
      ];
      final editableEntries = <_DeckEntry>[
        for (int i = 0; i < activeSlots.length; i++)
          buildPeriodEntry(activeSlots[i], i, activeSlots.length),
      ];
      final archivedEntries = <_DeckEntry>[
        for (int i = 0; i < archivedSlots.length; i++)
          buildPeriodEntry(archivedSlots[i], i, archivedSlots.length),
      ];

      return _DeckData(
        headerTitle: '时段节点',
        addTooltip: '新建时段',
        manageTooltip: _manageMode ? '完成编辑' : '编辑分类',
        activeId: activeSlotId,
        colorStyle: colorStyle,
        pinnedEntries: pinnedEntries,
        editableEntries: editableEntries,
        archivedEntries: archivedEntries,
      );
    }

    // 行为链模式：管理当日触发点节点
    final activeNodeId = ref.watch(activeChainNodeIdProvider);
    final dayData = ref.read(eventAxisProvider.notifier).resolveDay(widget.day);
    final allNodes = dayData.nodes;
    final activeNodes = dayData.activeNodes;
    final archivedNodes = dayData.archivedNodes;
    final eventsById = <String, Event>{
      for (final ev in widget.dayEvents) ev.id: ev,
    };
    final countByNode = <String, ({int total, int done})>{};
    for (final n in allNodes) {
      var total = 0;
      var done = 0;
      for (final evId in n.eventIds) {
        if (eventsById.containsKey(evId)) {
          total++;
          if (axisState.doneEventIds.contains(evId)) done++;
        }
      }
      countByNode[n.id] = (total: total, done: done);
    }
    var doneNodes = 0;
    for (final n in activeNodes) {
      final counts = countByNode[n.id] ?? (total: 0, done: 0);
      if (counts.total > 0 && counts.done == counts.total) {
        doneNodes++;
      }
    }

    _DeckEntry buildTriggerEntry(TriggerNode node, int index, int count) {
      final colorArgb = node.colorArgb ?? AppColors.eventPaletteArgb[0];
      final accent = Color(colorArgb);
      final visual = AppColors.resolveDeckVisual(
        style: colorStyle,
        accent: accent,
        dark: dark,
        selected: false,
        scheme: scheme,
      );
      final counts = countByNode[node.id] ?? (total: 0, done: 0);
      final nodeDone = counts.total > 0 && counts.done == counts.total;
      return _DeckEntry(
        id: node.id,
        title: node.title,
        subtitle: counts.total == 0
            ? '待添加动作'
            : (nodeDone
                  ? '已完成 ${counts.done}/${counts.total}'
                  : '${counts.done}/${counts.total} 已完成'),
        icon: nodeDone
            ? Icons.check_circle_outline_rounded
            : Icons.bolt_rounded,
        fillColor: visual.fill,
        textColor: visual.textColor,
        accentColor: accent,
        triggerNode: node,
        itemIndex: index,
        itemCount: count,
      );
    }

    final allChainVisual = AppColors.resolveDeckVisual(
      style: colorStyle,
      accent: null,
      dark: dark,
      selected: false,
      scheme: scheme,
    );
    final pinnedEntries = <_DeckEntry>[
      _DeckEntry(
        id: null,
        title: '全部节点',
        subtitle: activeNodes.isEmpty
            ? '暂无触发点 · 点右上角 + 添加'
            : '${activeNodes.length} 个触发点 · $doneNodes/${activeNodes.length} 已完成',
        icon: Icons.layers_outlined,
        fillColor: allChainVisual.fill,
        textColor: allChainVisual.textColor,
      ),
    ];
    final editableEntries = <_DeckEntry>[
      for (int i = 0; i < activeNodes.length; i++)
        buildTriggerEntry(activeNodes[i], i, activeNodes.length),
    ];
    final archivedEntries = <_DeckEntry>[
      for (int i = 0; i < archivedNodes.length; i++)
        buildTriggerEntry(archivedNodes[i], i, archivedNodes.length),
    ];

    return _DeckData(
      headerTitle: '行为节点',
      addTooltip: '新建触发点',
      manageTooltip: _manageMode ? '完成编辑' : '编辑分类',
      activeId: activeNodeId,
      colorStyle: colorStyle,
      pinnedEntries: pinnedEntries,
      editableEntries: editableEntries,
      archivedEntries: archivedEntries,
    );
  }

  Widget _buildDeckPanelBody({
    required BuildContext context,
    required _DeckData deckData,
    required double spreadFactor,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);
    final animDuration = AppMotion.resolve(context, AppMotion.medium);
    final disableAnim = MediaQuery.disableAnimationsOf(context);

    final layout = deckData.computeLayout(spreadFactor: spreadFactor);

    return Column(
      mainAxisSize: MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 8, 6),
          child: Row(
            children: <Widget>[
              Expanded(
                flex: 2,
                child: Text(
                  deckData.headerTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              Flexible(
                flex: 3,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (widget.viewMode == TimelineViewMode.chain)
                          IconButton(
                            key: const Key('nodeDeckTemplatesBtn'),
                            tooltip: '行为链模板库',
                            constraints: BoxConstraints(
                              minWidth: minTarget,
                              minHeight: minTarget,
                            ),
                            icon: const Icon(
                              Icons.bookmarks_outlined,
                              size: 20,
                            ),
                            onPressed: () =>
                                unawaited(_openTemplatesFromDeck()),
                          ),
                        IconButton(
                          key: const Key('nodeDeckAddBtn'),
                          tooltip: deckData.addTooltip,
                          constraints: BoxConstraints(
                            minWidth: minTarget,
                            minHeight: minTarget,
                          ),
                          icon: const Icon(Icons.add_rounded, size: 22),
                          onPressed: () => unawaited(_handleAddPressed()),
                        ),
                        IconButton(
                          key: const Key('nodeDeckManageBtn'),
                          tooltip: deckData.manageTooltip,
                          constraints: BoxConstraints(
                            minWidth: minTarget,
                            minHeight: minTarget,
                          ),
                          icon: Icon(
                            _manageMode
                                ? Icons.check_rounded
                                : Icons.edit_outlined,
                            size: 20,
                          ),
                          onPressed: () => setState(() {
                            _manageMode = !_manageMode;
                            _colorPickerEntryId = null;
                          }),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (_manageMode) ...<Widget>[
                  for (final entry in deckData.pinnedEntries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _buildPinnedManageCard(
                        entry: entry,
                        colorStyle: deckData.colorStyle,
                        selected: deckData.activeId == entry.id,
                        scheme: scheme,
                        dark: dark,
                      ),
                    ),
                  if (deckData.editableEntries.isNotEmpty)
                    SlidableAutoCloseBehavior(
                      child: ReorderableListView.builder(
                        key: const Key('nodeDeckReorderList'),
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        buildDefaultDragHandles: false,
                        itemCount: deckData.editableEntries.length,
                        proxyDecorator: (child, index, animation) => Material(
                          color: Colors.transparent,
                          elevation: 6,
                          borderRadius: BorderRadius.circular(18),
                          child: child,
                        ),
                        onReorderItem: (oldIndex, newIndex) {
                          unawaited(HapticFeedback.selectionClick());
                          _reorderEditable(oldIndex, newIndex);
                        },
                        itemBuilder: (context, index) => _buildManageCard(
                          entry: deckData.editableEntries[index],
                          index: index,
                          colorStyle: deckData.colorStyle,
                          selected:
                              deckData.activeId ==
                              deckData.editableEntries[index].id,
                          scheme: scheme,
                          dark: dark,
                        ),
                      ),
                    ),
                ] else
                  AnimatedContainer(
                    duration: animDuration,
                    curve: AppMotion.emphasized,
                    height: layout.totalHeight,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        for (int i = 0; i < deckData.entries.length; i++)
                          _buildStackedCard(
                            entry: deckData.entries[i],
                            index: i,
                            top: layout.tops[i],
                            height: layout.heights[i],
                            colorStyle: deckData.colorStyle,
                            selected: deckData.activeId == deckData.entries[i].id,
                            animDuration: animDuration,
                            disableAnim: disableAnim,
                            scheme: scheme,
                            dark: dark,
                          ),
                      ],
                    ),
                  ),
                if (deckData.archivedEntries.isNotEmpty)
                  _buildArchivedSection(
                    context: context,
                    archivedEntries: deckData.archivedEntries,
                    scheme: scheme,
                    dark: dark,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPinnedManageCard({
    required _DeckEntry entry,
    required DeckColorStyle colorStyle,
    required bool selected,
    required ColorScheme scheme,
    required bool dark,
  }) {
    final visual = AppColors.resolveDeckVisual(
      style: colorStyle,
      accent: null,
      dark: dark,
      selected: selected,
      scheme: scheme,
    );
    final subColor = visual.textColor.withValues(alpha: 0.72);

    return Container(
      key: ValueKey<String>('deckPinnedCard-${entry.id ?? "all"}'),
      decoration: BoxDecoration(
        color: visual.fill,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: visual.border, width: visual.borderWidth),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            if (!selected) {
              if (widget.viewMode == TimelineViewMode.period) {
                ref.read(activePeriodSlotIdProvider.notifier).state = entry.id;
              } else if (widget.viewMode == TimelineViewMode.chain) {
                ref.read(activeChainNodeIdProvider.notifier).state = entry.id;
              }
            }
            _closeWithSpring();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
            child: Row(
              children: <Widget>[
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: visual.iconBg,
                    shape: visual.iconShape,
                    borderRadius: visual.iconShape == BoxShape.circle
                        ? null
                        : BorderRadius.circular(8),
                  ),
                  child: Icon(entry.icon, size: 16, color: visual.iconColor),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.blockTitle.copyWith(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: visual.textColor,
                        ),
                      ),
                      Text(
                        entry.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.axisTick.copyWith(color: subColor),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildManageCard({
    required _DeckEntry entry,
    required int index,
    required DeckColorStyle colorStyle,
    required bool selected,
    required ColorScheme scheme,
    required bool dark,
  }) {
    final accent = entry.accentColor ?? Color(AppColors.eventPaletteArgb[0]);
    final visual = AppColors.resolveDeckVisual(
      style: colorStyle,
      accent: accent,
      dark: dark,
      selected: selected,
      scheme: scheme,
    );
    final subColor = visual.textColor.withValues(alpha: 0.72);
    final isColorPickerOpen = _colorPickerEntryId == entry.id;

    return Padding(
      key: ValueKey<String>('deckManageItem-${entry.id}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Slidable(
          key: ValueKey<String>('deckArchiveSwipe-${entry.id}'),
          groupTag: 'node_deck_manage_items',
          dragStartBehavior: DragStartBehavior.down,
          startActionPane: ActionPane(
            motion: const BehindMotion(),
            extentRatio: 0.28,
            dismissible: DismissiblePane(
              dismissThreshold: 0.45,
              closeOnCancel: true,
              confirmDismiss: () async {
                _archiveEntry(entry);
                return false;
              },
              onDismissed: () {},
            ),
            children: <Widget>[
              CustomSlidableAction(
                onPressed: (_) => _archiveEntry(entry),
                backgroundColor: scheme.secondaryContainer,
                foregroundColor: scheme.onSecondaryContainer,
                borderRadius: BorderRadius.circular(18),
                padding: EdgeInsets.zero,
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.archive_outlined, size: 17),
                      SizedBox(width: 4),
                      Text(
                        '归档',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          child: Container(
            decoration: BoxDecoration(
              color: visual.fill,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: visual.border,
                width: visual.borderWidth,
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.24 : 0.06),
                  blurRadius: 6,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Material(
              color: Colors.transparent,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  InkWell(
                    onTap: () => unawaited(_editEntry(entry)),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                      child: LayoutBuilder(
                        builder: (context, rowConstraints) {
                          final ultraCompact = rowConstraints.maxWidth < 120;
                          return Row(
                            children: <Widget>[
                              if (!ultraCompact) ...<Widget>[
                                Container(
                                  width: 26,
                                  height: 26,
                                  decoration: BoxDecoration(
                                    color: visual.iconBg,
                                    shape: visual.iconShape,
                                    borderRadius:
                                        visual.iconShape == BoxShape.circle
                                        ? null
                                        : BorderRadius.circular(8),
                                  ),
                                  child: Icon(
                                    entry.icon,
                                    size: 16,
                                    color: visual.iconColor,
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      entry.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.blockTitle.copyWith(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: visual.textColor,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      entry.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.axisTick.copyWith(
                                        color: subColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                key: ValueKey<String>(
                                  'deckColorBtn-${entry.id}',
                                ),
                                tooltip: '设置颜色',
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(
                                  minWidth: 24,
                                  minHeight: 28,
                                ),
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(24, 28),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  padding: EdgeInsets.zero,
                                ),
                                onPressed: () {
                                  setState(() {
                                    _colorPickerEntryId = isColorPickerOpen
                                        ? null
                                        : entry.id;
                                  });
                                },
                                icon: Container(
                                  width: 17,
                                  height: 17,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: accent,
                                    border: Border.all(
                                      color: Colors.white,
                                      width: 1.5,
                                    ),
                                    boxShadow: <BoxShadow>[
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: 0.16,
                                        ),
                                        blurRadius: 2,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              _buildMiniManageBtn(
                                key: ValueKey<String>('deckEdit-${entry.id}'),
                                tooltip: '编辑',
                                icon: Icons.edit_outlined,
                                color: visual.textColor,
                                onTap: () => unawaited(_editEntry(entry)),
                              ),
                              ReorderableDragStartListener(
                                key: ValueKey<String>(
                                  'deckDragHandle-${entry.id}',
                                ),
                                index: index,
                                child: SizedBox(
                                  width: 24,
                                  height: 30,
                                  child: Icon(
                                    Icons.drag_handle_rounded,
                                    size: 18,
                                    color: visual.textColor.withValues(
                                      alpha: 0.72,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                  if (isColorPickerOpen)
                    Padding(
                      key: ValueKey<String>('deckColorPalette-${entry.id}'),
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: <Widget>[
                          for (final argb in AppColors.eventPaletteArgb)
                            GestureDetector(
                              key: ValueKey<String>(
                                'deckColorSwatch-${entry.id}-$argb',
                              ),
                              onTap: () => _applyEntryColor(entry, argb),
                              child: Container(
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Color(argb),
                                  border: accent.toARGB32() == argb
                                      ? Border.all(
                                          color: scheme.onSurface,
                                          width: 2.2,
                                        )
                                      : Border.all(
                                          color: Colors.white.withValues(
                                            alpha: 0.7,
                                          ),
                                          width: 1,
                                        ),
                                ),
                                child: accent.toARGB32() == argb
                                    ? const Icon(
                                        Icons.check_rounded,
                                        size: 13,
                                        color: Colors.white,
                                      )
                                    : null,
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildArchivedSection({
    required BuildContext context,
    required List<_DeckEntry> archivedEntries,
    required ColorScheme scheme,
    required bool dark,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            key: const Key('nodeDeckArchivedToggle'),
            borderRadius: BorderRadius.circular(12),
            onTap: () =>
                setState(() => _archivedExpanded = !_archivedExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.archive_outlined,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '已归档 (${archivedEntries.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Icon(
                    _archivedExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_archivedExpanded)
            for (final entry in archivedEntries)
              Padding(
                key: ValueKey<String>('deckArchivedCard-${entry.id}'),
                padding: const EdgeInsets.only(top: 6),
                child: Container(
                  decoration: BoxDecoration(
                    color: entry.fillColor.withValues(alpha: dark ? 0.65 : 0.78),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.42),
                      width: 0.8,
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        entry.icon,
                        size: 16,
                        color: entry.textColor.withValues(alpha: 0.72),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: entry.textColor.withValues(alpha: 0.82),
                          ),
                        ),
                      ),
                      _buildMiniManageBtn(
                        key: ValueKey<String>('deckUnarchive-${entry.id}'),
                        tooltip: '恢复',
                        icon: Icons.unarchive_outlined,
                        color: scheme.primary,
                        onTap: () => _unarchiveEntry(entry),
                      ),
                      _buildMiniManageBtn(
                        key: ValueKey<String>('deckDeleteArchived-${entry.id}'),
                        tooltip: '删除',
                        icon: Icons.delete_outline_rounded,
                        color: scheme.error,
                        onTap: () => _deleteEntry(entry),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Widget _buildStackedCard({
    required _DeckEntry entry,
    required int index,
    required double top,
    required double height,
    required DeckColorStyle colorStyle,
    required bool selected,
    required Duration animDuration,
    required bool disableAnim,
    required ColorScheme scheme,
    required bool dark,
  }) {
    final visual = AppColors.resolveDeckVisual(
      style: colorStyle,
      accent: entry.accentColor,
      dark: dark,
      selected: selected,
      scheme: scheme,
    );
    final subColor = visual.textColor.withValues(alpha: 0.72);

    Widget cardBody = AnimatedContainer(
      duration: animDuration,
      curve: AppMotion.emphasized,
      decoration: BoxDecoration(
        color: visual.fill,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: visual.border, width: visual.borderWidth),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.28 : 0.08),
            blurRadius: 8,
            offset: const Offset(0, -1),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => unawaited(_onEntryTap(entry, selected: selected)),
          onLongPress:
              (entry.periodSlot != null || entry.triggerNode != null)
              ? () {
                  unawaited(HapticFeedback.mediumImpact());
                  setState(() {
                    _manageMode = true;
                    _colorPickerEntryId = null;
                  });
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: visual.iconBg,
                    shape: visual.iconShape,
                    borderRadius: visual.iconShape == BoxShape.circle
                        ? null
                        : BorderRadius.circular(8),
                  ),
                  child: Icon(entry.icon, size: 17, color: visual.iconColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.blockTitle.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: visual.textColor,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        entry.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.axisTick.copyWith(color: subColor),
                      ),
                    ],
                  ),
                ),
                if (selected)
                  Container(
                    key: const Key('nodeDeckSelectedCheck'),
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: dark ? Colors.white : const Color(0xFF1F3B36),
                    ),
                    child: Icon(
                      Icons.check_rounded,
                      size: 15,
                      color: dark ? const Color(0xFF1A1C1E) : Colors.white,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    if (!disableAnim) {
      cardBody = cardBody
          .animate(key: ValueKey<String>('animCard-${entry.id ?? "all"}'))
          .fadeIn(
            duration: const Duration(milliseconds: 220),
            delay: Duration(milliseconds: math.min(index * 28, 160)),
          )
          .slideX(
            begin: -0.05,
            end: 0,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          );
    }

    return AnimatedPositioned(
      key: ValueKey<String>('nodeDeckCard-${entry.id ?? "all"}'),
      duration: animDuration,
      curve: AppMotion.emphasized,
      left: 0,
      right: 0,
      top: top,
      height: height,
      child: cardBody,
    );
  }

  Widget _buildMiniManageBtn({
    required Key key,
    required String tooltip,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return IconButton(
      key: key,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 24, minHeight: 28),
      style: IconButton.styleFrom(
        minimumSize: const Size(24, 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: EdgeInsets.zero,
      ),
      onPressed: onTap,
      icon: Icon(icon, size: 17, color: color),
    );
  }

  Future<void> _openTemplatesFromDeck() async {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final target = UiScale.minTouchTargetOf(context);
    final inversePrimary = Theme.of(context).colorScheme.inversePrimary;
    _closeWithSpring();
    await showChainTemplatesSheet(
      context: context,
      ref: ref,
      day: widget.day,
      onApplied: (tplName, previousSnapshot) {
        if (!mounted) return;
        if (ref.read(activeChainNodeIdProvider) != null) {
          ref.read(activeChainNodeIdProvider.notifier).state = null;
        }
        messenger
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              duration: AppConstants.undoSnackbarDuration,
              content: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text('已套用模板「$tplName」'),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: Size(target, target),
                      foregroundColor: inversePrimary,
                    ),
                    onPressed: () {
                      messenger.hideCurrentSnackBar();
                      ref
                          .read(eventAxisProvider.notifier)
                          .restoreDay(widget.day, previousSnapshot);
                    },
                    child: const Text('撤销'),
                  ),
                ],
              ),
            ),
          );
      },
    );
  }

  Future<void> _onEntryTap(_DeckEntry entry, {required bool selected}) async {
    if (_manageMode) {
      if (entry.periodSlot != null || entry.triggerNode != null) {
        await _editEntry(entry);
      }
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    if (!selected) {
      if (widget.viewMode == TimelineViewMode.period) {
        ref.read(activePeriodSlotIdProvider.notifier).state = entry.id;
      } else if (widget.viewMode == TimelineViewMode.chain) {
        ref.read(activeChainNodeIdProvider.notifier).state = entry.id;
      }
    }
    _closeWithSpring();
  }

  Future<void> _handleAddPressed() async {
    if (widget.viewMode == TimelineViewMode.period) {
      final created = await _showPeriodSlotDialog(context, ref);
      if (!mounted || created == null) return;
      ref.read(activePeriodSlotIdProvider.notifier).state = created.id;
    } else if (widget.viewMode == TimelineViewMode.chain) {
      final created = await showTriggerNodeDialog(
        context,
        ref,
        day: widget.day,
      );
      if (!mounted || created == null) return;
      if (ref.read(activeChainNodeIdProvider) != null) {
        ref.read(activeChainNodeIdProvider.notifier).state = created.id;
      }
    }
  }

  Future<void> _editEntry(_DeckEntry entry) async {
    if (entry.periodSlot != null) {
      await _showPeriodSlotDialog(
        context,
        ref,
        editing: entry.periodSlot,
        onDelete: () => _deleteEntry(entry),
      );
    } else if (entry.triggerNode != null) {
      await showTriggerNodeDialog(
        context,
        ref,
        day: widget.day,
        editing: entry.triggerNode,
        onDelete: () => _deleteEntry(entry),
      );
    }
  }

  void _reorderEditable(int oldIndex, int newIndex) {
    final axis = ref.read(eventAxisProvider.notifier);
    if (widget.viewMode == TimelineViewMode.period) {
      axis.reorderPeriodSlots(oldIndex, newIndex);
    } else if (widget.viewMode == TimelineViewMode.chain) {
      axis.reorderTriggers(widget.day, oldIndex, newIndex);
    }
  }

  void _applyEntryColor(_DeckEntry entry, int colorArgb) {
    unawaited(HapticFeedback.selectionClick());
    final axis = ref.read(eventAxisProvider.notifier);
    if (entry.periodSlot != null) {
      axis.updatePeriodSlotColor(entry.periodSlot!.id, colorArgb);
    } else if (entry.triggerNode != null) {
      axis.updateTriggerColor(widget.day, entry.triggerNode!.id, colorArgb);
    }
  }

  void _archiveEntry(_DeckEntry entry) {
    final axis = ref.read(eventAxisProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    final target = UiScale.minTouchTargetOf(context);
    final inversePrimary = Theme.of(context).colorScheme.inversePrimary;

    if (entry.periodSlot != null) {
      final slot = entry.periodSlot!;
      final ok = axis.setPeriodSlotArchived(slot.id, true);
      if (!ok) {
        if (!mounted) return;
        messenger
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text('至少需保留 1 个时段节点'),
            ),
          );
        return;
      }
      unawaited(HapticFeedback.lightImpact());
      if (_colorPickerEntryId == slot.id) {
        setState(() => _colorPickerEntryId = null);
      }
      if (ref.read(activePeriodSlotIdProvider) == slot.id) {
        ref.read(activePeriodSlotIdProvider.notifier).state = null;
      }
      if (!mounted) return;
      messenger
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: AppConstants.undoSnackbarDuration,
            content: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text('已归档「${slot.label}」'),
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: Size(target, target),
                    foregroundColor: inversePrimary,
                  ),
                  onPressed: () {
                    messenger.hideCurrentSnackBar();
                    axis.setPeriodSlotArchived(slot.id, false);
                  },
                  child: const Text('撤销'),
                ),
              ],
            ),
          ),
        );
      return;
    }

    if (entry.triggerNode != null) {
      final node = entry.triggerNode!;
      axis.setTriggerArchived(widget.day, node.id, true);
      unawaited(HapticFeedback.lightImpact());
      if (_colorPickerEntryId == node.id) {
        setState(() => _colorPickerEntryId = null);
      }
      if (ref.read(activeChainNodeIdProvider) == node.id) {
        ref.read(activeChainNodeIdProvider.notifier).state = null;
      }
      if (!mounted) return;
      messenger
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: AppConstants.undoSnackbarDuration,
            content: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text('已归档「${node.title}」'),
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: Size(target, target),
                    foregroundColor: inversePrimary,
                  ),
                  onPressed: () {
                    messenger.hideCurrentSnackBar();
                    axis.setTriggerArchived(widget.day, node.id, false);
                  },
                  child: const Text('撤销'),
                ),
              ],
            ),
          ),
        );
    }
  }

  void _unarchiveEntry(_DeckEntry entry) {
    unawaited(HapticFeedback.selectionClick());
    final axis = ref.read(eventAxisProvider.notifier);
    if (entry.periodSlot != null) {
      axis.setPeriodSlotArchived(entry.periodSlot!.id, false);
    } else if (entry.triggerNode != null) {
      axis.setTriggerArchived(widget.day, entry.triggerNode!.id, false);
    }
  }

  bool _deleteEntry(_DeckEntry entry) {
    final axis = ref.read(eventAxisProvider.notifier);
    if (entry.periodSlot != null) {
      final deleted = axis.deletePeriodSlot(entry.periodSlot!.id);
      if (!deleted) {
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(
              const SnackBar(
                behavior: SnackBarBehavior.floating,
                content: Text('至少需保留 1 个时段节点'),
              ),
            );
        }
        return false;
      }
      if (ref.read(activePeriodSlotIdProvider) == entry.periodSlot!.id) {
        ref.read(activePeriodSlotIdProvider.notifier).state = null;
      }
      return true;
    }
    if (entry.triggerNode != null) {
      axis.deleteTrigger(widget.day, entry.triggerNode!.id);
      if (ref.read(activeChainNodeIdProvider) == entry.triggerNode!.id) {
        ref.read(activeChainNodeIdProvider.notifier).state = null;
      }
      return true;
    }
    return false;
  }
}

class _DeckEntry {
  const _DeckEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.fillColor,
    required this.textColor,
    this.accentColor,
    this.periodSlot,
    this.triggerNode,
    this.itemIndex = 0,
    this.itemCount = 0,
  });

  final String? id;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color fillColor;
  final Color textColor;
  final Color? accentColor;
  final PeriodSlot? periodSlot;
  final TriggerNode? triggerNode;
  final int itemIndex;
  final int itemCount;
}

class _DeckData {
  const _DeckData({
    required this.headerTitle,
    required this.addTooltip,
    required this.manageTooltip,
    required this.activeId,
    required this.colorStyle,
    required this.pinnedEntries,
    required this.editableEntries,
    required this.archivedEntries,
  });

  final String headerTitle;
  final String addTooltip;
  final String manageTooltip;
  final String? activeId;
  final DeckColorStyle colorStyle;
  final List<_DeckEntry> pinnedEntries;
  final List<_DeckEntry> editableEntries;
  final List<_DeckEntry> archivedEntries;

  List<_DeckEntry> get entries => <_DeckEntry>[
    ...pinnedEntries,
    ...editableEntries,
  ];

  double get naturalCardsHeight => computeLayout(spreadFactor: 1.0).totalHeight;

  ({List<double> tops, List<double> heights, double totalHeight}) computeLayout({
    required double spreadFactor,
  }) {
    final peekHeight = 58.0 * spreadFactor;
    const unselectedHeight = 76.0;
    const expandedHeight = 108.0;

    final tops = <double>[];
    final heights = <double>[];
    var cursor = 0.0;
    for (int i = 0; i < entries.length; i++) {
      final isSelected = activeId == entries[i].id;
      final isLast = i == entries.length - 1;
      final h = isSelected
          ? expandedHeight
          : (isLast ? expandedHeight * 0.88 : unselectedHeight);
      tops.add(cursor);
      heights.add(h);
      cursor += isSelected ? (expandedHeight + 6.0 * spreadFactor) : peekHeight;
    }
    final totalHeight = tops.isEmpty ? 0.0 : (tops.last + heights.last + 4.0);
    return (tops: tops, heights: heights, totalHeight: totalHeight);
  }
}

Future<PeriodSlot?> _showPeriodSlotDialog(
  BuildContext context,
  WidgetRef ref, {
  PeriodSlot? editing,
  bool Function()? onDelete,
}) {
  final controller = TextEditingController(text: editing?.label ?? '');
  var startMinutes = editing?.startMinutes ?? 12 * 60;
  var endMinutes = editing?.endMinutes ?? 14 * 60;
  var selectedColor = editing?.colorArgb ?? AppColors.eventPaletteArgb[0];
  var selectedIcon = editing?.iconIndex ?? 4;

  Future<int?> pickMinutes(BuildContext dialogCtx, int initialMinutes) async {
    final safeMin = initialMinutes.clamp(0, AppConstants.minutesPerDay - 1);
    final picked = await showTimePicker(
      context: dialogCtx,
      initialTime: TimeOfDay(hour: safeMin ~/ 60, minute: safeMin % 60),
    );
    if (picked == null) return null;
    return picked.hour * 60 + picked.minute;
  }

  return showDialog<PeriodSlot>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) {
        final scheme = Theme.of(context).colorScheme;
        return AlertDialog(
          title: Text(editing == null ? '新建时段' : '编辑时段'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                TextField(
                  key: const Key('periodSlotNameInput'),
                  controller: controller,
                  autofocus: true,
                  maxLength: 12,
                  decoration: const InputDecoration(
                    labelText: '时段名称',
                    hintText: '如：早间、午休、深夜…',
                  ),
                ),
                const SizedBox(height: 8),
                Text('时间范围', style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('periodStartPickerBtn'),
                        onPressed: () async {
                          final picked = await pickMinutes(
                            dialogContext,
                            startMinutes,
                          );
                          if (picked == null) return;
                          setDialogState(() {
                            startMinutes = picked.clamp(
                              0,
                              AppConstants.minutesPerDay - 30,
                            );
                            if (endMinutes <= startMinutes) {
                              endMinutes = (startMinutes + 60).clamp(
                                startMinutes + 30,
                                AppConstants.minutesPerDay,
                              );
                            }
                          });
                        },
                        child: Text(PeriodSlot.formatMinutes(startMinutes)),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Text('–'),
                    ),
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('periodEndPickerBtn'),
                        onPressed: () async {
                          final picked = await pickMinutes(
                            dialogContext,
                            endMinutes == AppConstants.minutesPerDay
                                ? 23 * 60 + 59
                                : endMinutes,
                          );
                          if (picked == null) return;
                          setDialogState(() {
                            final resolved = picked == 0
                                ? AppConstants.minutesPerDay
                                : picked;
                            endMinutes = resolved.clamp(
                              startMinutes + 30,
                              AppConstants.minutesPerDay,
                            );
                          });
                        },
                        child: Text(PeriodSlot.formatMinutes(endMinutes)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text('卡片颜色', style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final argb in AppColors.eventPaletteArgb)
                      GestureDetector(
                        onTap: () =>
                            setDialogState(() => selectedColor = argb),
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(argb),
                            border: selectedColor == argb
                                ? Border.all(color: scheme.onSurface, width: 2.5)
                                : null,
                          ),
                          child: selectedColor == argb
                              ? const Icon(
                                  Icons.check_rounded,
                                  size: 16,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Text('图标', style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (int idx = 0; idx < kPeriodSlotIcons.length; idx++)
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => setDialogState(() => selectedIcon = idx),
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: selectedIcon == idx
                                ? Color(selectedColor).withValues(alpha: 0.2)
                                : scheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(10),
                            border: selectedIcon == idx
                                ? Border.all(
                                    color: Color(selectedColor),
                                    width: 1.5,
                                  )
                                : null,
                          ),
                          child: Icon(
                            kPeriodSlotIcons[idx],
                            size: 20,
                            color: selectedIcon == idx
                                ? Color(selectedColor)
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: <Widget>[
            if (editing != null && onDelete != null)
              TextButton(
                key: const Key('deckDialogDeleteBtn'),
                style: TextButton.styleFrom(foregroundColor: scheme.error),
                onPressed: () {
                  if (onDelete()) {
                    Navigator.of(dialogContext).pop();
                  }
                },
                child: const Text('删除'),
              ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('periodSlotSaveBtn'),
              onPressed: () {
                final label = controller.text.trim();
                if (label.isEmpty) return;
                final axis = ref.read(eventAxisProvider.notifier);
                if (editing == null) {
                  final created = axis.addPeriodSlot(
                    label: label,
                    startMinutes: startMinutes,
                    endMinutes: endMinutes,
                    colorArgb: selectedColor,
                    iconIndex: selectedIcon,
                  );
                  Navigator.of(dialogContext).pop(created);
                } else {
                  axis.updatePeriodSlot(
                    editing.id,
                    label: label,
                    startMinutes: startMinutes,
                    endMinutes: endMinutes,
                    colorArgb: selectedColor,
                    iconIndex: selectedIcon,
                  );
                  Navigator.of(dialogContext).pop(
                    editing.copyWith(
                      label: label,
                      startMinutes: startMinutes,
                      endMinutes: endMinutes,
                      colorArgb: selectedColor,
                      iconIndex: selectedIcon,
                    ),
                  );
                }
              },
              child: Text(editing == null ? '创建' : '保存'),
            ),
          ],
        );
      },
    ),
  );
}

Future<TriggerNode?> showTriggerNodeDialog(
  BuildContext context,
  WidgetRef ref, {
  required DateTime day,
  TriggerNode? editing,
  bool Function()? onDelete,
}) {
  final controller = TextEditingController(text: editing?.title ?? '');
  var selectedColor = editing?.colorArgb ?? AppColors.eventPaletteArgb[0];

  return showDialog<TriggerNode>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) {
        final scheme = Theme.of(context).colorScheme;
        return AlertDialog(
          title: Text(editing == null ? '新建行为节点' : '编辑行为节点'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                TextField(
                  key: const Key('chainNodeNameInput'),
                  controller: controller,
                  autofocus: true,
                  maxLength: 20,
                  decoration: const InputDecoration(
                    labelText: '触发点名称',
                    hintText: '在什么行为之后…',
                  ),
                ),
                if (editing == null) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    '常用触发点',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final quick in EventAxisState.quickTriggers)
                        ActionChip(
                          label: Text(quick),
                          onPressed: () {
                            controller.text = quick;
                            controller.selection = TextSelection.collapsed(
                              offset: quick.length,
                            );
                          },
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Text('卡片颜色', style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final argb in AppColors.eventPaletteArgb)
                      GestureDetector(
                        onTap: () =>
                            setDialogState(() => selectedColor = argb),
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(argb),
                            border: selectedColor == argb
                                ? Border.all(color: scheme.onSurface, width: 2.5)
                                : null,
                          ),
                          child: selectedColor == argb
                              ? const Icon(
                                  Icons.check_rounded,
                                  size: 16,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: <Widget>[
            if (editing != null && onDelete != null)
              TextButton(
                key: const Key('deckDialogDeleteBtn'),
                style: TextButton.styleFrom(foregroundColor: scheme.error),
                onPressed: () {
                  if (onDelete()) {
                    Navigator.of(dialogContext).pop();
                  }
                },
                child: const Text('删除'),
              ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('chainNodeSaveBtn'),
              onPressed: () {
                final title = controller.text.trim();
                if (title.isEmpty) return;
                final axis = ref.read(eventAxisProvider.notifier);
                if (editing == null) {
                  final created = axis.addTrigger(
                    day,
                    title,
                    colorArgb: selectedColor,
                  );
                  Navigator.of(dialogContext).pop(created);
                } else {
                  axis.updateTrigger(
                    day,
                    editing.id,
                    title: title,
                    colorArgb: selectedColor,
                  );
                  Navigator.of(dialogContext).pop(
                    editing.copyWith(title: title, colorArgb: selectedColor),
                  );
                }
              },
              child: Text(editing == null ? '创建' : '保存'),
            ),
          ],
        );
      },
    ),
  );
}
