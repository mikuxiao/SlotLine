import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';

/// 在底部导航栏上方弹出居中的“更多”浮动面板：
/// 收口视图切换（刻度时间轴 / 时段 / 行为链）与设置入口。
Future<void> showMoreMenuPanel(
  BuildContext context, {
  required VoidCallback onOpenSettings,
  bool onSettingsPage = false,
  TimelineViewMode currentMode = TimelineViewMode.timeline,
  ValueChanged<TimelineViewMode>? onSelectMode,
}) {
  final duration = AppMotion.resolve(context, AppMotion.medium);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭更多菜单',
    barrierColor: Colors.black.withValues(alpha: 0.18),
    transitionDuration: duration,
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      final bottomOffset =
          math.max(80.0, UiScale.minTouchTargetOf(dialogContext)) +
          AppConstants.md;
      final maxHeight = MediaQuery.sizeOf(dialogContext).height * 0.78;
      return SafeArea(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              AppConstants.lg,
              AppConstants.lg,
              AppConstants.lg,
              bottomOffset,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 360,
                maxHeight: maxHeight,
              ),
              child: _MoreMenuPanelCard(
                onSettingsPage: onSettingsPage,
                onOpenSettings: onOpenSettings,
                currentMode: currentMode,
                onSelectMode: onSelectMode,
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (ctx, animation, secondaryAnimation, child) {
      if (MediaQuery.disableAnimationsOf(ctx)) {
        return child;
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: AppMotion.emphasized,
        reverseCurve: AppMotion.exit,
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.08),
            end: Offset.zero,
          ).animate(curved),
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.95, end: 1.0).animate(curved),
            alignment: Alignment.bottomCenter,
            child: child,
          ),
        ),
      );
    },
  );
}

class _MoreMenuPanelCard extends StatelessWidget {
  const _MoreMenuPanelCard({
    required this.onSettingsPage,
    required this.onOpenSettings,
    required this.currentMode,
    required this.onSelectMode,
  });

  final bool onSettingsPage;
  final VoidCallback onOpenSettings;
  final TimelineViewMode currentMode;
  final ValueChanged<TimelineViewMode>? onSelectMode;

  static Key _keyForMode(TimelineViewMode mode) => switch (mode) {
    TimelineViewMode.timeline => const ValueKey<String>('moreModeTimeline'),
    TimelineViewMode.period => const ValueKey<String>('moreModePeriod'),
    TimelineViewMode.chain => const ValueKey<String>('moreModeChain'),
  };

  static IconData _iconForMode(TimelineViewMode mode) => switch (mode) {
    TimelineViewMode.timeline => Icons.view_day_rounded,
    TimelineViewMode.period => Icons.horizontal_split_rounded,
    TimelineViewMode.chain => Icons.account_tree_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final minTarget = UiScale.minTouchTargetOf(context);

    return Material(
      key: const ValueKey<String>('moreMenuPanel'),
      color: scheme.surfaceContainerHigh,
      elevation: 6,
      shadowColor: scheme.shadow.withValues(alpha: 0.18),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '更多',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey<String>('closeMoreMenu'),
                  tooltip: '关闭',
                  constraints: BoxConstraints(
                    minWidth: minTarget,
                    minHeight: minTarget,
                  ),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text(
                      '时间轴视图（数据互通）',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  for (final mode in TimelineViewMode.values) ...<Widget>[
                    _MenuActionCard(
                      cardKey: _keyForMode(mode),
                      icon: _iconForMode(mode),
                      title: mode.label,
                      subtitle: mode.subtitle,
                      active: !onSettingsPage && currentMode == mode,
                      minTarget: minTarget,
                      onTap: () {
                        Navigator.of(context).pop();
                        onSelectMode?.call(mode);
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                  Divider(
                    height: 12,
                    thickness: 1,
                    color: scheme.outlineVariant,
                  ),
                  const SizedBox(height: 4),
                  _MenuActionCard(
                    cardKey: const ValueKey<String>('moreMenuSettings'),
                    icon: Icons.settings_rounded,
                    title: '设置',
                    subtitle: onSettingsPage
                        ? '当前正在设置页'
                        : '时间轴显示范围、吸附粒度与主题',
                    active: onSettingsPage,
                    minTarget: minTarget,
                    onTap: () {
                      Navigator.of(context).pop();
                      if (!onSettingsPage) {
                        onOpenSettings();
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuActionCard extends StatelessWidget {
  const _MenuActionCard({
    required this.cardKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.active,
    required this.minTarget,
    required this.onTap,
  });

  final Key cardKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool active;
  final double minTarget;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Material(
      color: active
          ? scheme.primaryContainer.withValues(alpha: 0.55)
          : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: active
              ? scheme.primary.withValues(alpha: 0.45)
              : scheme.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: cardKey,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(52.0, minTarget),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 10,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final hideLeadingIcon = constraints.maxWidth < 140;
                return Row(
                  children: <Widget>[
                    if (!hideLeadingIcon) ...<Widget>[
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: active
                              ? scheme.primary
                              : scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          icon,
                          size: 20,
                          color: active
                              ? scheme.onPrimary
                              : scheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      active
                          ? Icons.check_circle_rounded
                          : Icons.chevron_right_rounded,
                      size: 20,
                      color: active ? scheme.primary : scheme.onSurfaceVariant,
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
