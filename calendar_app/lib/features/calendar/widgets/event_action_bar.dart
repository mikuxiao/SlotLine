import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_model.dart';

/// 选中事件底栏精简操作条（编辑 / 删除 / 取消）：拉伸改大小已直接交由时间轴顶部/底部拖动条完成。
class EventActionBar extends StatelessWidget {
  const EventActionBar({
    super.key,
    required this.event,
    required this.onEdit,
    required this.onDelete,
    required this.onClose,
  });

  final Event event;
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
          height: 28,
          decoration: BoxDecoration(
            color: Color(event.color),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: AppConstants.sm),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                event.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                range,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFeatures: AppTextStyles.tabularFigures,
                  color: context.timelineTokens.blockMeta,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    final buttons = <Widget>[
      IconButton(
        key: const Key('editSelectedEvent'),
        tooltip: '编辑记录',
        style: IconButton.styleFrom(
          minimumSize: Size(target, target),
          backgroundColor: scheme.primaryContainer,
          foregroundColor: scheme.onPrimaryContainer,
        ),
        onPressed: onEdit,
        icon: const Icon(Icons.edit_rounded),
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
      IconButton(
        key: const Key('closeEventActions'),
        tooltip: '取消选中',
        style: IconButton.styleFrom(
          minimumSize: Size(target, target),
        ),
        onPressed: onClose,
        icon: const Icon(Icons.close_rounded),
      ),
    ];

    return Padding(
      key: const Key('eventActionBar'),
      padding: const EdgeInsets.fromLTRB(
        AppConstants.sm,
        AppConstants.xs,
        AppConstants.sm,
        AppConstants.xs,
      ),
      child: AppSurfaceCard(
        color: scheme.surfaceContainer,
        padding: const EdgeInsets.symmetric(
          horizontal: AppConstants.sm,
          vertical: AppConstants.xs,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 260) {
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
