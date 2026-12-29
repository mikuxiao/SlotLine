import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/item_meta_model.dart';

/// 统一底部多选操作条载荷（替换主底栏，不产生双层堆叠）。
/// 仅包含：完成/恢复、移动（可选）、优先级、删除（不含语义日期速选）。
class BatchBarPayload {
  const BatchBarPayload({
    required this.ownerId,
    required this.selectedCount,
    required this.allSelectedDone,
    required this.onToggleDone,
    this.onMove,
    required this.onPriority,
    required this.onDelete,
  });

  final String ownerId;
  final int selectedCount;
  final bool allSelectedDone;
  final VoidCallback onToggleDone;
  final VoidCallback? onMove;
  final VoidCallback onPriority;
  final VoidCallback onDelete;
}

/// 当前激活的底部多选操作条状态；非空时在 `DayViewPage` 中平滑替换 `BottomNavBar`。
final activeBatchBarProvider = StateProvider<BatchBarPayload?>((ref) => null);

/// 延续原 `BottomNavBar` 规范的底部多选操作栏。
class BatchBottomActionBar extends StatelessWidget {
  const BatchBottomActionBar({super.key, required this.payload});

  final BatchBarPayload payload;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);
    final barHeight = math.max(80.0, minTarget);
    final hasSelection = payload.selectedCount > 0;
    final activeColor = dark ? scheme.onSurface : AppColors.titleDark;
    final disabledColor = dark
        ? scheme.onSurfaceVariant.withValues(alpha: 0.38)
        : AppColors.textMuted.withValues(alpha: 0.6);
    final deleteColor = hasSelection ? scheme.error : disabledColor;

    return DecoratedBox(
      key: const Key('batchBottomActionBar'),
      decoration: BoxDecoration(
        color: dark ? scheme.surfaceContainer : AppColors.surface,
        border: Border(
          top: BorderSide(
            color: dark
                ? scheme.outlineVariant
                : AppColors.timelineGuideLine.withValues(alpha: 0.85),
            width: 1.0,
          ),
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.28 : 0.06),
            blurRadius: 12,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: barHeight,
          child: Row(
            children: <Widget>[
              Expanded(
                child: _BatchBarActionCell(
                  cellKey: const Key('batchBarToggleDone'),
                  icon: payload.allSelectedDone
                      ? Icons.replay_rounded
                      : Icons.check_circle_outline_rounded,
                  label: payload.allSelectedDone ? '恢复' : '完成',
                  color: hasSelection ? activeColor : disabledColor,
                  onTap: hasSelection ? payload.onToggleDone : null,
                ),
              ),
              if (payload.onMove != null)
                Expanded(
                  child: _BatchBarActionCell(
                    cellKey: const Key('batchBarMove'),
                    icon: Icons.drive_file_move_outline,
                    label: '移动',
                    color: hasSelection ? activeColor : disabledColor,
                    onTap: hasSelection ? payload.onMove : null,
                  ),
                ),
              Expanded(
                child: _BatchBarActionCell(
                  cellKey: const Key('batchBarPriority'),
                  icon: Icons.flag_outlined,
                  label: '优先级',
                  color: hasSelection ? activeColor : disabledColor,
                  onTap: hasSelection ? payload.onPriority : null,
                ),
              ),
              Expanded(
                child: _BatchBarActionCell(
                  cellKey: const Key('batchBarDelete'),
                  icon: Icons.delete_outline_rounded,
                  label: '删除',
                  color: deleteColor,
                  onTap: hasSelection ? payload.onDelete : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BatchBarActionCell extends StatelessWidget {
  const _BatchBarActionCell({
    required this.cellKey,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final Key cellKey;
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: InkWell(
        key: cellKey,
        onTap: onTap,
        child: SizedBox.expand(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: 22, color: color),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 批量设置优先级底栏弹窗（沿用 `AppSheetHeader` 原风格）。
Future<ItemPriority?> showBatchPrioritySheet(
  BuildContext context, {
  required int selectedCount,
}) {
  final target = UiScale.minTouchTargetOf(context);
  final scheme = Theme.of(context).colorScheme;
  final options = <ItemPriority>[
    ItemPriority.high,
    ItemPriority.medium,
    ItemPriority.none,
  ];

  return showAppFloatingPanel<ItemPriority>(
    context: context,
    barrierLabel: '关闭优先级设置面板',
    maxWidth: 360,
    aboveBottomNav: true,
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppFloatingPanelHeader(
          icon: Icons.flag_outlined,
          title: '设置 $selectedCount 项优先级',
          onClose: () => Navigator.of(sheetContext).pop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
            child: AppFloatingPanelCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  for (int i = 0; i < options.length; i++) ...<Widget>[
                    if (i > 0)
                      Divider(
                        height: 1,
                        thickness: 0.8,
                        indent: 14,
                        endIndent: 14,
                        color: scheme.outlineVariant,
                      ),
                    ListTile(
                      key: ValueKey<String>(
                        'batchPriority-${options[i].storageKey}',
                      ),
                      minTileHeight: target,
                      leading: Icon(
                        options[i].flagIcon,
                        color: options[i].accentColor ?? scheme.onSurfaceVariant,
                      ),
                      title: Text(
                        options[i].label,
                        style: TextStyle(
                          color: options[i].accentColor ?? scheme.onSurface,
                          fontWeight: options[i] == ItemPriority.none
                              ? FontWeight.w500
                              : FontWeight.w600,
                        ),
                      ),
                      onTap: () => Navigator.of(sheetContext).pop(options[i]),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// 多选模式左侧勾选列透明滑动连选手势带（供文件栏与时间轴清单共用）：
/// - 轻点左侧勾选列立即切换单项选中状态；
/// - 上下滑动左侧勾选列立刻启动连选（首项决定批量选中或批量取消选中，回滑可反悔）；
/// - 拖至视口顶部/底部边缘自动平滑滚动列表，并在滚动完成后同帧实时扩展连选区间；
/// - 仅覆盖左侧 [gutterWidth] 宽度的勾选圆圈列，右侧卡片区完全透传并保留列表正常滚动。
class BatchSwipeSelectOverlay extends StatefulWidget {
  const BatchSwipeSelectOverlay({
    super.key,
    required this.gutterWidth,
    required this.orderedIds,
    required this.keyForId,
    required this.isSelected,
    required this.getSelectedSnapshot,
    required this.onToggleSingle,
    required this.onReplaceSelection,
    required this.getScrollPosition,
    required this.viewportKey,
    this.onSwipingChanged,
  });

  final double gutterWidth;
  final List<String> orderedIds;
  final GlobalKey? Function(String id) keyForId;
  final bool Function(String id) isSelected;
  final Set<String> Function() getSelectedSnapshot;
  final void Function(String id) onToggleSingle;
  final void Function(Set<String> nextSelectedIds) onReplaceSelection;
  final ScrollPosition? Function() getScrollPosition;
  final GlobalKey viewportKey;
  final ValueChanged<bool>? onSwipingChanged;

  @override
  State<BatchSwipeSelectOverlay> createState() =>
      _BatchSwipeSelectOverlayState();
}

class _BatchSwipeSelectOverlayState extends State<BatchSwipeSelectOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _autoScrollTicker = createTicker(_onAutoScrollTick);
  Duration _lastElapsed = Duration.zero;
  bool _isSwiping = false;
  bool _postScrollScheduled = false;
  int? _anchorIndex;
  int? _lastAppliedIndex;
  bool _targetSelected = true;
  Set<String> _baseSelection = <String>{};
  double? _pointerY;
  double _viewTop = 0;
  double _viewBottom = 0;

  @override
  void dispose() {
    _stopTicker();
    _autoScrollTicker.dispose();
    super.dispose();
  }

  void _captureViewport() {
    final box =
        widget.viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.attached) {
      _viewTop = box.localToGlobal(Offset.zero).dy;
      _viewBottom = _viewTop + box.size.height;
    }
  }

  void _startTicker() {
    _lastElapsed = Duration.zero;
    if (!_autoScrollTicker.isActive) {
      _autoScrollTicker.start();
    }
  }

  void _stopTicker() {
    if (_autoScrollTicker.isActive) {
      _autoScrollTicker.stop();
    }
    _lastElapsed = Duration.zero;
  }

  void _schedulePostScrollUpdate() {
    if (_postScrollScheduled) return;
    _postScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postScrollScheduled = false;
      if (!mounted || !_isSwiping || _pointerY == null) return;
      _applyPointerY(_pointerY!);
    });
  }

  void _onAutoScrollTick(Duration elapsed) {
    final dt = _lastElapsed == Duration.zero
        ? (1.0 / 60.0)
        : ((elapsed - _lastElapsed).inMicroseconds / 1000000.0)
              .clamp(0.0, 0.05)
              .toDouble();
    _lastElapsed = elapsed;
    if (!_isSwiping || _pointerY == null) {
      _stopTicker();
      return;
    }
    final pos = widget.getScrollPosition();
    if (pos == null || !pos.hasPixels) return;
    if (_viewBottom <= _viewTop) {
      _captureViewport();
      if (_viewBottom <= _viewTop) return;
    }
    final viewHeight = _viewBottom - _viewTop;
    final edge = math.min(92.0, viewHeight * 0.24);
    if (edge <= 0) return;
    const minPxPerSec = 160.0;
    const maxPxPerSec = 780.0;
    double speed = 0;
    final py = _pointerY!;
    if (py < _viewTop + edge && pos.pixels > pos.minScrollExtent) {
      final ratio = ((_viewTop + edge - py) / edge).clamp(0.0, 1.0);
      speed = -(minPxPerSec + (maxPxPerSec - minPxPerSec) * ratio);
    } else if (py > _viewBottom - edge && pos.pixels < pos.maxScrollExtent) {
      final ratio = ((py - (_viewBottom - edge)) / edge).clamp(0.0, 1.0);
      speed = minPxPerSec + (maxPxPerSec - minPxPerSec) * ratio;
    }
    if (speed == 0) return;
    final target = (pos.pixels + speed * dt).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if ((target - pos.pixels).abs() > 0.01) {
      pos.jumpTo(target);
      _applyPointerY(py);
      _schedulePostScrollUpdate();
    }
  }

  int? _hitIndexAt(double globalY, {required bool allowFallback}) {
    final ids = widget.orderedIds;
    if (ids.isEmpty) return null;
    final hasViewport = _viewBottom > _viewTop;
    final queryY = allowFallback && hasViewport
        ? globalY.clamp(_viewTop, _viewBottom).toDouble()
        : globalY;

    int? topMostIdx;
    double? topMostTop;
    int? bottomMostIdx;
    double? bottomMostBottom;
    int? nearestIdx;
    double? nearestDist;

    for (int i = 0; i < ids.length; i++) {
      final key = widget.keyForId(ids[i]);
      final box = key?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) continue;
      final topLeft = box.localToGlobal(Offset.zero);
      final top = topLeft.dy;
      final bottom = top + box.size.height;
      if (hasViewport && (bottom <= _viewTop || top >= _viewBottom)) {
        continue;
      }
      if (queryY >= top && queryY <= bottom) {
        return i;
      }
      if (allowFallback) {
        if (topMostTop == null || top < topMostTop) {
          topMostTop = top;
          topMostIdx = i;
        }
        if (bottomMostBottom == null || bottom >= bottomMostBottom) {
          bottomMostBottom = bottom;
          bottomMostIdx = i;
        }
        final mid = (top + bottom) / 2;
        final dist = (queryY - mid).abs();
        if (nearestDist == null || dist < nearestDist) {
          nearestDist = dist;
          nearestIdx = i;
        }
      }
    }

    if (!allowFallback) return null;
    if (bottomMostIdx != null &&
        bottomMostBottom != null &&
        queryY > bottomMostBottom) {
      return bottomMostIdx;
    }
    if (topMostIdx != null && topMostTop != null && queryY < topMostTop) {
      return topMostIdx;
    }
    return nearestIdx;
  }

  void _applyPointerY(double globalY) {
    final ids = widget.orderedIds;
    if (ids.isEmpty) return;

    if (_anchorIndex == null) {
      final hit = _hitIndexAt(globalY, allowFallback: false);
      if (hit == null) return;
      _anchorIndex = hit;
      _lastAppliedIndex = null;
      _baseSelection = widget.getSelectedSnapshot();
      _targetSelected = !widget.isSelected(ids[hit]);
    }

    final current = _hitIndexAt(globalY, allowFallback: true);
    if (current == null || current == _lastAppliedIndex) return;
    _lastAppliedIndex = current;

    final start = math.min(_anchorIndex!, current);
    final end = math.max(_anchorIndex!, current);
    final next = Set<String>.from(_baseSelection);
    for (int i = start; i <= end && i < ids.length; i++) {
      if (_targetSelected) {
        next.add(ids[i]);
      } else {
        next.remove(ids[i]);
      }
    }
    unawaited(HapticFeedback.selectionClick());
    widget.onReplaceSelection(next);
  }

  void _handleDragStart(DragStartDetails details) {
    _captureViewport();
    _isSwiping = true;
    _postScrollScheduled = false;
    _anchorIndex = null;
    _lastAppliedIndex = null;
    _pointerY = details.globalPosition.dy;
    widget.onSwipingChanged?.call(true);
    _applyPointerY(_pointerY!);
    _startTicker();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (!_isSwiping) return;
    _pointerY = details.globalPosition.dy;
    _applyPointerY(_pointerY!);
  }

  void _handleDragEnd() {
    if (!_isSwiping) return;
    _stopTicker();
    _isSwiping = false;
    _postScrollScheduled = false;
    _anchorIndex = null;
    _lastAppliedIndex = null;
    _pointerY = null;
    widget.onSwipingChanged?.call(false);
  }

  void _handleTapUp(TapUpDetails details) {
    _captureViewport();
    final idx = _hitIndexAt(details.globalPosition.dy, allowFallback: false);
    if (idx != null && idx < widget.orderedIds.length) {
      widget.onToggleSingle(widget.orderedIds[idx]);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      top: 0,
      bottom: 0,
      width: widget.gutterWidth,
      child: GestureDetector(
        key: const Key('batchSwipeSelectGutter'),
        behavior: HitTestBehavior.translucent,
        dragStartBehavior: DragStartBehavior.down,
        onTapUp: _handleTapUp,
        onVerticalDragStart: _handleDragStart,
        onVerticalDragUpdate: _handleDragUpdate,
        onVerticalDragEnd: (_) => _handleDragEnd(),
        onVerticalDragCancel: _handleDragEnd,
        child: const SizedBox.expand(),
      ),
    );
  }
}
