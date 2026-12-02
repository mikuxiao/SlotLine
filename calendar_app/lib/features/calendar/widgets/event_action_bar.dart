import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_model.dart';

/// 选中事件底栏统一操作条：与 [InlineInputBar] 视觉保持一致，左侧展示颜色标记与时刻范围，
/// 右侧提供编辑详情、删除与「完成」按钮，确保在块内原位编辑标题后一键提交或展开详情。
class EventActionBar extends StatelessWidget {
  const EventActionBar({
    super.key,
    required this.event,
    required this.isDone,
    required this.onToggleDone,
    this.onUnschedule,
    required this.onEdit,
    required this.onDelete,
    required this.onClose,
  });

  final Event event;
  final bool isDone;
  final VoidCallback onToggleDone;
  final VoidCallback? onUnschedule;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final range =
        '${TimeUtils.hhmm(event.startTime)} – ${TimeUtils.hhmm(event.endTime)}';

    final info = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 4,
          height: 22,
          decoration: BoxDecoration(
            color: Color(event.color),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: AppConstants.sm),
        Icon(Icons.schedule_rounded, size: 16, color: scheme.primary),
        const SizedBox(width: AppConstants.xs),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              range,
              maxLines: 1,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
                fontFeatures: AppTextStyles.tabularFigures,
                color: context.timelineTokens.blockMeta,
              ),
            ),
          ),
        ),
      ],
    );

    final buttons = <Widget>[
      IconButton(
        key: const Key('toggleDoneSelectedEvent'),
        tooltip: isDone ? '标记为未完成' : '标记为已完成',
        style: IconButton.styleFrom(
          minimumSize: Size(target, target),
          backgroundColor: isDone
              ? scheme.primaryContainer
              : scheme.surfaceContainerHigh,
          foregroundColor: isDone
              ? scheme.onPrimaryContainer
              : scheme.onSurface,
        ),
        onPressed: onToggleDone,
        icon: Icon(
          isDone ? Icons.check_circle_rounded : Icons.check_circle_outline_rounded,
        ),
      ),
      if (onUnschedule != null)
        IconButton(
          key: const Key('unscheduleSelectedEvent'),
          tooltip: '取消具体时刻，移回待排程',
          style: IconButton.styleFrom(
            minimumSize: Size(target, target),
            backgroundColor: scheme.surfaceContainerHigh,
            foregroundColor: scheme.onSurface,
          ),
          onPressed: onUnschedule,
          icon: const Icon(Icons.event_busy_outlined),
        ),
      IconButton(
        key: const Key('editSelectedEvent'),
        tooltip: '编辑详情',
        style: IconButton.styleFrom(
          minimumSize: Size(target, target),
          backgroundColor: scheme.surfaceContainerHigh,
          foregroundColor: scheme.onSurface,
        ),
        onPressed: onEdit,
        icon: const Icon(Icons.tune_rounded),
      ),
      IconButton(
        key: const Key('deleteSelectedEvent'),
        tooltip: '删除记录',
        style: IconButton.styleFrom(
          minimumSize: Size(target, target),
          backgroundColor: scheme.errorContainer,
          foregroundColor: scheme.onErrorContainer,
        ),
        onPressed: onDelete,
        icon: const Icon(Icons.delete_outline_rounded),
      ),
      TextButton(
        key: const Key('closeEventActions'),
        style: TextButton.styleFrom(
          minimumSize: Size(target, target),
          backgroundColor: scheme.primaryContainer,
          foregroundColor: scheme.onPrimaryContainer,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: AppConstants.md),
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
        onPressed: onClose,
        child: const Text('收起'),
      ),
    ];

    return Padding(
      key: const Key('eventActionBar'),
      padding: const EdgeInsets.fromLTRB(
        AppConstants.md,
        0,
        AppConstants.md,
        AppConstants.inlineBarGap,
      ),
      child: AppSurfaceCard(
        color: scheme.surfaceContainerLowest,
        borderRadius: AppRadius.input,
        boxShadow: context.dragShadows.input,
        padding: const EdgeInsets.symmetric(
          horizontal: AppConstants.sm,
          vertical: AppConstants.xs,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 280) {
              return Row(
                children: <Widget>[
                  Expanded(child: info),
                  const SizedBox(width: AppConstants.xs),
                  Wrap(spacing: AppConstants.xs, children: buttons),
                ],
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                info,
                const SizedBox(height: AppConstants.xs),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: AppConstants.xs,
                  runSpacing: AppConstants.xs,
                  children: buttons,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
