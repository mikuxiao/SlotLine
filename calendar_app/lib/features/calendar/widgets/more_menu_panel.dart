import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../providers/providers.dart';

/// 在底部导航栏上方弹出居中的“更多”浮动面板：
/// - 3 个视图切换小方块（刻度轴 / 时段 / 行为链）
/// - 迷你月历（点哪跳哪）+ 显示顶部日期栏开关
/// - 设置入口
Future<void> showMoreMenuPanel(
  BuildContext context, {
  required VoidCallback onOpenSettings,
  bool onSettingsPage = false,
  TimelineViewMode currentMode = TimelineViewMode.timeline,
  ValueChanged<TimelineViewMode>? onSelectMode,
  DateTime? selectedDate,
  ValueChanged<DateTime>? onSelectDate,
  bool weekStripVisible = true,
  ValueChanged<bool>? onToggleWeekStrip,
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
      final maxHeight = MediaQuery.sizeOf(dialogContext).height * 0.88;
      return SafeArea(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              AppConstants.lg,
              AppConstants.md,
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
                selectedDate: selectedDate ?? DateTime.now(),
                onSelectDate: onSelectDate,
                weekStripVisible: weekStripVisible,
                onToggleWeekStrip: onToggleWeekStrip,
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

class _MoreMenuPanelCard extends ConsumerStatefulWidget {
  const _MoreMenuPanelCard({
    required this.onSettingsPage,
    required this.onOpenSettings,
    required this.currentMode,
    required this.onSelectMode,
    required this.selectedDate,
    required this.onSelectDate,
    required this.weekStripVisible,
    required this.onToggleWeekStrip,
  });

  final bool onSettingsPage;
  final VoidCallback onOpenSettings;
  final TimelineViewMode currentMode;
  final ValueChanged<TimelineViewMode>? onSelectMode;
  final DateTime selectedDate;
  final ValueChanged<DateTime>? onSelectDate;
  final bool weekStripVisible;
  final ValueChanged<bool>? onToggleWeekStrip;

  @override
  ConsumerState<_MoreMenuPanelCard> createState() => _MoreMenuPanelCardState();
}

class _MoreMenuPanelCardState extends ConsumerState<_MoreMenuPanelCard> {
  late DateTime _displayMonth = DateTime(
    widget.selectedDate.year,
    widget.selectedDate.month,
  );
  late bool _weekVisible = widget.weekStripVisible;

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

  static String _shortLabelForMode(TimelineViewMode mode) => switch (mode) {
    TimelineViewMode.timeline => '刻度轴',
    TimelineViewMode.period => '时段',
    TimelineViewMode.chain => '行为链',
  };

  void _shiftMonth(int delta) {
    setState(() {
      _displayMonth = DateTime(
        _displayMonth.year,
        _displayMonth.month + delta,
      );
    });
  }

  void _jumpToToday() {
    final today = TimeUtils.dayStartOf(DateTime.now());
    Navigator.of(context).pop();
    widget.onSelectDate?.call(today);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final minTarget = UiScale.minTouchTargetOf(context);
    final monthStart = DateTime(_displayMonth.year, _displayMonth.month, 1);
    final monthEnd = DateTime(_displayMonth.year, _displayMonth.month + 1, 1);
    final countsStream = ref
        .watch(eventRepositoryProvider)
        .watchEventCountByDay(monthStart, monthEnd);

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
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 6),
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
                  // 1. 3 个视图切换小方块
                  Row(
                    children: <Widget>[
                      for (int i = 0;
                          i < TimelineViewMode.values.length;
                          i++) ...<Widget>[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(
                          child: _ModeTile(
                            tileKey: _keyForMode(TimelineViewMode.values[i]),
                            icon: _iconForMode(TimelineViewMode.values[i]),
                            label: _shortLabelForMode(
                              TimelineViewMode.values[i],
                            ),
                            active:
                                !widget.onSettingsPage &&
                                widget.currentMode ==
                                    TimelineViewMode.values[i],
                            minTarget: minTarget,
                            onTap: () {
                              Navigator.of(context).pop();
                              widget.onSelectMode?.call(
                                TimelineViewMode.values[i],
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),

                  // 2. 设置入口（置于月历上方，确保大字体倍率下无需滚动即可直达）
                  _SettingsEntryCard(
                    cardKey: const ValueKey<String>('moreMenuSettings'),
                    active: widget.onSettingsPage,
                    minTarget: minTarget,
                    onTap: () {
                      Navigator.of(context).pop();
                      if (!widget.onSettingsPage) {
                        widget.onOpenSettings();
                      }
                    },
                  ),
                  const SizedBox(height: 10),

                  // 3. 迷你月历（点哪跳哪）+ 显示顶部日期栏开关
                  Material(
                    color: scheme.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: scheme.outlineVariant),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final showInlineToday =
                                  constraints.maxWidth >= 190;
                              final headerRow = Row(
                                children: <Widget>[
                                  IconButton(
                                    key: const Key('moreCalPrevMonth'),
                                    tooltip: '上一月',
                                    constraints: BoxConstraints(
                                      minWidth: minTarget,
                                      minHeight: minTarget,
                                    ),
                                    style: IconButton.styleFrom(
                                      minimumSize: Size(minTarget, minTarget),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      padding: EdgeInsets.zero,
                                    ),
                                    onPressed: () => _shiftMonth(-1),
                                    icon: const Icon(
                                      Icons.chevron_left_rounded,
                                      size: 20,
                                    ),
                                  ),
                                  Expanded(
                                    child: Center(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          '${_displayMonth.year}年${_displayMonth.month}月',
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                                fontFeatures:
                                                    AppTextStyles.tabularFigures,
                                              ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (showInlineToday)
                                    TextButton(
                                      key: const Key('moreCalToday'),
                                      style: TextButton.styleFrom(
                                        minimumSize: Size(minTarget, minTarget),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                        ),
                                      ),
                                      onPressed: _jumpToToday,
                                      child: const Text('今天'),
                                    ),
                                  IconButton(
                                    key: const Key('moreCalNextMonth'),
                                    tooltip: '下一月',
                                    constraints: BoxConstraints(
                                      minWidth: minTarget,
                                      minHeight: minTarget,
                                    ),
                                    style: IconButton.styleFrom(
                                      minimumSize: Size(minTarget, minTarget),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      padding: EdgeInsets.zero,
                                    ),
                                    onPressed: () => _shiftMonth(1),
                                    icon: const Icon(
                                      Icons.chevron_right_rounded,
                                      size: 20,
                                    ),
                                  ),
                                ],
                              );
                              if (constraints.maxWidth < 130) {
                                return FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: SizedBox(
                                    width: 140,
                                    child: headerRow,
                                  ),
                                );
                              }
                              return headerRow;
                            },
                          ),
                          const _WeekdayHeaderRow(),
                          const SizedBox(height: 4),
                          StreamBuilder<Map<DateTime, int>>(
                            stream: countsStream,
                            builder: (context, snapshot) {
                              final counts =
                                  snapshot.data ?? const <DateTime, int>{};
                              return _MonthDayGrid(
                                month: _displayMonth,
                                selectedDate: widget.selectedDate,
                                dayCounts: counts,
                                minTarget: minTarget,
                                onSelectDay: (day) {
                                  Navigator.of(context).pop();
                                  widget.onSelectDate?.call(day);
                                },
                              );
                            },
                          ),
                          Divider(
                            height: 10,
                            thickness: 1,
                            color: scheme.outlineVariant,
                          ),
                          InkWell(
                            key: const Key('moreToggleWeekStrip'),
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              final next = !_weekVisible;
                              setState(() => _weekVisible = next);
                              widget.onToggleWeekStrip?.call(next);
                            },
                            child: ConstrainedBox(
                              constraints: BoxConstraints(minHeight: minTarget),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final compact = constraints.maxWidth < 140;
                                    return Row(
                                      children: <Widget>[
                                        if (!compact) ...<Widget>[
                                          Icon(
                                            Icons.calendar_view_week_rounded,
                                            size: 18,
                                            color: scheme.primary,
                                          ),
                                          const SizedBox(width: 8),
                                        ],
                                        Expanded(
                                          child: Text(
                                            '显示顶部日期栏',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.labelMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w500,
                                                  color: scheme.onSurface,
                                                ),
                                          ),
                                        ),
                                        Switch.adaptive(
                                          value: _weekVisible,
                                          onChanged: (next) {
                                            setState(() => _weekVisible = next);
                                            widget.onToggleWeekStrip?.call(next);
                                          },
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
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

class _ModeTile extends StatelessWidget {
  const _ModeTile({
    required this.tileKey,
    required this.icon,
    required this.label,
    required this.active,
    required this.minTarget,
    required this.onTap,
  });

  final Key tileKey;
  final IconData icon;
  final String label;
  final bool active;
  final double minTarget;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Material(
      color: active
          ? scheme.primaryContainer.withValues(alpha: 0.72)
          : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: active ? scheme.primary : scheme.outlineVariant,
          width: active ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: tileKey,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.max(60.0, minTarget)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  icon,
                  size: 20,
                  color: active
                      ? scheme.onPrimaryContainer
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active
                        ? scheme.onPrimaryContainer
                        : scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WeekdayHeaderRow extends StatelessWidget {
  const _WeekdayHeaderRow();

  static const _labels = <String>['一', '二', '三', '四', '五', '六', '日'];

  @override
  Widget build(BuildContext context) {
    final axisColor = context.timelineTokens.axisLabel;
    return Row(
      children: <Widget>[
        for (final w in _labels)
          Expanded(
            child: Center(
              child: Text(
                w,
                style: AppTextStyles.axisTick.copyWith(color: axisColor),
              ),
            ),
          ),
      ],
    );
  }
}

class _MonthDayGrid extends StatelessWidget {
  const _MonthDayGrid({
    required this.month,
    required this.selectedDate,
    required this.dayCounts,
    required this.minTarget,
    required this.onSelectDay,
  });

  final DateTime month;
  final DateTime selectedDate;
  final Map<DateTime, int> dayCounts;
  final double minTarget;
  final ValueChanged<DateTime> onSelectDay;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = context.timelineTokens;
    final today = TimeUtils.dayStartOf(DateTime.now());
    final firstDay = DateTime(month.year, month.month, 1);
    final leadingBlanks = firstDay.weekday - 1;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final totalCells = ((leadingBlanks + daysInMonth + 6) ~/ 7) * 7;
    final rows = totalCells ~/ 7;
    final cellHeight = math.max(36.0, minTarget * 0.8);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (int r = 0; r < rows; r++)
          Row(
            children: <Widget>[
              for (int c = 0; c < 7; c++)
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final slot = r * 7 + c;
                      final dayNum = slot - leadingBlanks + 1;
                      if (dayNum < 1 || dayNum > daysInMonth) {
                        return SizedBox(height: cellHeight);
                      }
                      final d = DateTime(month.year, month.month, dayNum);
                      final isSelected = TimeUtils.isSameDay(d, selectedDate);
                      final isToday = TimeUtils.isSameDay(d, today);
                      final hasEvents = (dayCounts[d] ?? 0) > 0;

                      return InkWell(
                        key: ValueKey<String>(
                          'moreCalDay-${d.year}-${d.month}-${d.day}',
                        ),
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => onSelectDay(d),
                        child: Container(
                          height: cellHeight,
                          margin: const EdgeInsets.all(1),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? scheme.primary
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                            border: !isSelected && isToday
                                ? Border.all(color: scheme.primary, width: 1.5)
                                : null,
                          ),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Text(
                                    '$dayNum',
                                    style: AppTextStyles.blockMetaBold.copyWith(
                                      color: isSelected
                                          ? scheme.onPrimary
                                          : (isToday
                                                ? scheme.primary
                                                : scheme.onSurface),
                                    ),
                                  ),
                                  if (hasEvents || isToday)
                                    Container(
                                      width: 4,
                                      height: 4,
                                      margin: const EdgeInsets.only(top: 1),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: isSelected
                                            ? scheme.onPrimary
                                            : (isToday
                                                  ? tokens.nowLine
                                                  : scheme.primary),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _SettingsEntryCard extends StatelessWidget {
  const _SettingsEntryCard({
    required this.cardKey,
    required this.active,
    required this.minTarget,
    required this.onTap,
  });

  final Key cardKey;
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
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.settings_rounded,
                          size: 20,
                          color: scheme.onPrimaryContainer,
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
                            '设置',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            active ? '当前正在设置页' : '时间轴显示范围、吸附粒度与主题',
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
