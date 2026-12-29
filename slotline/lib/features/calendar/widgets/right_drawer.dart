import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/events_provider.dart';

/// 右侧独立侧边栏（endDrawer）：暂作预留占位，待需求明确后再接入具体功能。
class RightDrawer extends ConsumerWidget {
  const RightDrawer({
    super.key,
    this.items = const <Widget>[],
    this.onJumpToTimeline,
  });

  final List<Widget> items;
  final ValueChanged<Event>? onJumpToTimeline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(currentDateProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final target = UiScale.minTouchTargetOf(context);

    return Drawer(
      key: const Key('rightDrawer'),
      child: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppConstants.lg,
            AppConstants.md,
            AppConstants.lg,
            AppConstants.xl,
          ),
          children: <Widget>[
            AppSurfaceCard(
              padding: const EdgeInsets.fromLTRB(
                AppConstants.md,
                AppConstants.sm,
                AppConstants.xs,
                AppConstants.sm,
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('快捷列表', style: theme.textTheme.titleLarge),
                        const SizedBox(height: 2),
                        Text(
                          '${day.month}月${day.day}日 ${TimeUtils.weekdayFull(day)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontFeatures: AppTextStyles.tabularFigures,
                            color: context.timelineTokens.axisLabel,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('closeRightDrawer'),
                    tooltip: '关闭列表',
                    style: IconButton.styleFrom(
                      minimumSize: Size(target, target),
                    ),
                    onPressed: () => Scaffold.of(context).closeEndDrawer(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppConstants.lg),
            const AppSectionHeader('列表内容'),
            if (items.isNotEmpty)
              ...items
            else
              AppSurfaceCard(
                color: scheme.surfaceContainerLowest,
                padding: const EdgeInsets.all(AppConstants.lg),
                child: Column(
                  children: <Widget>[
                    Icon(
                      Icons.playlist_add_rounded,
                      size: 32,
                      color: scheme.primary,
                    ),
                    const SizedBox(height: AppConstants.sm),
                    Text(
                      '暂无列表项',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: AppConstants.xs),
                    Text(
                      '这里暂作预留，功能规划确定后再接入',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: context.timelineTokens.axisLabel,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 右下角 Material 3 圆角方形扩展列表入口：常规 52×52dp，浅主色容器底与轻阴影。
/// 保留可选 [badgeCount] 参数以兼容后续扩展。
class RightDrawerButton extends StatelessWidget {
  const RightDrawerButton({super.key, this.badgeCount = 0});

  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = math.max(52.0, UiScale.minTouchTargetOf(context));
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );

    final button = RepaintBoundary(
      child: Material(
        color: scheme.primaryContainer,
        elevation: 3,
        shadowColor: const Color(0x26111827),
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: size,
          height: size,
          child: IconButton(
            key: const Key('rightDrawerButton'),
            tooltip: '打开右侧列表',
            style: IconButton.styleFrom(
              minimumSize: Size(size, size),
              foregroundColor: scheme.onPrimaryContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            onPressed: () => Scaffold.of(context).openEndDrawer(),
            icon: const Icon(Icons.format_list_bulleted_rounded),
          ),
        ),
      ),
    );

    if (badgeCount <= 0) return button;

    final badgeText = badgeCount > 99 ? '99+' : '$badgeCount';
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        button,
        Positioned(
          right: -4,
          top: -4,
          child: IgnorePointer(
            child: Container(
              key: const Key('rightDrawerBadge'),
              constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: scheme.surface, width: 1.5),
              ),
              alignment: Alignment.center,
              child: Text(
                badgeText,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontSize: 10,
                  height: 1.1,
                  fontWeight: FontWeight.w700,
                  color: scheme.onPrimary,
                  fontFeatures: AppTextStyles.tabularFigures,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
