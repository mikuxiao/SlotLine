import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:table_calendar/table_calendar.dart';

import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../providers/checkin_stats_provider.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/floating_agenda.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import '../../settings/pages/widget_settings_page.dart';
import 'checkin_stats_sheet.dart';
import 'node_category_deck.dart';

/// 在底部导航栏上方弹出居中的“更多”浮动面板：
/// - 设置入口与已归档节点管理入口
/// - 可收起 `TableCalendar` 迷你月历（点哪跳哪，仅在时间轴视图显示）
Future<void> showMoreMenuPanel(
  BuildContext context, {
  required VoidCallback onOpenSettings,
  bool onSettingsPage = false,
  bool showTimelineControls = true,
  TimelineViewMode currentMode = TimelineViewMode.timeline,
  ValueChanged<TimelineViewMode>? onSelectMode,
  DateTime? selectedDate,
  ValueChanged<DateTime>? onSelectDate,
}) {
  return showAppFloatingPanel<void>(
    context: context,
    barrierLabel: '关闭更多菜单',
    maxWidth: 360,
    maxHeightFactor: 0.88,
    aboveBottomNav: true,
    panelKey: const ValueKey<String>('moreMenuPanel'),
    builder: (_) => _MoreMenuPanelCard(
      onSettingsPage: onSettingsPage,
      showTimelineControls: showTimelineControls,
      onOpenSettings: onOpenSettings,
      selectedDate: selectedDate ?? DateTime.now(),
      onSelectDate: onSelectDate,
    ),
  );
}

class _MoreMenuPanelCard extends ConsumerStatefulWidget {
  const _MoreMenuPanelCard({
    required this.onSettingsPage,
    required this.showTimelineControls,
    required this.onOpenSettings,
    required this.selectedDate,
    required this.onSelectDate,
  });

  final bool onSettingsPage;
  final bool showTimelineControls;
  final VoidCallback onOpenSettings;
  final DateTime selectedDate;
  final ValueChanged<DateTime>? onSelectDate;

  @override
  ConsumerState<_MoreMenuPanelCard> createState() => _MoreMenuPanelCardState();
}

class _MoreMenuPanelCardState extends ConsumerState<_MoreMenuPanelCard> {
  late DateTime _focusedDay = TimeUtils.dayStartOf(widget.selectedDate);

  static const _weekdays = <String>['一', '二', '三', '四', '五', '六', '日'];

