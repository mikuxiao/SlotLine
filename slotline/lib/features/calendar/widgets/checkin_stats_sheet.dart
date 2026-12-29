import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../providers/checkin_stats_provider.dart';

/// 原风格打卡统计悬浮卡片面板（与「更多」面板统一风格 + 双主题适配）。
Future<void> showCheckinStatsSheet(BuildContext context) {
  return showAppFloatingPanel<void>(
    context: context,
    barrierLabel: '关闭打卡统计',
    maxWidth: 380,
    aboveBottomNav: true,
    builder: (_) => const _CheckinStatsSheet(),
  );
}

class _CheckinStatsSheet extends ConsumerWidget {
  const _CheckinStatsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(checkinStatsProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.timelineTokens;
    final dark = context.isDark;
    final cardFill = dark ? scheme.surfaceContainerLow : scheme.surfaceContainerLowest;
    final maxCount = math.max(
      1,
      stats.last7Days.fold<int>(0, (prev, p) => math.max(prev, p.count)),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppFloatingPanelHeader(
          icon: Icons.bar_chart_rounded,
          title: '打卡统计',
          onClose: () => Navigator.of(context).pop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
            children: <Widget>[
              Expanded(
                child: _MetricTile(
                  label: '今日完成',
                  value: '${stats.todayCount}',
                  unit: '项',
                  accent: scheme.primary,
                  fill: cardFill,
                ),
              ),
              const SizedBox(width: AppConstants.sm),
              Expanded(
                child: _MetricTile(
                  label: '近 7 日',
                  value: '${stats.weekTotal}',
                  unit: '项',
                  accent: scheme.onSurface,
                  fill: cardFill,
                ),
              ),
              const SizedBox(width: AppConstants.sm),
              Expanded(
                child: _MetricTile(
                  label: '连续打卡',
                  value: '${stats.currentStreakDays}',
                  unit: '天',
                  accent: dark
                      ? const Color(0xFF34D399)
                      : const Color(0xFF059669),
                  fill: cardFill,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppConstants.md),
          DecoratedBox(
            decoration: BoxDecoration(
              color: cardFill,
              borderRadius: BorderRadius.circular(AppRadius.input),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppConstants.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '近 7 日完成趋势',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '${stats.weekTotal} 项',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: tokens.axisLabel,
                          fontFeatures: AppTextStyles.tabularFigures,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppConstants.md),
                  SizedBox(
                    height: 118,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        for (final point in stats.last7Days)
                          Expanded(
                            child: _DailyBarColumn(
                              point: point,
                              maxCount: maxCount,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppConstants.md),
          DecoratedBox(
            decoration: BoxDecoration(
              color: cardFill,
              borderRadius: BorderRadius.circular(AppRadius.input),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppConstants.md,
                vertical: AppConstants.sm,
              ),
              child: Column(
                children: <Widget>[
                  _InfoRow(
                    label: '历史最长连续',
                    value: '${stats.bestStreakDays} 天',
                  ),
                  const Divider(height: 1),
                  _InfoRow(
                    label: '已记录完成总数',
                    value: '${stats.totalRecordedDone} 项',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppConstants.sm),
          Text(
            '仅统计开启记录时间戳后完成的日程与文件栏待办；数据完全保存在本地。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: tokens.axisLabel,
            ),
          ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.unit,
    required this.accent,
    required this.fill,
  });

  final String label;
  final String value;
  final String unit;
  final Color accent;
  final Color fill;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.timelineTokens;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadius.input),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppConstants.sm,
          vertical: AppConstants.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: tokens.axisLabel,
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: <Widget>[
                  Text(
                    value,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: accent,
                      fontFeatures: AppTextStyles.tabularFigures,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Text(
                    unit,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.axisLabel,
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

class _DailyBarColumn extends StatelessWidget {
  const _DailyBarColumn({required this.point, required this.maxCount});

  final DailyCheckinPoint point;
  final int maxCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.timelineTokens;
    final dark = context.isDark;
    final trackColor = dark
        ? scheme.surfaceContainerHighest
        : AppColors.timelineHourLine;
    final barColor = point.isToday
        ? scheme.primary
        : (point.count > 0
              ? (dark
                    ? const Color(0xFF34D399)
                    : const Color(0xFF10B981))
              : trackColor);
    const maxBarHeight = 68.0;
    final ratio = point.count <= 0 ? 0.0 : (point.count / maxCount);
    final fillHeight = point.count <= 0
        ? 4.0
        : math.max(8.0, ratio * maxBarHeight);

    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: <Widget>[
        Text(
          point.count > 0 ? '${point.count}' : '',
          style: theme.textTheme.labelSmall?.copyWith(
            color: point.isToday ? scheme.primary : tokens.axisLabel,
            fontWeight: point.isToday ? FontWeight.w700 : FontWeight.w500,
            fontFeatures: AppTextStyles.tabularFigures,
          ),
        ),
        const SizedBox(height: 4),
        Container(
          width: 14,
          height: maxBarHeight,
          alignment: Alignment.bottomCenter,
          decoration: BoxDecoration(
            color: trackColor,
            borderRadius: BorderRadius.circular(99),
          ),
          child: Container(
            width: 14,
            height: fillHeight,
            decoration: BoxDecoration(
              color: barColor,
              borderRadius: BorderRadius.circular(99),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          point.weekdayLabel,
          style: theme.textTheme.labelSmall?.copyWith(
            color: point.isToday ? scheme.primary : tokens.axisLabel,
            fontWeight: point.isToday ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = context.timelineTokens;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: tokens.axisLabel,
              ),
            ),
          ),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              fontFeatures: AppTextStyles.tabularFigures,
            ),
          ),
        ],
      ),
    );
  }
}

/// 清单页顶部紧凑打卡汇总条（仅在设置开启「打卡统计」后显示）。
class CheckinStatsSummaryStrip extends ConsumerWidget {
  const CheckinStatsSummaryStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(checkinStatsProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppConstants.lg,
        AppConstants.sm,
        AppConstants.lg,
        AppConstants.xs,
      ),
      child: AppSurfaceCard(
        key: const Key('checkinStatsSummaryStrip'),
        color: dark ? scheme.surfaceContainerLow : AppColors.cardSurface,
        borderRadius: AppConstants.cardRadius,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppConstants.cardRadius),
          onTap: () => showCheckinStatsSheet(context),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minTarget),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppConstants.md,
                vertical: AppConstants.sm,
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.bar_chart_rounded,
                    size: 18,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: AppConstants.sm),
                  Expanded(
                    child: Text(
                      '今日完成 ${stats.todayCount} 项 · 连续打卡 ${stats.currentStreakDays} 天',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                        fontFeatures: AppTextStyles.tabularFigures,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: context.timelineTokens.axisLabel,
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
