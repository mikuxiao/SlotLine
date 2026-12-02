import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'node_editor_sheet.dart';

/// 节点预设简约线条图标（固定常量集合，兼容 Release `--tree-shake-icons`）。
const kPeriodSlotIcons = <IconData>[
  Icons.wb_twilight_outlined, // 0: 晨曦 / 起床（兼容默认上午时段）
  Icons.wb_sunny_outlined, // 1: 晴昼 / 日间（兼容默认下午时段）
  Icons.bolt_outlined, // 2: 触发 / 闪电启动
  Icons.nights_stay_outlined, // 3: 夜间 / 月亮（兼容默认晚上时段）
  Icons.coffee_outlined, // 4: 咖啡 / 小憩（兼容默认新建图标）
  Icons.laptop_mac_outlined, // 5: 专注 / 电脑办公
  Icons.monitor_heart_outlined, // 6: 运动 / 活力脉搏
  Icons.menu_book_outlined, // 7: 阅读 / 学习
  Icons.eco_outlined, // 8: 散步 / 自然放松
  Icons.track_changes_outlined, // 9: 目标 / 核心推进
  Icons.headphones_outlined, // 10: 音乐 / 沉浸音频
  Icons.auto_awesome_outlined, // 11: 灵感 / 星光时刻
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
    if (!viewMode.isChecklist) {
      return const SizedBox.shrink();
    }

    final activeNodeKey = ref.watch(activeUnifiedNodeKeyProvider);
    if (activeNodeKey == null) return const SizedBox.shrink();

    ref.watch(eventAxisProvider);
    final allNodes = ref
        .read(eventAxisProvider.notifier)
        .resolveUnifiedFlowNodes(day);
    final node = allNodes.where((n) => n.nodeKey == activeNodeKey).firstOrNull;
    if (node == null) return const SizedBox.shrink();

    final colorStyle = DeckColorStyle.fromStorageKey(
      ref.watch(settingsProvider.select((s) => s.deckColorStyle)),
    );
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final theme = Theme.of(context);

    final base = Color(node.colorArgb);
    final visual = AppColors.resolveDeckVisual(
      style: colorStyle,
      accent: base,
      dark: dark,
      selected: false,
      scheme: scheme,
    );
    final bgColor = visual.fill;
    final fgColor = visual.textColor;
    final icon = periodSlotIconAt(node.iconIndex);
    final label = node.isPeriod
        ? '${node.title} · ${node.rangeLabel}'
        : '${node.title} · 无时段';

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
                      Icon(icon, size: 15, color: visual.iconColor),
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
          const SizedBox(width: 8),
          TextButton(
            key: const Key('activeDeckClearFilterBtn'),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: const Size(48, 32),
              foregroundColor: scheme.primary,
            ),
            onPressed: () {
              unawaited(HapticFeedback.selectionClick());
              ref.read(activeUnifiedNodeKeyProvider.notifier).state = null;
            },
            child: const Text('显示全部'),
          ),
        ],
      ),
    );
  }
}

