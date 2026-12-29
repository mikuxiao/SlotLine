import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/item_meta_model.dart';

/// 统一底部多选操作条载荷（替换主底栏，不产生双层堆叠）。
/// 仅包含：完成/恢复、移动（可选）、优先级、删除（不含语义日期速选）。
class BatchBarPayload {
  const BatchBarPayload({
    required this.ownerId,
    required this.selectedCount,
    required this.allSelectedDone,
    required this.onToggleDone,
    this.onMove,
    required this.onPriority,
    required this.onDelete,
  });

  final String ownerId;
  final int selectedCount;
  final bool allSelectedDone;
  final VoidCallback onToggleDone;
  final VoidCallback? onMove;
  final VoidCallback onPriority;
  final VoidCallback onDelete;
}

/// 当前激活的底部多选操作条状态；非空时在 `DayViewPage` 中平滑替换 `BottomNavBar`。
final activeBatchBarProvider = StateProvider<BatchBarPayload?>((ref) => null);

/// 延续原 `BottomNavBar` 规范的底部多选操作栏。
class BatchBottomActionBar extends StatelessWidget {
  const BatchBottomActionBar({super.key, required this.payload});

  final BatchBarPayload payload;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);
    final barHeight = math.max(80.0, minTarget);
    final hasSelection = payload.selectedCount > 0;
    final activeColor = dark ? scheme.onSurface : AppColors.titleDark;
    final disabledColor = dark
        ? scheme.onSurfaceVariant.withValues(alpha: 0.38)
        : AppColors.textMuted.withValues(alpha: 0.6);
    final deleteColor = hasSelection ? scheme.error : disabledColor;

    return DecoratedBox(
      key: const Key('batchBottomActionBar'),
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
                child: _BatchBarActionCell(
                  cellKey: const Key('batchBarToggleDone'),
                  icon: payload.allSelectedDone
                      ? Icons.replay_rounded
                      : Icons.check_circle_outline_rounded,
                  label: payload.allSelectedDone ? '恢复' : '完成',
                  color: hasSelection ? activeColor : disabledColor,
                  onTap: hasSelection ? payload.onToggleDone : null,
                ),
              ),
              if (payload.onMove != null)
                Expanded(
                  child: _BatchBarActionCell(
                    cellKey: const Key('batchBarMove'),
                    icon: Icons.drive_file_move_outline,
                    label: '移动',
                    color: hasSelection ? activeColor : disabledColor,
                    onTap: hasSelection ? payload.onMove : null,
                  ),
                ),
              Expanded(
                child: _BatchBarActionCell(
                  cellKey: const Key('batchBarPriority'),
                  icon: Icons.flag_outlined,
                  label: '优先级',
                  color: hasSelection ? activeColor : disabledColor,
                  onTap: hasSelection ? payload.onPriority : null,
                ),
              ),
              Expanded(
                child: _BatchBarActionCell(
                  cellKey: const Key('batchBarDelete'),
                  icon: Icons.delete_outline_rounded,
                  label: '删除',
                  color: deleteColor,
                  onTap: hasSelection ? payload.onDelete : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BatchBarActionCell extends StatelessWidget {
  const _BatchBarActionCell({
    required this.cellKey,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final Key cellKey;
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: InkWell(
        key: cellKey,
        onTap: onTap,
        child: SizedBox.expand(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: 22, color: color),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: color,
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

/// 批量设置优先级底栏弹窗（沿用 `AppSheetHeader` 原风格）。
Future<ItemPriority?> showBatchPrioritySheet(
  BuildContext context, {
  required int selectedCount,
}) {
  final target = UiScale.minTouchTargetOf(context);
  final scheme = Theme.of(context).colorScheme;
  final options = <ItemPriority>[
    ItemPriority.high,
    ItemPriority.medium,
    ItemPriority.none,
  ];

  return showAppFloatingPanel<ItemPriority>(
    context: context,
    barrierLabel: '关闭优先级设置面板',
    maxWidth: 360,
    aboveBottomNav: true,
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppFloatingPanelHeader(
          icon: Icons.flag_outlined,
          title: '设置 $selectedCount 项优先级',
          onClose: () => Navigator.of(sheetContext).pop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
            child: AppFloatingPanelCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  for (int i = 0; i < options.length; i++) ...<Widget>[
                    if (i > 0)
                      Divider(
                        height: 1,
                        thickness: 0.8,
                        indent: 14,
                        endIndent: 14,
                        color: scheme.outlineVariant,
                      ),
                    ListTile(
                      key: ValueKey<String>(
                        'batchPriority-${options[i].storageKey}',
                      ),
                      minTileHeight: target,
                      leading: Icon(
                        options[i].flagIcon,
                        color: options[i].accentColor ?? scheme.onSurfaceVariant,
                      ),
                      title: Text(
                        options[i].label,
                        style: TextStyle(
                          color: options[i].accentColor ?? scheme.onSurface,
                          fontWeight: options[i] == ItemPriority.none
                              ? FontWeight.w500
                              : FontWeight.w600,
                        ),
                      ),
                      onTap: () => Navigator.of(sheetContext).pop(options[i]),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
