import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/widgets/ui_scale.dart';

class BottomNavBar extends StatelessWidget {
  const BottomNavBar({
    super.key,
    required this.currentIndex,
    required this.onTapItem,
  });

  final int currentIndex;
  final ValueChanged<int> onTapItem;

  static const items = <_NavItem>[
    _NavItem('计时', Icons.timer_outlined),
    _NavItem('时间轴', Icons.schedule),
    _NavItem('已完成', Icons.task_alt),
    _NavItem('统计', Icons.bar_chart),
    _NavItem('设置', Icons.settings_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final factor = UiScale.factorOf(context);
    var itemWidth = 64.0;
    for (final item in items) {
      final painter = TextPainter(
        text: TextSpan(text: item.label, style: theme.textTheme.labelMedium),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      itemWidth = math.max(itemWidth, painter.width + 8);
      painter.dispose();
    }

    return ColoredBox(
      color: theme.colorScheme.surface,
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final scale = math.min(
              1.0,
              constraints.maxWidth / (items.length * itemWidth),
            );
            final minHeight = 48 / (factor * scale);
            final defaultHeight = theme.navigationBarTheme.height ?? 80.0;
            return FittedBox(
              fit: BoxFit.contain,
              child: SizedBox(
                width: constraints.maxWidth / scale,
                child: MediaQuery.removePadding(
                  context: context,
                  removeLeft: true,
                  removeTop: true,
                  removeRight: true,
                  removeBottom: true,
                  child: NavigationBar(
                    height: minHeight > defaultHeight ? minHeight : null,
                    selectedIndex: currentIndex,
                    onDestinationSelected: onTapItem,
                    destinations: <Widget>[
                      for (final item in items)
                        NavigationDestination(
                          key: ValueKey<String>('nav-${item.label}'),
                          icon: Icon(item.icon),
                          label: item.label,
                        ),
                    ],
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

class _NavItem {
  const _NavItem(this.label, this.icon);

  final String label;
  final IconData icon;
}