/// 无静止把手的 1:1 全区域右滑弹性形变叠加层：
/// - 空闲态完全隐身，左侧不留任何静态把手；
/// - 在「时段 / 行为链」视图非卡片区域向右拖动时，胶囊把手随手指从左边缘弹出并平滑形变为左下角叠层卡片面板；
/// - 使用 `motor` 物理弹簧承接拖拽初速度实现自然回弹/落位，并配合选中微抽动效。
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
  static const double _dragSpanPx = 125.0;
  static const double _pillThreshold = 0.22;
  static const double _openSnapThreshold = 0.22;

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

  bool get _supportsDeck => widget.viewMode.isChecklist;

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
    if (!_isDragging && _motion.value <= 0.0001) {
      _anchorY = 0;
    }
    if (mounted) setState(() {});
  }

  void _snapClosedImmediate() {
    _isDragging = false;
    _dragAccepted = false;
    _anchorY = 0;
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
    if (box != null &&
        (_anchorY <= 0 ||
            (forceFromController && !_isDragging && _motion.value < 0.05))) {
      _anchorY = box.size.height * 0.62;
    }
    _motion.motion = _springFor(context, opening: true);
    _motion.animateTo(1.0, withVelocity: velocityProgressPerSec);
  }

  void _closeWithSpring({double velocityProgressPerSec = 0}) {
    if (!mounted) return;
    _manageMode = false;
    _colorPickerEntryId = null;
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
    final emptyHintHeight = deckData.editableEntries.isEmpty ? 52.0 : 0.0;
    final naturalContentHeight = _manageMode
        ? (deckData.pinnedEntries.length * 64.0 +
              deckData.editableEntries.length * 76.0 +
              emptyHintHeight +
              (_colorPickerEntryId != null ? 46.0 : 0.0))
        : (deckData.naturalCardsHeight + emptyHintHeight);
    final naturalDeckHeight = 70.0 + naturalContentHeight + 16.0;
    final maxDeckHeight = math.max(220.0, viewport.height * 0.72);
    final deckWidth = math.min(
      math.max(viewport.width * 0.78, math.min(viewport.width - 16, 220.0)),
      314.0,
    );
    final deckHeight = math.min(naturalDeckHeight, maxDeckHeight);

    const deckLeft = 12.0;
    const minDeckTop = 24.0;
    final maxDeckTop = math.max(
      minDeckTop,
      viewport.height - bottomGap - deckHeight,
    );
    final resolvedAnchorY = _anchorY <= 0
        ? viewport.height * 0.62
        : _anchorY;
    // 以手指右滑落点为中心就地展开，并在上下安全边界内自动避障
    final deckTop = (resolvedAnchorY - deckHeight / 2).clamp(
      minDeckTop,
      maxDeckTop,
    );
    final deckRect = Rect.fromLTWH(deckLeft, deckTop, deckWidth, deckHeight);

    // 阶段 1：左边缘层叠图标胶囊把手从无到有伸展
    final safeAnchorY = resolvedAnchorY.clamp(
      44.0,
      math.max(56.0, viewport.height - bottomGap - 40.0),
    );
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

    // 阶段 2：胶囊把手 1:1 弹性形变为跟手悬浮叠层卡片面板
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
    final panelBg = dark
        ? scheme.surfaceContainerLow
        : scheme.surfaceContainerLowest;
    final containerColor = Color.lerp(pillBg, panelBg, morphT)!;

    final shellOpacity = stage2Raw > 0 ? 1.0 : stage1Curve;
    final pillIconOpacity = (1.0 - stage2Raw / 0.22).clamp(0.0, 1.0);
    final contentOpacity = ((stage2Raw - 0.18) / 0.34).clamp(0.0, 1.0);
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
                          scale: lerpDouble(0.92, 1.0, morphT)!,
                          alignment: Alignment.topLeft,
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
    final axisNotifier = ref.read(eventAxisProvider.notifier);
    final colorStyle = DeckColorStyle.fromStorageKey(
      ref.watch(settingsProvider.select((s) => s.deckColorStyle)),
    );
    final activeNodeKey = ref.watch(activeUnifiedNodeKeyProvider);

    final unifiedNodes = axisNotifier.resolveUnifiedFlowNodes(widget.day);
    final grouped = EventAxisNotifier.groupEventsByUnifiedNodes(
      widget.dayEvents,
      unifiedNodes,
      axisState,
    );

    final activePeriodsCount = unifiedNodes.where((n) => n.isPeriod).length;
    final activeTriggersCount = unifiedNodes.where((n) => n.isTrigger).length;

    _DeckEntry buildPeriodEntry(PeriodSlot slot) {
      final accent = Color(slot.colorArgb);
      final nodeKey = 'p:${slot.id}';
      final itemCount = (grouped[nodeKey] ?? const <Event>[]).length;
      return _DeckEntry(
        id: nodeKey,
        title: slot.label,
        subtitle: '${slot.rangeLabel} · $itemCount 项',
        icon: periodSlotIconAt(slot.iconIndex),
        accentColor: accent,
        periodSlot: slot,
      );
    }

    _DeckEntry buildTriggerEntry(TriggerNode node) {
      final colorArgb = node.colorArgb ?? AppColors.eventPaletteArgb[0];
      final accent = Color(colorArgb);
      final nodeKey = 't:${node.id}';
      final list = grouped[nodeKey] ?? const <Event>[];
      final total = list.length;
      final done = list
          .where((ev) => axisState.doneEventIds.contains(ev.id))
          .length;
      final nodeDone = total > 0 && done == total;
      return _DeckEntry(
        id: nodeKey,
        title: node.title,
        subtitle: total == 0
            ? '无时间段 · 触发器'
            : (nodeDone
                  ? '无时间段 · 已完成 $done/$total'
                  : '无时间段 · $done/$total'),
        icon: nodeDone
            ? Icons.check_circle_outline_rounded
            : periodSlotIconAt(node.iconIndex),
        accentColor: accent,
        triggerNode: node,
      );
    }

    final pinnedEntries = <_DeckEntry>[
      _DeckEntry(
        id: null,
        title: '全部节点',
        subtitle:
            '${widget.dayEvents.length} 条日程 · $activePeriodsCount 时段 · $activeTriggersCount 触发器',
        icon: Icons.layers_outlined,
      ),
    ];

    final editableEntries = <_DeckEntry>[
      for (final node in unifiedNodes)
        node.isPeriod
            ? buildPeriodEntry(node.periodSlot!)
            : buildTriggerEntry(node.triggerNode!),
    ];

    return _DeckData(
      headerTitle: '节点面板',
      addTooltip: '新建节点',
      manageTooltip: _manageMode ? '完成编辑' : '编辑排序',
      activeId: activeNodeKey,
      colorStyle: colorStyle,
      pinnedEntries: pinnedEntries,
      editableEntries: editableEntries,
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
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  IconButton(
                    key: const Key('nodeDeckTemplatesBtn'),
                    tooltip: '行为链模板库',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 38,
                      minHeight: 40,
                    ),
                    icon: const Icon(Icons.bookmarks_outlined, size: 20),
                    onPressed: () => unawaited(_openTemplatesFromDeck()),
                  ),
                  IconButton(
                    key: const Key('nodeDeckAddBtn'),
                    tooltip: deckData.addTooltip,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 38,
                      minHeight: 40,
                    ),
                    icon: const Icon(Icons.add_outlined, size: 22),
                    onPressed: () => unawaited(_handleAddPressed()),
                  ),
                  IconButton(
                    key: const Key('nodeDeckManageBtn'),
                    tooltip: deckData.manageTooltip,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 38,
                      minHeight: 40,
                    ),
                    icon: Icon(
                      _manageMode ? Icons.check_outlined : Icons.edit_outlined,
                      size: 20,
                    ),
                    onPressed: () => setState(() {
                      _manageMode = !_manageMode;
                      _colorPickerEntryId = null;
                    }),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 4, 16, 12),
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
                    )
                  else
                    _buildEmptyEditableHint(theme, scheme),
                ] else ...<Widget>[
                  AnimatedContainer(
                    duration: _isDragging ? Duration.zero : animDuration,
                    curve: AppMotion.emphasized,
                    height: layout.totalHeight,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        for (int i = 0; i < deckData.entries.length; i++)
                          _buildStackedCard(
                            entry: deckData.entries[i],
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
                  if (deckData.editableEntries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: _buildEmptyEditableHint(theme, scheme),
                    ),
                ],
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
              ref.read(activeUnifiedNodeKeyProvider.notifier).state = entry.id;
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
                          for (final argb in AppColors.nodePaletteArgb)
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

  Widget _buildStackedCard({
    required _DeckEntry entry,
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
    final checkBadgeColor = visual.border;
    final checkIconColor =
        ThemeData.estimateBrightnessForColor(checkBadgeColor) == Brightness.dark
        ? Colors.white
        : const Color(0xFF0F172A);

    Widget cardBody = AnimatedContainer(
      duration: animDuration,
      curve: AppMotion.emphasized,
      decoration: BoxDecoration(
        color: visual.fill,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: visual.border, width: visual.borderWidth),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.28 : 0.06),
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
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 9, 12, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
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
                    child: Icon(entry.icon, size: 16, color: visual.iconColor),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.blockTitle.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: visual.textColor,
                      ),
                    ),
                  ),
                  if (selected) ...<Widget>[
                    const SizedBox(width: 8),
                    Container(
                      key: const Key('nodeDeckSelectedCheck'),
                      width: 21,
                      height: 21,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: checkBadgeColor,
                      ),
                      child: Icon(
                        Icons.check_rounded,
                        size: 13,
                        color: checkIconColor,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    // 方案 1 叠压「微抽」：维持 Stack 自然上下压盖顺序，选中卡向右轻抽 8dp
    final shiftedCard = TweenAnimationBuilder<double>(
      tween: Tween<double>(end: selected ? 8.0 : 0.0),
      duration: disableAnim ? Duration.zero : animDuration,
      curve: AppMotion.emphasized,
      builder: (context, dx, child) =>
          Transform.translate(offset: Offset(dx, 0), child: child),
      child: cardBody,
    );

    return AnimatedPositioned(
      key: ValueKey<String>('nodeDeckCard-${entry.id ?? "all"}'),
      duration: _isDragging ? Duration.zero : animDuration,
      curve: AppMotion.emphasized,
      left: 0,
      right: 0,
      top: top,
      height: height,
      child: shiftedCard,
    );
  }

  Widget _buildEmptyEditableHint(ThemeData theme, ColorScheme scheme) {
    return Container(
      key: const Key('nodeDeckEmptyHint'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.archive_outlined,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '暂无活跃节点，点 ＋ 新建或到「更多 → 已归档节点」恢复',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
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
        final currentFocus = ref.read(activeUnifiedNodeKeyProvider);
        if (currentFocus != null && currentFocus.startsWith('t:')) {
          ref.read(activeUnifiedNodeKeyProvider.notifier).state = null;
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
      ref.read(activeUnifiedNodeKeyProvider.notifier).state = entry.id;
    }
    _closeWithSpring();
  }

  Future<void> _handleAddPressed() async {
    final result = await showNodeEditorSheet(
      context: context,
      ref: ref,
      day: widget.day,
      dayEvents: widget.dayEvents,
    );
    if (!mounted ||
        result == null ||
        result.action != NodeEditorAction.saved ||
        result.nodeKey == null) {
      return;
    }
    if (ref.read(activeUnifiedNodeKeyProvider) != null) {
      ref.read(activeUnifiedNodeKeyProvider.notifier).state = result.nodeKey;
    }
  }

  Future<void> _editEntry(_DeckEntry entry) async {
    if (entry.periodSlot == null && entry.triggerNode == null) return;
    final result = await showNodeEditorSheet(
      context: context,
      ref: ref,
      day: widget.day,
      dayEvents: widget.dayEvents,
      editingPeriodSlot: entry.periodSlot,
      editingTriggerNode: entry.triggerNode,
    );
    if (!mounted || result == null) return;
    if (result.action == NodeEditorAction.archived ||
        result.action == NodeEditorAction.deleted) {
      final entryKeyId =
          entry.periodSlot?.id ?? entry.triggerNode?.id;
      if (entryKeyId != null && _colorPickerEntryId == entryKeyId) {
        setState(() => _colorPickerEntryId = null);
      }
    }
  }

  void _reorderEditable(int oldIndex, int newIndex) {
    ref
        .read(eventAxisProvider.notifier)
        .reorderUnifiedNodes(widget.day, oldIndex, newIndex);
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
      if (!ok) return;
      unawaited(HapticFeedback.lightImpact());
      if (_colorPickerEntryId == slot.id) {
        setState(() => _colorPickerEntryId = null);
      }
      if (ref.read(activeUnifiedNodeKeyProvider) == 'p:${slot.id}') {
        ref.read(activeUnifiedNodeKeyProvider.notifier).state = null;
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
      if (ref.read(activeUnifiedNodeKeyProvider) == 't:${node.id}') {
        ref.read(activeUnifiedNodeKeyProvider.notifier).state = null;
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
}

class _DeckEntry {
  const _DeckEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.accentColor,
    this.periodSlot,
    this.triggerNode,
  });

  final String? id;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color? accentColor;
  final PeriodSlot? periodSlot;
  final TriggerNode? triggerNode;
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
  });

  final String headerTitle;
  final String addTooltip;
  final String manageTooltip;
  final String? activeId;
  final DeckColorStyle colorStyle;
  final List<_DeckEntry> pinnedEntries;
  final List<_DeckEntry> editableEntries;

  List<_DeckEntry> get entries => <_DeckEntry>[
    ...pinnedEntries,
    ...editableEntries,
  ];

  double get naturalCardsHeight => computeLayout(spreadFactor: 1.0).totalHeight;

  ({List<double> tops, List<double> heights, double totalHeight}) computeLayout({
    required double spreadFactor,
  }) {
    final peekUnselected = 46.0 * spreadFactor;
    final peekSelected = 58.0 * spreadFactor; // 选中卡额外多留 +12dp 露头高度
    const unselectedHeight = 68.0;
    const selectedHeight = 80.0;
    const lastUnselectedHeight = 54.0;
    const lastSelectedHeight = 62.0;

    final tops = <double>[];
    final heights = <double>[];
    var cursor = 0.0;
    for (int i = 0; i < entries.length; i++) {
      final isSelected = activeId == entries[i].id;
      final isLast = i == entries.length - 1;
      final h = isLast
          ? (isSelected ? lastSelectedHeight : lastUnselectedHeight)
          : (isSelected ? selectedHeight : unselectedHeight);
      tops.add(cursor);
      heights.add(h);
      cursor += isSelected ? peekSelected : peekUnselected;
    }
    final totalHeight = tops.isEmpty ? 0.0 : (tops.last + heights.last + 4.0);
    return (tops: tops, heights: heights, totalHeight: totalHeight);
  }
}
