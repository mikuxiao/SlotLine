import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/widgets/ui_scale.dart';

/// 底部导航栏：左侧为“时间轴”，正中间为“更多”（弹出浮动菜单面板），右侧等宽留白对称。
/// 支持在导航栏区域横向滑动切换主视图模式。
class BottomNavBar extends StatelessWidget {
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

  final int currentIndex;
  final ValueChanged<int> onTapItem;
  final bool moreActive;
  final VoidCallback? onSwipeLeft;
  final VoidCallback? onSwipeRight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final barHeight = math.max(80.0, UiScale.minTouchTargetOf(context));
    final duration = AppMotion.resolve(context, AppMotion.fast);

    return GestureDetector(
      key: const ValueKey<String>('bottomNavSwipeArea'),
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity;
        if (velocity == null) return;
        if (velocity < -150) {
          onSwipeLeft?.call();
        } else if (velocity > 150) {
          onSwipeRight?.call();
        }
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          border: Border(
            top: BorderSide(color: scheme.outlineVariant, width: 1),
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
                        selected: currentIndex == timelineIndex && !moreActive,
                        cellWidth: cellWidth,
                        duration: duration,
                        onTap: () => onTapItem(timelineIndex),
                      ),
                    ),
                    Expanded(
                      child: _NavItemCell(
                        cellKey: const ValueKey<String>('nav-更多'),
                        label: '更多',
                        icon: Icons.more_horiz_rounded,
                        selectedIcon: Icons.apps_rounded,
                        selected: moreActive || currentIndex == moreIndex,
                        cellWidth: cellWidth,
                        duration: duration,
                        onTap: () => onTapItem(moreIndex),
                      ),
                    ),
                    const Expanded(child: SizedBox.shrink()),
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
    required this.cellWidth,
    required this.duration,
    required this.onTap,
  });

  final Key cellKey;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final double cellWidth;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final indicatorWidth = math.min(
      64.0,
      math.max(36.0, cellWidth - 8.0),
    );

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
              AnimatedContainer(
                duration: duration,
                curve: AppMotion.emphasized,
                width: indicatorWidth,
                height: 32,
                decoration: BoxDecoration(
                  color: selected
                      ? scheme.secondaryContainer
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Center(
                  child: Icon(
                    selected ? selectedIcon : icon,
                    size: 22,
                    color: selected
                        ? scheme.onSecondaryContainer
                        : scheme.onSurfaceVariant,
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
                  color: selected
                      ? scheme.onSurface
                      : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
