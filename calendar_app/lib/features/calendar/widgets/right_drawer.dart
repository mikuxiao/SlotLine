import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../providers/events_provider.dart';

/// 右侧独立侧边栏（endDrawer）：采用与左侧 [SideDrawer] 一致的视觉语言与基础列表框架，
/// 预留为右侧快捷扩展列表，仅通过右下角 [RightDrawerButton] 打开，不抢右边缘换日手势。
class RightDrawer extends ConsumerWidget {
  const RightDrawer({super.key, this.items = const <Widget>[]});

  final List<Widget> items;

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
                      '这里预留为右侧扩展列表，后续可接入待办、快捷模板或分组清单',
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
class RightDrawerButton extends StatelessWidget {
  const RightDrawerButton({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = math.max(52.0, UiScale.minTouchTargetOf(context));
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: scheme.outlineVariant),
    );

    return Material(
      color: scheme.primaryContainer,
      elevation: 3,
      shadowColor: Colors.black26,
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
    );
  }
}
