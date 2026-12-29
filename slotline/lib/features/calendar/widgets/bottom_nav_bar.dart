import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/widgets/ui_scale.dart';

typedef _NavDragFeedback = ({double pillShift, int? previewTargetIndex});

/// 底部导航栏：左侧为“时间轴”，正中间为“更多”（弹出浮动菜单面板），右侧为“文件栏”。
/// 支持在导航栏区域横向左滑/右滑直接切换“时间轴”与“文件栏”（忽略中间“更多”）。
///
/// 性能精修：
/// - 横向跟手拖动期间完全通过 `ValueNotifier` 局部驱动指示器位移，0 次 `BottomNavBar.setState`；
/// - 去除冗余双层 `RepaintBoundary` 与 `LayoutBuilder`，更多按钮光环改 `Border` 替代 `BoxShadow`。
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
  final ValueNotifier<_NavDragFeedback> _dragFeedback =
      ValueNotifier<_NavDragFeedback>((pillShift: 0.0, previewTargetIndex: null));

  double? _dragStartLocalX;
  double _dragDx = 0;
  bool _isDragging = false;
  bool _reduceMotion = false;

  static const double _swipeDistanceThreshold = 24.0;
  static const double _swipeVelocityThreshold = 100.0;
  static const double _iconSlotHeight = 42.0;
  static const double _moreButtonDiameter = 42.0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _dragFeedback.dispose();
    super.dispose();
  }

  void _updateDragFeedback() {
    final shift = (_isDragging && !_reduceMotion)
        ? (_dragDx * 0.25).clamp(-16.0, 16.0).toDouble()
        : 0.0;
    final preview =
        (_isDragging &&
            _dragDx.abs() >= _swipeDistanceThreshold &&
            !widget.moreActive)
        ? (widget.currentIndex == BottomNavBar.filesIndex
              ? BottomNavBar.timelineIndex
              : BottomNavBar.filesIndex)
        : null;
    final next = (pillShift: shift, previewTargetIndex: preview);
    if (_dragFeedback.value != next) {
      _dragFeedback.value = next;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final barHeight = math.max(80.0, UiScale.minTouchTargetOf(context));
    final duration = AppMotion.resolve(context, AppMotion.medium);
    final swipeEnabled =
        widget.onSwipeLeft != null || widget.onSwipeRight != null;
    final cellWidth = MediaQuery.sizeOf(context).width / 3;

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
              _isDragging = true;
              _dragDx = details.localPosition.dx - _dragStartLocalX!;
              _updateDragFeedback();
            }
          : null,
      onHorizontalDragUpdate: swipeEnabled
          ? (details) {
              _isDragging = true;
              _dragDx = _dragStartLocalX != null
                  ? (details.localPosition.dx - _dragStartLocalX!)
                  : (_dragDx + details.delta.dx);
              _updateDragFeedback();
            }
          : null,
      onHorizontalDragEnd: swipeEnabled
          ? (details) {
              final velocity = details.primaryVelocity ?? 0;
              final dx = _dragDx;
              _dragStartLocalX = null;
              _isDragging = false;
              _dragDx = 0;
              _updateDragFeedback();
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
                _isDragging = false;
                _dragDx = 0;
                _updateDragFeedback();
              }
            }
          : null,
      child: RepaintBoundary(
        child: DecoratedBox(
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
                    child: _NavItemCell(
                      cellKey: const ValueKey<String>('nav-时间轴'),
                      tabIndex: BottomNavBar.timelineIndex,
                      label: '时间轴',
                      icon: Icons.calendar_today_outlined,
                      selectedIcon: Icons.calendar_today_rounded,
                      selected:
                          widget.currentIndex == BottomNavBar.timelineIndex &&
                          !widget.moreActive,
                      dragFeedback: _dragFeedback,
                      cellWidth: cellWidth,
                      duration: duration,
                      onTap: () => widget.onTapItem(BottomNavBar.timelineIndex),
                    ),
                  ),
                  Expanded(
                    child: _MoreNavItemCell(
                      cellKey: const ValueKey<String>('nav-更多'),
                      label: '更多',
                      icon: Icons.apps_rounded,
                      selected:
                          widget.moreActive ||
                          widget.currentIndex == BottomNavBar.moreIndex,
                      duration: duration,
                      onTap: () => widget.onTapItem(BottomNavBar.moreIndex),
                    ),
                  ),
                  Expanded(
                    child: _NavItemCell(
                      cellKey: const ValueKey<String>('nav-文件栏'),
                      tabIndex: BottomNavBar.filesIndex,
                      label: '文件栏',
                      icon: Icons.folder_outlined,
                      selectedIcon: Icons.folder_rounded,
                      selected:
                          widget.currentIndex == BottomNavBar.filesIndex &&
                          !widget.moreActive,
                      dragFeedback: _dragFeedback,
                      cellWidth: cellWidth,
                      duration: duration,
                      onTap: () => widget.onTapItem(BottomNavBar.filesIndex),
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
}

class _NavCellFrame extends StatelessWidget {
  const _NavCellFrame({
    required this.cellKey,
    required this.label,
    required this.selected,
    required this.labelColor,
    required this.onTap,
    required this.iconSlot,
  });

  final Key cellKey;
  final String label;
  final bool selected;
  final Color labelColor;
  final VoidCallback onTap;
  final Widget iconSlot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
              SizedBox(
                height: _BottomNavBarState._iconSlotHeight,
                child: iconSlot,
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: labelColor,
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

class _NavItemCell extends StatelessWidget {
  const _NavItemCell({
    required this.cellKey,
    required this.tabIndex,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.dragFeedback,
    required this.cellWidth,
    required this.duration,
    required this.onTap,
  });

  final Key cellKey;
  final int tabIndex;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final ValueListenable<_NavDragFeedback> dragFeedback;
  final double cellWidth;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final indicatorWidth = math.min(64.0, math.max(36.0, cellWidth - 8.0));
    final activeIconColor = dark
        ? scheme.onSecondaryContainer
        : AppColors.primary;
    final inactiveColor = dark
        ? scheme.onSurfaceVariant
        : AppColors.textSecondary;
    final activeLabelColor = dark ? scheme.onSurface : AppColors.titleDark;

    return _NavCellFrame(
      cellKey: cellKey,
      label: label,
      selected: selected,
      labelColor: selected ? activeLabelColor : inactiveColor,
      onTap: onTap,
      iconSlot: Align(
        alignment: Alignment.bottomCenter,
        child: ValueListenableBuilder<_NavDragFeedback>(
          valueListenable: dragFeedback,
          builder: (context, feedback, _) {
            final previewHighlight = feedback.previewTargetIndex == tabIndex;
            final shiftX = selected ? feedback.pillShift : 0.0;
            return Transform.translate(
              offset: Offset(shiftX, 0),
              child: AnimatedContainer(
                duration: duration,
                curve: AppMotion.pageSlideCurve,
                width: indicatorWidth,
                height: 32,
                decoration: BoxDecoration(
                  color: selected
                      ? scheme.secondaryContainer
                      : (previewHighlight
                            ? scheme.secondaryContainer.withValues(alpha: 0.48)
                            : Colors.transparent),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Center(
                  child: Icon(
                    selected ? selectedIcon : icon,
                    size: 22,
                    color: (selected || previewHighlight)
                        ? activeIconColor
                        : inactiveColor,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MoreNavItemCell extends StatelessWidget {
  const _MoreNavItemCell({
    required this.cellKey,
    required this.label,
    required this.icon,
    required this.selected,
    required this.duration,
    required this.onTap,
  });

  final Key cellKey;
  final String label;
  final IconData icon;
  final bool selected;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final inactiveColor = dark
        ? scheme.onSurfaceVariant
        : AppColors.textSecondary;
    final activeLabelColor = dark ? scheme.primary : AppColors.primary;

    return _NavCellFrame(
      cellKey: cellKey,
      label: label,
      selected: selected,
      labelColor: selected ? activeLabelColor : inactiveColor,
      onTap: onTap,
      iconSlot: Center(
        child: AnimatedContainer(
          duration: duration,
          curve: AppMotion.emphasized,
          width: _BottomNavBarState._moreButtonDiameter,
          height: _BottomNavBarState._moreButtonDiameter,
          decoration: BoxDecoration(
            color: scheme.primary,
            shape: BoxShape.circle,
            // 用外框替代 spread BoxShadow，避开模糊阴影渲染管线
            border: selected
                ? Border.all(
                    color: scheme.primary.withValues(
                      alpha: dark ? 0.34 : 0.26,
                    ),
                    width: 3,
                    strokeAlign: BorderSide.strokeAlignOutside,
                  )
                : null,
          ),
          child: Center(
            child: Icon(icon, size: 22, color: scheme.onPrimary),
          ),
        ),
      ),
    );
  }
}