  void _shiftMonth(int delta) {
    setState(() {
      _focusedDay = DateTime(_focusedDay.year, _focusedDay.month + delta, 1);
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
    final tokens = theme.extension<TimelineTokens>()!;
    final minTarget = UiScale.minTouchTargetOf(context);
    final showTimeline = widget.showTimelineControls && !widget.onSettingsPage;
    final calendarExpanded = showTimeline
        ? ref.watch(moreCalendarExpandedProvider)
        : false;
    final checkinEnabled = ref.watch(
      settingsProvider.select((s) => s.checkinStatsEnabled),
    );
    // 精确选择归档计数，避免任何无关状态变化导致「更多」面板重建与月历闪点
    final (archivedPeriodCount, archivedTriggerCount) = ref.watch(
      eventAxisProvider.select((s) {
        final triggers = ref
            .read(eventAxisProvider.notifier)
            .resolveDay(widget.selectedDate)
            .archivedNodes
            .length;
        return (s.archivedPeriodSlots.length, triggers);
      }),
    );
    final animDuration = AppMotion.resolve(context, AppMotion.medium);
    // 仅在迷你月历真正展开时按月键复用 Riverpod 缓存流，彻底消灭 build() 内反复新建 SQLite 查询流
    final counts = (showTimeline && calendarExpanded)
        ? (ref
                  .watch(
                    _moreMonthCountsProvider((
                      year: _focusedDay.year,
                      month: _focusedDay.month,
                    )),
                  )
                  .value ??
              const <DateTime, int>{})
        : const <DateTime, int>{};

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppFloatingPanelHeader(
          title: '更多',
          closeButtonKey: const ValueKey<String>('closeMoreMenu'),
          onClose: () => Navigator.of(context).pop(),
        ),
        Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // 1. 设置入口（置于月历上方，确保大字体倍率下无需滚动即可直达）
                  _MenuEntryCard(
                    cardKey: const ValueKey<String>('moreMenuSettings'),
                    icon: Icons.settings_rounded,
                    title: '设置',
                    subtitle: widget.onSettingsPage
                        ? '当前正在设置页'
                        : '时间轴显示范围、吸附粒度与主题',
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

                  if (supportsFloatingAgenda && !widget.onSettingsPage) ...[
                    FloatingAgendaTile(
                      builder: (enabled, onChanged) => _MenuEntryCard(
                        cardKey: const Key('moreMenuFloatingAgenda'),
                        icon: Icons.picture_in_picture_alt_rounded,
                        title: '日程悬浮窗',
                        subtitle: '点按输入，拖动移位',
                        active: false,
                        minTarget: minTarget,
                        onTap: onChanged == null ? null : () => onChanged(!enabled),
                        trailing: Switch(value: enabled, onChanged: onChanged),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _MenuEntryCard(
                      cardKey: const Key('moreMenuDesktopWidget'),
                      icon: Icons.widgets_outlined,
                      title: '桌面小组件',
                      subtitle: '预览、显示设置与添加到桌面',
                      active: false,
                      minTarget: minTarget,
                      onTap: () {
                        final navigator = Navigator.of(context);
                        navigator.pop();
                        navigator.pushNamed(WidgetSettingsPage.routeName);
                      },
                    ),
                    const SizedBox(height: 10),
                  ],

                  // 3. 已归档节点入口（支持随时查看、一键恢复或彻底删除）
                  _ArchivedNodesEntryCard(
                    cardKey: const ValueKey<String>('moreMenuArchivedNodes'),
                    archivedPeriodCount: archivedPeriodCount,
                    archivedTriggerCount: archivedTriggerCount,
                    minTarget: minTarget,
                    onTap: () => unawaited(
                      showArchivedNodesSheet(
                        context,
                        selectedDate: widget.selectedDate,
                      ),
                    ),
                  ),
                  if (checkinEnabled) ...<Widget>[
                    const SizedBox(height: 10),
                    _CheckinStatsEntryCard(
                      cardKey: const ValueKey<String>('moreMenuCheckinStats'),
                      minTarget: minTarget,
                      onTap: () => unawaited(showCheckinStatsSheet(context)),
                    ),
                  ],
                  if (showTimeline) ...<Widget>[
                  const SizedBox(height: 10),

                  // 3. 可收起 TableCalendar 迷你月历（点哪跳哪）
                  Material(
                    color: scheme.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: scheme.outlineVariant),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          // 折叠标题栏
                          InkWell(
                            key: const Key('moreToggleMiniCal'),
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => ref
                                .read(moreCalendarExpandedProvider.notifier)
                                .setExpanded(!calendarExpanded),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(minHeight: minTarget),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final compact = constraints.maxWidth < 140;
                                    final showToday =
                                        constraints.maxWidth >= 190;
                                    return Row(
                                      children: <Widget>[
                                        if (!compact) ...<Widget>[
                                          Icon(
                                            Icons.calendar_month_rounded,
                                            size: 18,
                                            color: scheme.primary,
                                          ),
                                          const SizedBox(width: 8),
                                        ],
                                        Expanded(
                                          child: Text(
                                            '日历 · ${_focusedDay.year}年${_focusedDay.month}月',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.labelMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  fontFeatures:
                                                      AppTextStyles.tabularFigures,
                                                ),
                                          ),
                                        ),
                                        if (showToday)
                                          TextButton(
                                            key: const Key('moreCalToday'),
                                            style: TextButton.styleFrom(
                                              minimumSize: Size(
                                                minTarget,
                                                minTarget,
                                              ),
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                  ),
                                            ),
                                            onPressed: _jumpToToday,
                                            child: const Text('今天'),
                                          ),
                                        Icon(
                                          calendarExpanded
                                              ? Icons.expand_less_rounded
                                              : Icons.expand_more_rounded,
                                          size: 20,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                          AnimatedSize(
                            duration: animDuration,
                            curve: AppMotion.emphasized,
                            alignment: Alignment.topCenter,
                            child: calendarExpanded
                                ? Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      LayoutBuilder(
                                        builder: (context, constraints) {
                                          final headerRow = Row(
                                            children: <Widget>[
                                              IconButton(
                                                key: const Key(
                                                  'moreCalPrevMonth',
                                                ),
                                                tooltip: '上一月',
                                                constraints: BoxConstraints(
                                                  minWidth: minTarget,
                                                  minHeight: minTarget,
                                                ),
                                                style: IconButton.styleFrom(
                                                  minimumSize: Size(
                                                    minTarget,
                                                    minTarget,
                                                  ),
                                                  tapTargetSize:
                                                      MaterialTapTargetSize
                                                          .shrinkWrap,
                                                  padding: EdgeInsets.zero,
                                                ),
                                                onPressed: () =>
                                                    _shiftMonth(-1),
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
                                                      '${_focusedDay.year}年${_focusedDay.month}月',
                                                      style: theme
                                                          .textTheme
                                                          .bodyMedium
                                                          ?.copyWith(
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            fontFeatures:
                                                                AppTextStyles
                                                                    .tabularFigures,
                                                          ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              IconButton(
                                                key: const Key(
                                                  'moreCalNextMonth',
                                                ),
                                                tooltip: '下一月',
                                                constraints: BoxConstraints(
                                                  minWidth: minTarget,
                                                  minHeight: minTarget,
                                                ),
                                                style: IconButton.styleFrom(
                                                  minimumSize: Size(
                                                    minTarget,
                                                    minTarget,
                                                  ),
                                                  tapTargetSize:
                                                      MaterialTapTargetSize
                                                          .shrinkWrap,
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
                                      TableCalendar<int>(
                                        firstDay: DateTime(2000, 1, 1),
                                        lastDay: DateTime(2100, 12, 31),
                                        focusedDay: _focusedDay,
                                        currentDay: DateTime.now(),
                                        startingDayOfWeek:
                                            StartingDayOfWeek.monday,
                                        headerVisible: false,
                                        availableGestures:
                                            AvailableGestures.horizontalSwipe,
                                        daysOfWeekHeight: 22,
                                        rowHeight: math.max(
                                          36.0,
                                          minTarget * 0.78,
                                        ),
                                        selectedDayPredicate: (d) =>
                                            TimeUtils.isSameDay(
                                              d,
                                              widget.selectedDate,
                                            ),
                                        eventLoader: (d) {
                                          final c =
                                              counts[TimeUtils.dayStartOf(d)] ??
                                              0;
                                          return c > 0
                                              ? const <int>[1]
                                              : const <int>[];
                                        },
                                        onPageChanged: (focused) {
                                          setState(() {
                                            _focusedDay = DateTime(
                                              focused.year,
                                              focused.month,
                                              1,
                                            );
                                          });
                                        },
                                        onDaySelected: (selectedDay, _) {
                                          Navigator.of(context).pop();
                                          widget.onSelectDate?.call(
                                            TimeUtils.dayStartOf(selectedDay),
                                          );
                                        },
                                        calendarBuilders: CalendarBuilders<int>(
                                          dowBuilder: (_, day) => Center(
                                            child: Text(
                                              _weekdays[day.weekday - 1],
                                              maxLines: 1,
                                              style: AppTextStyles.axisTick
                                                  .copyWith(
                                                    color: tokens.axisLabel,
                                                  ),
                                            ),
                                          ),
                                          defaultBuilder: (ctx, day, _) =>
                                              _buildDayCell(
                                                day: day,
                                                scheme: scheme,
                                                tokens: tokens,
                                              ),
                                          outsideBuilder: (ctx, day, _) =>
                                              _buildDayCell(
                                                day: day,
                                                scheme: scheme,
                                                tokens: tokens,
                                                outside: true,
                                              ),
                                          selectedBuilder: (ctx, day, _) =>
                                              _buildDayCell(
                                                day: day,
                                                scheme: scheme,
                                                tokens: tokens,
                                                selected: true,
                                              ),
                                          todayBuilder: (ctx, day, _) =>
                                              _buildDayCell(
                                                day: day,
                                                scheme: scheme,
                                                tokens: tokens,
                                                today: true,
                                              ),
                                          markerBuilder: (ctx, day, events) {
                                            if (events.isEmpty) {
                                              return null;
                                            }
                                            final selected =
                                                TimeUtils.isSameDay(
                                                  day,
                                                  widget.selectedDate,
                                                );
                                            return Align(
                                              alignment: Alignment.bottomCenter,
                                              child: Container(
                                                width: 4,
                                                height: 4,
                                                margin: const EdgeInsets.only(
                                                  bottom: 4,
                                                ),
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  color: selected
                                                      ? scheme.onPrimary
                                                      : scheme.primary,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                    ],
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
  }

  Widget _buildDayCell({
    required DateTime day,
    required ColorScheme scheme,
    required TimelineTokens tokens,
    bool selected = false,
    bool today = false,
    bool outside = false,
  }) {
    final textColor = selected
        ? scheme.onPrimary
        : (today
              ? scheme.primary
              : (outside ? tokens.fadedText : scheme.onSurface));

    return Container(
      key: outside
          ? null
          : ValueKey<String>('moreCalDay-${day.year}-${day.month}-${day.day}'),
      margin: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: selected ? scheme.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        border: !selected && today
            ? Border.all(color: scheme.primary, width: 1.5)
            : null,
      ),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '${day.day}',
            style: AppTextStyles.blockMetaBold.copyWith(color: textColor),
          ),
        ),
      ),
    );
  }
}

class _MenuEntryCard extends StatelessWidget {
  const _MenuEntryCard({
    required this.cardKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.active,
    required this.minTarget,
    required this.onTap,
    this.trailing,
  });

  final Key cardKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool active;
  final double minTarget;
  final VoidCallback? onTap;
  final Widget? trailing;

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
                          icon,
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
                    trailing ?? Icon(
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

class _ArchivedNodesEntryCard extends StatelessWidget {
  const _ArchivedNodesEntryCard({
    required this.cardKey,
    required this.archivedPeriodCount,
    required this.archivedTriggerCount,
    required this.minTarget,
    required this.onTap,
  });

  final Key cardKey;
  final int archivedPeriodCount;
  final int archivedTriggerCount;
  final double minTarget;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final totalCount = archivedPeriodCount + archivedTriggerCount;

    final String subtitle;
    if (totalCount == 0) {
      subtitle = '暂无已归档节点';
    } else if (archivedPeriodCount > 0 && archivedTriggerCount > 0) {
      subtitle = '时间段 $archivedPeriodCount · 触发器 $archivedTriggerCount';
    } else if (archivedPeriodCount > 0) {
      subtitle = '$archivedPeriodCount 个时间段已归档';
    } else {
      subtitle = '$archivedTriggerCount 个触发器已归档';
    }

    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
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
                          color: totalCount > 0
                              ? scheme.secondaryContainer
                              : scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.archive_outlined,
                          size: 20,
                          color: totalCount > 0
                              ? scheme.onSecondaryContainer
                              : scheme.onSurfaceVariant,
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
                            '已归档节点',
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
                    Container(
                      key: const ValueKey<String>('moreMenuArchivedCount'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: totalCount > 0
                            ? scheme.secondaryContainer
                            : scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$totalCount',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontFeatures: AppTextStyles.tabularFigures,
                          color: totalCount > 0
                              ? scheme.onSecondaryContainer
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: scheme.onSurfaceVariant,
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

class _CheckinStatsEntryCard extends ConsumerWidget {
  const _CheckinStatsEntryCard({
    required this.cardKey,
    required this.minTarget,
    required this.onTap,
  });

  final Key cardKey;
  final double minTarget;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final stats = ref.watch(checkinStatsProvider);

    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: cardKey,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.max(52.0, minTarget)),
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
                          color: scheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.bar_chart_rounded,
                          size: 20,
                          color: scheme.onSecondaryContainer,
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
                            '打卡统计',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '今日完成 ${stats.todayCount} 项 · 连续 ${stats.currentStreakDays} 天',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontFeatures: AppTextStyles.tabularFigures,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: scheme.onSurfaceVariant,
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

/// 弹出「已归档节点」管理悬浮卡片面板，分区展示已归档的时间段与当日触发器，支持一键恢复与二次确认后彻底删除。
Future<void> showArchivedNodesSheet(
  BuildContext context, {
  required DateTime selectedDate,
}) {
  return showAppFloatingPanel<void>(
    context: context,
    barrierLabel: '关闭已归档节点面板',
    maxWidth: 380,
    maxHeightFactor: 0.78,
    aboveBottomNav: true,
    builder: (_) => _ArchivedNodesSheet(selectedDate: selectedDate),
  );
}

class _ArchivedNodesSheet extends ConsumerStatefulWidget {
  const _ArchivedNodesSheet({required this.selectedDate});

  final DateTime selectedDate;

  @override
  ConsumerState<_ArchivedNodesSheet> createState() =>
      _ArchivedNodesSheetState();
}

class _ArchivedNodesSheetState extends ConsumerState<_ArchivedNodesSheet> {
  String? _feedbackMessage;
  Timer? _feedbackTimer;

  @override
  void dispose() {
    _feedbackTimer?.cancel();
    super.dispose();
  }

  void _showFeedback(String message) {
    _feedbackTimer?.cancel();
    if (!mounted) return;
    setState(() => _feedbackMessage = message);
    _feedbackTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted) {
        setState(() => _feedbackMessage = null);
      }
    });
  }

  Future<bool> _confirmPermanentDelete({
    required String title,
    required String description,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: Text(title),
          content: Text(description),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('confirmPermanentDeleteBtn'),
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('彻底删除'),
            ),
          ],
        );
      },
    );
    return confirmed ?? false;
  }

  Future<void> _deletePeriodSlot(PeriodSlot slot) async {
    final confirmed = await _confirmPermanentDelete(
      title: '彻底删除时间段？',
      description:
          '确定要彻底删除时间段「${slot.label}」（${slot.rangeLabel}）吗？删除后无法恢复；日历中的已有日程不会被删除。',
    );
    if (!confirmed || !mounted) return;
    unawaited(HapticFeedback.lightImpact());
    ref.read(eventAxisProvider.notifier).deletePeriodSlot(slot.id);
    _showFeedback('已彻底删除时间段「${slot.label}」');
  }

  Future<void> _deleteTriggerNode(TriggerNode node) async {
    final confirmed = await _confirmPermanentDelete(
      title: '彻底删除触发器？',
      description:
          '确定要彻底删除触发器「${node.title}」吗？删除后无法恢复；其关联的日程记录仍会保留在日历中。',
    );
    if (!confirmed || !mounted) return;
    unawaited(HapticFeedback.lightImpact());
    ref
        .read(eventAxisProvider.notifier)
        .deleteTrigger(widget.selectedDate, node.id);
    _showFeedback('已彻底删除触发器「${node.title}」');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);
    final (archivedPeriods, periodSlots) = ref.watch(
      eventAxisProvider.select(
        (s) => (s.archivedPeriodSlots, s.periodSlots),
      ),
    );
    final archivedTriggers = ref.watch(
      eventAxisProvider.select(
        (_) => ref
            .read(eventAxisProvider.notifier)
            .resolveDay(widget.selectedDate)
            .archivedNodes,
      ),
    );
    final totalCount = archivedPeriods.length + archivedTriggers.length;
    final periodLabelById = <String, String>{
      for (final slot in periodSlots) slot.id: slot.label,
    };

    return Column(
      key: const ValueKey<String>('archivedNodesSheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppFloatingPanelHeader(
          icon: Icons.archive_outlined,
          title: '已归档节点',
          closeButtonKey: const Key('closeArchivedNodesSheet'),
          trailing: totalCount > 0
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$totalCount',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: AppTextStyles.tabularFigures,
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                )
              : null,
          onClose: () => Navigator.of(context).pop(),
        ),
        AnimatedSwitcher(
            duration: AppMotion.resolve(context, AppMotion.fast),
            child: _feedbackMessage == null
                ? const SizedBox.shrink()
                : Container(
                    key: ValueKey<String>(_feedbackMessage!),
                    width: double.infinity,
                    color: scheme.primaryContainer.withValues(alpha: 0.55),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 8,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.check_circle_outline_rounded,
                          size: 16,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _feedbackMessage!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: scheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          Flexible(
            child: totalCount == 0
                ? SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
                    child: Column(
                      key: const Key('archivedNodesEmptyState'),
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHigh,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.inventory_2_outlined,
                            size: 28,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          '暂无已归档节点',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '在左侧节点面板长按进入编辑排序模式，右滑卡片即可归档暂时不用的时间段或触发器。',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                    children: <Widget>[
                      Text(
                        '可一键恢复到节点流，或彻底删除（不可撤销）。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (archivedPeriods.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 14),
                        AppSectionHeader(
                          '时间段（${archivedPeriods.length}）',
                          padding: const EdgeInsets.only(bottom: 8),
                        ),
                        for (final slot in archivedPeriods)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _ArchivedNodeTile(
                              tileKey: ValueKey<String>(
                                'archivedPeriodItem-${slot.id}',
                              ),
                              restoreKey: ValueKey<String>(
                                'archivedRestorePeriod-${slot.id}',
                              ),
                              deleteKey: ValueKey<String>(
                                'archivedDeletePeriod-${slot.id}',
                              ),
                              icon: periodSlotIconAt(slot.iconIndex),
                              accent: Color(slot.colorArgb),
                              title: slot.label,
                              subtitle: '${slot.rangeLabel} · 时间段',
                              dark: dark,
                              minTarget: minTarget,
                              onRestore: () {
                                unawaited(HapticFeedback.lightImpact());
                                ref
                                    .read(eventAxisProvider.notifier)
                                    .setPeriodSlotArchived(slot.id, false);
                                _showFeedback('已恢复时间段「${slot.label}」');
                              },
                              onDelete: () => unawaited(_deletePeriodSlot(slot)),
                            ),
                          ),
                      ],
                      if (archivedTriggers.isNotEmpty) ...<Widget>[
                        SizedBox(height: archivedPeriods.isNotEmpty ? 8 : 14),
                        AppSectionHeader(
                          '节点 / 触发器 · ${widget.selectedDate.month}月${widget.selectedDate.day}日（${archivedTriggers.length}）',
                          padding: const EdgeInsets.only(bottom: 8),
                        ),
                        for (final node in archivedTriggers)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _ArchivedNodeTile(
                              tileKey: ValueKey<String>(
                                'archivedTriggerItem-${node.id}',
                              ),
                              restoreKey: ValueKey<String>(
                                'archivedRestoreTrigger-${node.id}',
                              ),
                              deleteKey: ValueKey<String>(
                                'archivedDeleteTrigger-${node.id}',
                              ),
                              icon: periodSlotIconAt(node.iconIndex),
                              accent: Color(
                                node.colorArgb ?? AppColors.nodePaletteArgb[0],
                              ),
                              title: node.title,
                              subtitle: _triggerSubtitle(node, periodLabelById),
                              dark: dark,
                              minTarget: minTarget,
                              onRestore: () {
                                unawaited(HapticFeedback.lightImpact());
                                ref
                                    .read(eventAxisProvider.notifier)
                                    .setTriggerArchived(
                                      widget.selectedDate,
                                      node.id,
                                      false,
                                    );
                                _showFeedback('已恢复触发器「${node.title}」');
                              },
                              onDelete: () =>
                                  unawaited(_deleteTriggerNode(node)),
                            ),
                          ),
                      ],
                    ],
                  ),
          ),
        ],
      );
  }

  static String _triggerSubtitle(
    TriggerNode node,
    Map<String, String> periodLabelById,
  ) {
    final boundName = node.periodSlotId != null
        ? periodLabelById[node.periodSlotId!]
        : null;
    final parts = <String>[
      '无时段触发器',
      if (boundName != null) '关联「$boundName」',
      if (node.eventIds.isNotEmpty) '${node.eventIds.length} 条关联日程',
    ];
    return parts.join(' · ');
  }
}

class _ArchivedNodeTile extends StatelessWidget {
  const _ArchivedNodeTile({
    required this.tileKey,
    required this.restoreKey,
    required this.deleteKey,
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
    required this.dark,
    required this.minTarget,
    required this.onRestore,
    required this.onDelete,
  });

  final Key tileKey;
  final Key restoreKey;
  final Key deleteKey;
  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;
  final bool dark;
  final double minTarget;
  final VoidCallback onRestore;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final iconBg = dark
        ? AppColors.sidebarClassicDarkFillFor(accent)
        : AppColors.sidebarClassicIconBgFor(accent);
    final iconFg = dark
        ? AppColors.sidebarClassicDarkAccentFor(accent)
        : AppColors.sidebarClassicLightAccentFor(accent);

    return Material(
      key: tileKey,
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.72),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final ultraNarrow = constraints.maxWidth < 250;
            final restoreButton = TextButton.icon(
              key: restoreKey,
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, math.max(36.0, minTarget - 6)),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onRestore,
              icon: const Icon(Icons.unarchive_outlined, size: 17),
              label: const Text('恢复'),
            );
            final deleteButton = IconButton(
              key: deleteKey,
              tooltip: '彻底删除',
              style: IconButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onDelete,
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: scheme.error,
              ),
            );

            return Row(
              children: <Widget>[
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: iconBg,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 17, color: iconFg),
                ),
                const SizedBox(width: 10),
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
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!ultraNarrow) ...<Widget>[
                  const SizedBox(width: 4),
                  restoreButton,
                  deleteButton,
                ] else ...<Widget>[
                  IconButton(
                    key: restoreKey,
                    tooltip: '恢复',
                    style: IconButton.styleFrom(
                      minimumSize: Size(minTarget, minTarget),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: onRestore,
                    icon: Icon(
                      Icons.unarchive_outlined,
                      size: 20,
                      color: scheme.primary,
                    ),
                  ),
                  deleteButton,
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 按 `(year, month)` 缓存的迷你月历日程计数流：
/// 避免在 `build()` 中反复新建 Drift `watchEventCountByDay` 流导致重复查库与红点闪烁。
final _moreMonthCountsProvider = StreamProvider.autoDispose
    .family<Map<DateTime, int>, ({int year, int month})>((ref, key) {
      final monthStart = DateTime(key.year, key.month, 1);
      final monthEnd = DateTime(key.year, key.month + 1, 1);
      return ref
          .watch(eventRepositoryProvider)
          .watchEventCountByDay(monthStart, monthEnd);
    });
