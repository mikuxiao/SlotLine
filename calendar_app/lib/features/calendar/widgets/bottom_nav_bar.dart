import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ui_scale.dart';

/// 底部导航栏：左侧为“时间轴”，正中间为“更多”（弹出浮动菜单面板），右侧为“文件栏”。
/// 支持在导航栏区域横向左滑/右滑直接切换“时间轴”与“文件栏”（忽略中间“更多”）。
class BottomNavBar extends StatefulWidget {
  const BottomNavBar({
    super.key,
    required this.currentIndex,
    required this.onTapItem,
    this.moreActive = false,
    this.onSwipeLeft,
    this.onSwipeRight,
  });

  static const int timelineIndex = 0;
  static const int moreIndex = 1;
  static const int filesIndex = 2;

  final int currentIndex;
  final ValueChanged<int> onTapItem;
  final bool moreActive;
  final VoidCallback? onSwipeLeft;
  final VoidCallback? onSwipeRight;

  @override
  State<BottomNavBar> createState() => _BottomNavBarState();
}

class _BottomNavBarState extends State<BottomNavBar> {
  double? _dragStartLocalX;
  double _dragDx = 0;
  bool _isDragging = false;

  static const double _swipeDistanceThreshold = 24.0;
  static const double _swipeVelocityThreshold = 100.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final barHeight = math.max(80.0, UiScale.minTouchTargetOf(context));
    final duration = AppMotion.resolve(context, AppMotion.fast);
    final swipeEnabled =
        widget.onSwipeLeft != null || widget.onSwipeRight != null;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final pillShift = (_isDragging && !reduceMotion)
        ? (_dragDx * 0.25).clamp(-16.0, 16.0)
        : 0.0;
    final previewTargetIndex =
        (_isDragging &&
            _dragDx.abs() >= _swipeDistanceThreshold &&
            !widget.moreActive)
        ? (widget.currentIndex == BottomNavBar.filesIndex
              ? BottomNavBar.timelineIndex
              : BottomNavBar.filesIndex)
        : null;

    return GestureDetector(
      key: const ValueKey<String>('bottomNavSwipeArea'),
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragDown: swipeEnabled
          ? (details) {
              _dragStartLocalX = details.localPosition.dx;
              _dragDx = 0;
            }
          : null,
      onHorizontalDragStart: swipeEnabled
          ? (details) {
              _dragStartLocalX ??= details.localPosition.dx;
              final dx = details.localPosition.dx - _dragStartLocalX!;
              setState(() {
                _isDragging = true;
                _dragDx = dx;
              });
            }
          : null,
      onHorizontalDragUpdate: swipeEnabled
          ? (details) {
              final dx = _dragStartLocalX != null
                  ? (details.localPosition.dx - _dragStartLocalX!)
                  : (_dragDx + details.delta.dx);
              setState(() {
                _isDragging = true;
                _dragDx = dx;
              });
            }
          : null,
      onHorizontalDragEnd: swipeEnabled
          ? (details) {
              final velocity = details.primaryVelocity ?? 0;
              final dx = _dragDx;
              _dragStartLocalX = null;
              setState(() {
                _isDragging = false;
                _dragDx = 0;
              });
              if (velocity < -_swipeVelocityThreshold ||
                  dx <= -_swipeDistanceThreshold) {
                widget.onSwipeLeft?.call();
              } else if (velocity > _swipeVelocityThreshold ||
                  dx >= _swipeDistanceThreshold) {
                widget.onSwipeRight?.call();
              }
            }
          : null,
      onHorizontalDragCancel: swipeEnabled
          ? () {
              _dragStartLocalX = null;
              if (_isDragging || _dragDx != 0) {
                setState(() {
                  _isDragging = false;
                  _dragDx = 0;
                });
              }
            }
          : null,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.isDark
              ? scheme.surfaceContainerLowest
              : AppColors.cardSurface,
          border: Border(
            top: BorderSide(
              color: context.isDark ? scheme.outlineVariant : AppColors.divider,
              width: context.isDark ? 1 : AppConstants.hairlineDivider,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: barHeight,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final cellWidth = constraints.maxWidth / 3;
                return Row(
                  children: <Widget>[
                    Expanded(
                      child: _NavItemCell(
                        cellKey: const ValueKey<String>('nav-时间轴'),
                        label: '时间轴',
                        icon: Icons.calendar_today_outlined,
                        selectedIcon: Icons.calendar_today_rounded,
                        selected:
                            widget.currentIndex == BottomNavBar.timelineIndex &&
                            !widget.moreActive,
                        previewHighlight:
                            previewTargetIndex == BottomNavBar.timelineIndex,
                        indicatorOffsetX: pillShift,
                        cellWidth: cellWidth,
                        duration: duration,
                        onTap: () =>
                            widget.onTapItem(BottomNavBar.timelineIndex),
                      ),
                    ),
                    Expanded(
                      child: _NavItemCell(
                        cellKey: const ValueKey<String>('nav-更多'),
                        label: '更多',
                        icon: Icons.more_horiz_rounded,
                        selectedIcon: Icons.apps_rounded,
                        selected:
                            widget.moreActive ||
                            widget.currentIndex == BottomNavBar.moreIndex,
                        indicatorOffsetX: pillShift,
                        cellWidth: cellWidth,
                        duration: duration,
                        onTap: () => widget.onTapItem(BottomNavBar.moreIndex),
                      ),
                    ),
                    Expanded(
                      child: _NavItemCell(
                        cellKey: const ValueKey<String>('nav-文件栏'),
                        label: '文件栏',
                        icon: Icons.folder_outlined,
                        selectedIcon: Icons.folder_rounded,
                        selected:
                            widget.currentIndex == BottomNavBar.filesIndex &&
                            !widget.moreActive,
                        previewHighlight:
                            previewTargetIndex == BottomNavBar.filesIndex,
                        indicatorOffsetX: pillShift,
                        cellWidth: cellWidth,
                        duration: duration,
                        onTap: () => widget.onTapItem(BottomNavBar.filesIndex),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItemCell extends StatelessWidget {
  const _NavItemCell({
    required this.cellKey,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    this.previewHighlight = false,
    this.indicatorOffsetX = 0,
    required this.cellWidth,
    required this.duration,
    required this.onTap,
  });

  final Key cellKey;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final bool previewHighlight;
  final double indicatorOffsetX;
  final double cellWidth;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final indicatorWidth = math.min(
      64.0,
      math.max(36.0, cellWidth - 8.0),
    );
    final activeIconColor = dark ? scheme.onSecondaryContainer : AppColors.primary;
    final inactiveColor = dark ? scheme.onSurfaceVariant : AppColors.textSecondary;
    final activeLabelColor = dark ? scheme.onSurface : AppColors.titleDark;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        key: cellKey,
        onTap: onTap,
        child: SizedBox.expand(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Transform.translate(
                offset: Offset(selected ? indicatorOffsetX : 0, 0),
                child: AnimatedContainer(
                  duration: duration,
                  curve: AppMotion.emphasized,
                  width: indicatorWidth,
                  height: 32,
                  decoration: BoxDecoration(
                    color: selected
                        ? scheme.secondaryContainer
                        : (previewHighlight
                              ? scheme.secondaryContainer.withValues(
                                  alpha: 0.48,
                                )
                              : Colors.transparent),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Center(
                    child: Icon(
                      selected ? selectedIcon : icon,
                      size: 22,
                      color: selected
                          ? activeIconColor
                          : (previewHighlight ? activeIconColor : inactiveColor),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? activeLabelColor : inactiveColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
