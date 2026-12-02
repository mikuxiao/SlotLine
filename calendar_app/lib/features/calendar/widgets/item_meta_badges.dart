import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../data/models/item_meta_model.dart';

/// 卡片上的轻量化 16 项扩展元数据微标行（优先级、排期、重复、提醒、附件、前后置与最多 2 个标签）。
class ItemMetaBadges extends StatelessWidget {
  const ItemMetaBadges({
    super.key,
    required this.meta,
    required this.color,
    this.showSchedule = false,
  });

  final ItemMeta meta;
  final Color color;
  final bool showSchedule;

  bool get _hasAny =>
      meta.priority.isImportant ||
      meta.repeatRule != RepeatRule.none ||
      meta.reminder != ReminderOption.none ||
      (showSchedule && (meta.plannedStart != null || meta.dueDate != null)) ||
      meta.tags.isNotEmpty ||
      meta.predecessorRefs.isNotEmpty ||
      meta.successorRefs.isNotEmpty ||
      meta.links.isNotEmpty ||
      meta.imagePaths.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    if (!_hasAny) return const SizedBox.shrink();

    final badges = <Widget>[];
    if (meta.priority.isImportant && meta.priority.accentColor != null) {
      badges.add(
        Tooltip(
          message: meta.priority.label,
          child: Icon(
            meta.priority.flagIcon,
            size: 13,
            color: meta.priority.accentColor!,
          ),
        ),
      );
    }
    if (showSchedule && (meta.plannedStart != null || meta.dueDate != null)) {
      final start = meta.plannedStart;
      final end = meta.dueDate;
      final text = start != null && end != null
          ? '${TimeUtils.monthDay(start)} ${TimeUtils.hhmm(start)}–${TimeUtils.hhmm(end)}'
          : TimeUtils.monthDay(start ?? end!);
      badges.add(_BadgeItem(icon: Icons.schedule_rounded, text: text, color: color));
    }
    if (meta.repeatRule != RepeatRule.none) {
      badges.add(
        _BadgeItem(
          icon: Icons.repeat_rounded,
          text: meta.repeatRule.label,
          color: color,
        ),
      );
    }
    if (meta.reminder != ReminderOption.none) {
      badges.add(
        _BadgeItem(
          icon: Icons.notifications_none_rounded,
          text: meta.reminder.label,
          color: color,
        ),
      );
    }
    if (meta.predecessorRefs.isNotEmpty || meta.successorRefs.isNotEmpty) {
      badges.add(
        _BadgeItem(
          icon: Icons.account_tree_outlined,
          text: '${meta.predecessorRefs.length}/${meta.successorRefs.length}',
          color: color,
        ),
      );
    }
    if (meta.links.isNotEmpty) {
      badges.add(
        _BadgeItem(
          icon: Icons.link_rounded,
          text: '${meta.links.length}',
          color: color,
        ),
      );
    }
    if (meta.imagePaths.isNotEmpty) {
      badges.add(
        _BadgeItem(
          icon: Icons.image_outlined,
          text: '${meta.imagePaths.length}',
          color: color,
        ),
      );
    }
    for (final tag in meta.tags.take(2)) {
      badges.add(
        Text(
          '#$tag',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.metaText.copyWith(fontSize: 11.5, color: color),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Wrap(
        spacing: 8,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: badges,
      ),
    );
  }
}

class _BadgeItem extends StatelessWidget {
  const _BadgeItem({
    required this.icon,
    required this.text,
    required this.color,
  });

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 2),
        Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.metaText.copyWith(fontSize: 11.5, color: color),
        ),
      ],
    );
  }
}
