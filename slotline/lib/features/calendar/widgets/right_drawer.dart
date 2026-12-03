import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/file_shelf_provider.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import 'event_block.dart';
import 'node_editor_sheet.dart';

/// 右侧独立侧边栏（endDrawer）：
/// - 在「刻度轴」与「清单·按时段」模式下展示「今日待排程」：把未定时刻待办一键排入或自选时刻落位到刻度轴；
/// - 在「清单·按触发点」模式下展示「待归入日程」收件箱（支持单点直入与多点展开）。
class RightDrawer extends ConsumerStatefulWidget {
  const RightDrawer({
    super.key,
    this.items = const <Widget>[],
    this.onJumpToTimeline,
  });

  final List<Widget> items;
  final ValueChanged<Event>? onJumpToTimeline;

  @override
  ConsumerState<RightDrawer> createState() => _RightDrawerState();
}

class _RightDrawerState extends ConsumerState<RightDrawer> {
  String? _lockedTargetNodeId;
  String? _expandedEventId;
  String? _lastSyncedDateKey;
  bool _didInitFocusSync = false;
  ({DateTime day, String eventId, String nodeTitle})? _pendingUndo;
  ({
    Event before,
    bool hadExplicitTime,
    int? prevDuration,
    DateTime scheduledStart,
  })? _pendingScheduleUndo;
  Timer? _undoTimer;

  @override
  void dispose() {
    _undoTimer?.cancel();
    super.dispose();
  }

  void _syncFocusTarget(DateTime day, List<TriggerNode> activeNodes) {
    final dateKey = formatAxisDateKey(day);
    if (_didInitFocusSync && _lastSyncedDateKey == dateKey) {
      return;
    }
    _didInitFocusSync = true;
    _lastSyncedDateKey = dateKey;
    _expandedEventId = null;
    _pendingUndo = null;
    _pendingScheduleUndo = null;
    _undoTimer?.cancel();
    final focusedId = ref.read(activeChainNodeIdProvider);
    if (focusedId != null && activeNodes.any((n) => n.id == focusedId)) {
      _lockedTargetNodeId = focusedId;
    } else {
      _lockedTargetNodeId = null;
    }
  }

  void _assignEvent(
    BuildContext context,
    DateTime day,
    Event event,
    TriggerNode targetNode,
  ) {
    unawaited(HapticFeedback.lightImpact());
    final axis = ref.read(eventAxisProvider.notifier);
    axis.bindEventToNode(day, targetNode.id, event.id);

    _undoTimer?.cancel();
    setState(() {
      if (_expandedEventId == event.id) {
        _expandedEventId = null;
      }
      _pendingUndo = (
        day: day,
        eventId: event.id,
        nodeTitle: targetNode.title,
      );
      _pendingScheduleUndo = null;
    });
    _undoTimer = Timer(AppConstants.undoSnackbarDuration, () {
      if (mounted && _pendingUndo?.eventId == event.id) {
        setState(() => _pendingUndo = null);
      }
    });
  }

  void _undoLastAssign() {
    final pending = _pendingUndo;
    if (pending == null) return;
    _undoTimer?.cancel();
    ref
        .read(eventAxisProvider.notifier)
        .detachEventFromNodes(pending.day, pending.eventId);
    setState(() => _pendingUndo = null);
  }

  Future<void> _scheduleEventToRange(
    Event event,
    DateTime start,
    DateTime end,
  ) async {
    unawaited(HapticFeedback.lightImpact());
    final axis = ref.read(eventAxisProvider.notifier);
    final repo = ref.read(eventRepositoryProvider);
    final hadExplicit = axis.hasExplicitTime(event.id);
    final prevDuration = axis.explicitDurationOf(event.id);

    await repo.reschedule(event.id, start, end);
    axis.setExplicitTime(event.id, true);
    axis.setExplicitDuration(event.id, end.difference(start).inMinutes);
    if (!mounted) return;

    _undoTimer?.cancel();
    setState(() {
      _pendingUndo = null;
      _pendingScheduleUndo = (
        before: event,
        hadExplicitTime: hadExplicit,
        prevDuration: prevDuration,
        scheduledStart: start,
      );
    });
    _undoTimer = Timer(AppConstants.undoSnackbarDuration, () {
      if (mounted && _pendingScheduleUndo?.before.id == event.id) {
        setState(() => _pendingScheduleUndo = null);
      }
    });
  }

  Future<void> _undoLastSchedule() async {
    final pending = _pendingScheduleUndo;
    if (pending == null) return;
    _undoTimer?.cancel();
    final repo = ref.read(eventRepositoryProvider);
    final axis = ref.read(eventAxisProvider.notifier);
    await repo.reschedule(
      pending.before.id,
      pending.before.startTime,
      pending.before.endTime,
    );
    axis.setExplicitTime(pending.before.id, pending.hadExplicitTime);
    axis.setExplicitDuration(pending.before.id, pending.prevDuration);
    if (mounted) {
      setState(() => _pendingScheduleUndo = null);
    }
  }

  Future<void> _pickAndScheduleTime(
    BuildContext context,
    DateTime day,
    Event event,
    ({DateTime start, DateTime end}) suggested,
  ) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(suggested.start),
      helpText: '选择排入时刻',
      cancelText: '取消',
      confirmText: '排入',
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (!mounted || picked == null) return;
    final duration = suggested.end.difference(suggested.start).inMinutes;
    final range = clampSameDayRange(day, picked.hour, picked.minute, duration);
    await _scheduleEventToRange(event, range.start, range.end);
  }

  Future<void> _createTriggerAndMaybeBind(
    BuildContext context,
    DateTime day, {
    Event? eventToBind,
    bool lockCreated = false,
  }) async {
    final result = await showNodeEditorSheet(
      context: context,
      ref: ref,
      day: day,
    );
    if (!mounted ||
        result == null ||
        result.action != NodeEditorAction.saved ||
        !context.mounted) {
      return;
    }
    final created = result.triggerNode;
    if (created != null) {
      if (eventToBind != null) {
        _assignEvent(context, day, eventToBind, created);
        return;
      }
      if (lockCreated) {
        setState(() => _lockedTargetNodeId = created.id);
      }
    } else if (result.periodSlot != null && eventToBind != null) {
      final range = EventAxisNotifier.buildSlotEventRange(
        day,
        result.periodSlot!,
        ref.read(settingsProvider).defaultDurationMinutes,
      );
      await _scheduleEventToRange(eventToBind, range.start, range.end);
    }
  }

  @override
  Widget build(BuildContext context) {
    final day = ref.watch(currentDateProvider);
    final mainTab = ref.watch(mainNavTabProvider);
    final viewMode = ref.watch(timelineViewModeProvider);
    final isChainInboxMode =
        mainTab == MainNavTab.timeline &&
        viewMode == TimelineViewMode.chain &&
        widget.items.isEmpty;
    final isScheduleInboxMode =
        mainTab == MainNavTab.timeline &&
        (viewMode == TimelineViewMode.timeline || viewMode.isChecklist) &&
        widget.items.isEmpty;

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final target = UiScale.minTouchTargetOf(context);

    if (isScheduleInboxMode) {
      return _buildScheduleInboxDrawer(
        context: context,
        day: day,
        viewMode: viewMode,
        theme: theme,
        scheme: scheme,
        target: target,
      );
    }

    if (!isChainInboxMode) {
      return _buildDefaultDrawer(
        context: context,
        day: day,
        theme: theme,
        scheme: scheme,
        target: target,
      );
    }

    final events = ref.watch(eventsProvider(day)).value ?? const <Event>[];
    final axisState = ref.watch(eventAxisProvider);
    final dayData = ref.read(eventAxisProvider.notifier).resolveDay(day);
    final activeNodes = dayData.activeNodes;
    _syncFocusTarget(day, activeNodes);

    final lockedNode = _lockedTargetNodeId == null
        ? null
        : activeNodes.where((n) => n.id == _lockedTargetNodeId).firstOrNull;
    final TriggerNode? effectiveDirectTarget = activeNodes.length == 1
        ? activeNodes.first
        : lockedNode;
    final unboundEvents = EventAxisNotifier.unboundEventsForDay(
      events,
      dayData,
    );

    return Drawer(
      key: const Key('rightDrawer'),
      child: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            Expanded(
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
                              Text('待归入日程', style: theme.textTheme.titleLarge),
                              const SizedBox(height: 2),
                              Text(
                                '${day.month}月${day.day}日 · ${unboundEvents.isEmpty ? '全部已归入' : '${unboundEvents.length} 条待整理'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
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
                  const SizedBox(height: AppConstants.md),
                  _buildTargetSelectorSection(
                    context: context,
                    day: day,
                    activeNodes: activeNodes,
                    lockedNode: lockedNode,
                    minTarget: target,
                  ),
                  const SizedBox(height: AppConstants.lg),
                  AppSectionHeader(
                    unboundEvents.isEmpty
                        ? '今日日程'
                        : '待归入（${unboundEvents.length}）',
                  ),
                  if (unboundEvents.isEmpty)
                    AppSurfaceCard(
                      key: const Key('rightDrawerAllAssignedEmpty'),
                      color: scheme.surfaceContainerLowest,
                      padding: const EdgeInsets.all(AppConstants.lg),
                      child: Column(
                        children: <Widget>[
                          const Icon(
                            Icons.check_circle_outline_rounded,
                            size: 32,
                            color: Color(0xFF10B981),
                          ),
                          const SizedBox(height: AppConstants.sm),
                          Text(
                            '全部日程已归入触发点',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: AppConstants.xs),
                          Text(
                            '在刻度轴或时段轴新建的独立日程会暂存在这里，方便随时收进行为链。',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: context.timelineTokens.axisLabel,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    for (final ev in unboundEvents)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppConstants.sm),
                        child: _buildUnboundEventCard(
                          context: context,
                          day: day,
                          event: ev,
                          activeNodes: activeNodes,
                          effectiveDirectTarget: effectiveDirectTarget,
                          axisState: axisState,
                          minTarget: target,
                        ),
                      ),
                ],
              ),
            ),
            if (_pendingUndo != null)
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppConstants.md,
                    0,
                    AppConstants.md,
                    AppConstants.md,
                  ),
                  child: Material(
                    key: const Key('rightDrawerUndoBanner'),
                    color: scheme.inverseSurface,
                    borderRadius: BorderRadius.circular(AppRadius.input),
                    elevation: 3,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              '已归入「${_pendingUndo!.nodeTitle}」',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onInverseSurface,
                              ),
                            ),
                          ),
                          TextButton(
                            key: const Key('rightDrawerUndoBtn'),
                            style: TextButton.styleFrom(
                              minimumSize: Size(target, target),
                              foregroundColor: scheme.inversePrimary,
                            ),
                            onPressed: _undoLastAssign,
                            child: const Text('撤销'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildScheduleInboxDrawer({
    required BuildContext context,
    required DateTime day,
    required TimelineViewMode viewMode,
    required ThemeData theme,
    required ColorScheme scheme,
    required double target,
  }) {
    final events = ref.watch(eventsProvider(day)).value ?? const <Event>[];
    final axisState = ref.watch(eventAxisProvider);
    final settings = ref.watch(settingsProvider);
    final now = ref.watch(currentTimeProvider);
    final scheduledEvents = EventAxisNotifier.scheduledEventsForDay(
      events,
      axisState,
    );
    final unscheduledEvents = EventAxisNotifier.unscheduledEventsForDay(
      events,
      axisState,
    );
    final slots = axisState.activePeriodSlots;
    final dayData = ref.read(eventAxisProvider.notifier).resolveDay(day);
    final tokens = context.timelineTokens;
    final dark = context.isDark;

    return Drawer(
      key: const Key('rightDrawer'),
      child: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            Expanded(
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
                              Text('今日待排程', style: theme.textTheme.titleLarge),
                              const SizedBox(height: 2),
                              Text(
                                '${day.month}月${day.day}日 · ${unscheduledEvents.isEmpty ? '全部已排入刻度轴' : '${unscheduledEvents.length} 条未定时刻'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontFeatures: AppTextStyles.tabularFigures,
                                  color: tokens.axisLabel,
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
                  AppSectionHeader(
                    unscheduledEvents.isEmpty
                        ? '排程状态'
                        : '待排入刻度轴（${unscheduledEvents.length}）',
                  ),
                  if (unscheduledEvents.isEmpty)
                    AppSurfaceCard(
                      key: const Key('rightDrawerAllScheduledEmpty'),
                      color: scheme.surfaceContainerLowest,
                      padding: const EdgeInsets.all(AppConstants.lg),
                      child: Column(
                        children: <Widget>[
                          const Icon(
                            Icons.event_available_rounded,
                            size: 32,
                            color: Color(0xFF10B981),
                          ),
                          const SizedBox(height: AppConstants.sm),
                          Text(
                            '今日任务均已排入刻度轴',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: AppConstants.xs),
                          Text(
                            '在清单中随手记的无时间待办会汇总在这里，方便随时排入刻度轴具体时刻。',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.axisLabel,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    for (final ev in unscheduledEvents) ...<Widget>[
                      Builder(
                        builder: (ctx) {
                          final suggested =
                              EventAxisNotifier.suggestScheduleRange(
                                day,
                                ev,
                                scheduledEvents,
                                slots,
                                settings.defaultDurationMinutes,
                                now,
                              );
                          final done = axisState.doneEventIds.contains(ev.id);
                          final slot = EventAxisNotifier.matchPeriodSlot(
                            ev.startTime,
                            slots,
                          );
                          final trigger =
                              EventAxisNotifier.findTriggerNodeForEvent(
                                ev.id,
                                dayData,
                              );
                          final base = Color(ev.color);
                          final fill = done
                              ? (dark
                                    ? scheme.surfaceContainerLow
                                    : const Color(0xFFF1F5F9))
                              : EventBlockStyle.fill(base, dark: dark);
                          final stripe = done
                              ? (dark
                                    ? scheme.outlineVariant
                                    : const Color(0xFFCBD5E1))
                              : EventBlockStyle.stripe(base, dark: dark);
                          final titleColor = done
                              ? (dark
                                    ? scheme.onSurfaceVariant.withValues(
                                        alpha: 0.55,
                                      )
                                    : const Color(0xFF94A3B8))
                              : EventBlockStyle.titleColor(base, dark: dark);
                          final metaColor = done
                              ? titleColor
                              : EventBlockStyle.metaColor(base, dark: dark);
                          final suggestedTime = TimeUtils.hhmm(suggested.start);

                          return Padding(
                            padding: const EdgeInsets.only(
                              bottom: AppConstants.sm,
                            ),
                            child: Material(
                              key: ValueKey<String>(
                                'rightDrawerUnscheduled-${ev.id}',
                              ),
                              color: fill,
                              borderRadius: BorderRadius.circular(
                                AppConstants.blockRadius,
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Stack(
                                children: <Widget>[
                                  Positioned(
                                    left: 0,
                                    top: 0,
                                    bottom: 0,
                                    width: AppConstants.blockStripeWidth,
                                    child: ColoredBox(color: stripe),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      6,
                                      6,
                                      8,
                                      6,
                                    ),
                                    child: Row(
                                      children: <Widget>[
                                        IconButton(
                                          tooltip: done ? '标记未完成' : '标记完成',
                                          style: IconButton.styleFrom(
                                            minimumSize: Size(target, target),
                                            padding: EdgeInsets.zero,
                                          ),
                                          onPressed: () {
                                            unawaited(
                                              HapticFeedback.lightImpact(),
                                            );
                                            ref
                                                .read(
                                                  eventAxisProvider.notifier,
                                                )
                                                .toggleEventDone(ev.id);
                                          },
                                          icon: Container(
                                            width: 19,
                                            height: 19,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: done
                                                  ? (dark
                                                        ? Colors.white
                                                              .withValues(
                                                                alpha: 0.22,
                                                              )
                                                        : const Color(
                                                            0xFFCBD5E1,
                                                          ))
                                                  : Colors.transparent,
                                              border: Border.all(
                                                color: done
                                                    ? Colors.transparent
                                                    : titleColor.withValues(
                                                        alpha: 0.52,
                                                      ),
                                                width: 1.5,
                                              ),
                                            ),
                                            child: done
                                                ? const Icon(
                                                    Icons.check_rounded,
                                                    size: 13,
                                                    color: Colors.white,
                                                  )
                                                : null,
                                          ),
                                        ),
                                        Expanded(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: <Widget>[
                                              Text(
                                                ev.title,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: AppTextStyles.blockTitle
                                                    .copyWith(
                                                      color: titleColor,
                                                      decoration: done
                                                          ? TextDecoration
                                                                .lineThrough
                                                          : null,
                                                      decorationColor:
                                                          titleColor,
                                                    ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                [
                                                  slot.label,
                                                  if (trigger != null)
                                                    '⚡${trigger.title}',
                                                ].join(' · '),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: AppTextStyles.axisTick
                                                    .copyWith(color: metaColor),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        FilledButton.tonal(
                                          key: ValueKey<String>(
                                            'quickSchedule-${ev.id}',
                                          ),
                                          style: FilledButton.styleFrom(
                                            minimumSize: Size(target, 36),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                            ),
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                          ),
                                          onPressed: () async {
                                            await _scheduleEventToRange(
                                              ev,
                                              suggested.start,
                                              suggested.end,
                                            );
                                            if (viewMode ==
                                                    TimelineViewMode.timeline &&
                                                widget.onJumpToTimeline !=
                                                    null) {
                                              widget.onJumpToTimeline!(
                                                ev.copyWith(
                                                  startTime: suggested.start,
                                                  endTime: suggested.end,
                                                ),
                                              );
                                            }
                                          },
                                          child: Text('排入 $suggestedTime'),
                                        ),
                                        IconButton(
                                          key: ValueKey<String>(
                                            'pickTimeSchedule-${ev.id}',
                                          ),
                                          tooltip: '自选排入时间',
                                          style: IconButton.styleFrom(
                                            minimumSize: Size(target, target),
                                          ),
                                          onPressed: () => unawaited(
                                            _pickAndScheduleTime(
                                              context,
                                              day,
                                              ev,
                                              suggested,
                                            ),
                                          ),
                                          icon: Icon(
                                            Icons.schedule_rounded,
                                            size: 18,
                                            color: metaColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                ],
              ),
            ),
            if (_pendingScheduleUndo != null)
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppConstants.md,
                    0,
                    AppConstants.md,
                    AppConstants.md,
                  ),
                  child: Material(
                    key: const Key('rightDrawerScheduleUndoBanner'),
                    color: scheme.inverseSurface,
                    borderRadius: BorderRadius.circular(AppRadius.input),
                    elevation: 3,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              '已排入 ${TimeUtils.hhmm(_pendingScheduleUndo!.scheduledStart)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onInverseSurface,
                              ),
                            ),
                          ),
                          TextButton(
                            key: const Key('rightDrawerScheduleUndoBtn'),
                            style: TextButton.styleFrom(
                              minimumSize: Size(target, target),
                              foregroundColor: scheme.inversePrimary,
                            ),
                            onPressed: () => unawaited(_undoLastSchedule()),
                            child: const Text('撤销'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDefaultDrawer({
    required BuildContext context,
    required DateTime day,
    required ThemeData theme,
    required ColorScheme scheme,
    required double target,
  }) {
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
            if (widget.items.isNotEmpty)
              ...widget.items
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

  Widget _buildTargetSelectorSection({
    required BuildContext context,
    required DateTime day,
    required List<TriggerNode> activeNodes,
    required TriggerNode? lockedNode,
    required double minTarget,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.timelineTokens;

    if (activeNodes.isEmpty) {
      return AppSurfaceCard(
        key: const Key('rightDrawerNoNodesGuide'),
        color: scheme.surfaceContainerLowest,
        padding: const EdgeInsets.all(AppConstants.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              '还没有触发点',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '先建一个触发点，或直接轻点下方日程在弹窗中新建并归入。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.axisLabel,
              ),
            ),
            const SizedBox(height: AppConstants.sm),
            FilledButton.tonalIcon(
              key: const Key('rightDrawerCreateFirstNodeBtn'),
              style: FilledButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
              ),
              onPressed: () =>
                  unawaited(_createTriggerAndMaybeBind(context, day)),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('新建触发点'),
            ),
          ],
        ),
      );
    }

    if (activeNodes.length == 1) {
      final onlyNode = activeNodes.first;
      final dotColor = Color(
        onlyNode.colorArgb ?? AppColors.eventPaletteArgb[0],
      );
      return AppSurfaceCard(
        key: const Key('rightDrawerSingleTargetHint'),
        color: scheme.surfaceContainerLowest,
        padding: const EdgeInsets.symmetric(
          horizontal: AppConstants.md,
          vertical: AppConstants.sm,
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '轻点下方日程将直接归入「${onlyNode.title}」',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 4),
            TextButton.icon(
              key: const Key('rightDrawerAddNodeBtn'),
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () =>
                  unawaited(_createTriggerAndMaybeBind(context, day)),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('新建'),
            ),
          ],
        ),
      );
    }

    return AppSurfaceCard(
      key: const Key('rightDrawerMultiTargetCard'),
      color: scheme.surfaceContainerLowest,
      padding: const EdgeInsets.all(AppConstants.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '快捷归入目标',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            lockedNode != null
                ? '已锁定「${lockedNode.title}」，轻点日程直接归入（再点取消）'
                : '选定目标可连点直入，或直接点日程展开选择',
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.axisLabel),
          ),
          const SizedBox(height: AppConstants.sm),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final node in activeNodes)
                _buildTriggerChip(
                  context: context,
                  key: ValueKey<String>('rightDrawerTargetChip-${node.id}'),
                  node: node,
                  selected: lockedNode?.id == node.id,
                  onTap: () {
                    unawaited(HapticFeedback.selectionClick());
                    setState(() {
                      _lockedTargetNodeId = lockedNode?.id == node.id
                          ? null
                          : node.id;
                      if (_lockedTargetNodeId != null) {
                        _expandedEventId = null;
                      }
                    });
                  },
                ),
              _buildActionPillChip(
                context: context,
                key: const Key('rightDrawerAddNodeBtn'),
                icon: Icons.add_rounded,
                label: '新建',
                onTap: () => unawaited(
                  _createTriggerAndMaybeBind(
                    context,
                    day,
                    lockCreated: lockedNode == null,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildUnboundEventCard({
    required BuildContext context,
    required DateTime day,
    required Event event,
    required List<TriggerNode> activeNodes,
    required TriggerNode? effectiveDirectTarget,
    required EventAxisState axisState,
    required double minTarget,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final done = axisState.doneEventIds.contains(event.id);
    final hasExplicitTime = axisState.explicitTimedEventIds.contains(event.id);
    final explicitDuration = axisState.explicitDurationMinutes[event.id];
    final locationText = event.location?.trim() ?? '';
    final metaParts = <String>[
      if (hasExplicitTime) TimeUtils.hhmm(event.startTime),
      if (explicitDuration != null)
        TimeUtils.durationLabel(Duration(minutes: explicitDuration)),
      if (locationText.isNotEmpty) locationText,
    ];

    final base = Color(event.color);
    final fill = done
        ? (dark ? scheme.surfaceContainerLow : const Color(0xFFF1F5F9))
        : EventBlockStyle.fill(base, dark: dark);
    final stripe = done
        ? (dark ? scheme.outlineVariant : const Color(0xFFCBD5E1))
        : EventBlockStyle.stripe(base, dark: dark);
    final titleColor = done
        ? (dark
              ? scheme.onSurfaceVariant.withValues(alpha: 0.55)
              : const Color(0xFF94A3B8))
        : EventBlockStyle.titleColor(base, dark: dark);
    final metaColor = done
        ? titleColor
        : EventBlockStyle.metaColor(base, dark: dark);
    final isExpanded =
        effectiveDirectTarget == null &&
        activeNodes.length >= 2 &&
        _expandedEventId == event.id;
    final animDuration = AppMotion.resolve(context, AppMotion.fast);

    return Material(
      color: fill,
      borderRadius: BorderRadius.circular(AppConstants.blockRadius),
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppConstants.blockRadius),
          border: Border.all(
            color: isExpanded
                ? EventBlockStyle.selectedBorder(base, dark: dark)
                : scheme.outlineVariant.withValues(alpha: dark ? 0.38 : 0.65),
            width: isExpanded ? 1.5 : 1.0,
          ),
        ),
        child: Stack(
          children: <Widget>[
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: AppConstants.blockStripeWidth,
              child: ColoredBox(color: stripe),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                InkWell(
                  key: ValueKey<String>('rightDrawerUnboundCard-${event.id}'),
                  onTap: () {
                    if (activeNodes.isEmpty) {
                      unawaited(
                        _createTriggerAndMaybeBind(
                          context,
                          day,
                          eventToBind: event,
                        ),
                      );
                      return;
                    }
                    if (effectiveDirectTarget != null) {
                      _assignEvent(context, day, event, effectiveDirectTarget);
                      return;
                    }
                    unawaited(HapticFeedback.selectionClick());
                    setState(() {
                      _expandedEventId = isExpanded ? null : event.id;
                    });
                  },
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: math.max(52.0, minTarget),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 6, 10, 6),
                      child: Row(
                        children: <Widget>[
                          IconButton(
                            key: ValueKey<String>(
                              'rightDrawerCheck-${event.id}',
                            ),
                            tooltip: done ? '标记未完成' : '标记完成',
                            style: IconButton.styleFrom(
                              minimumSize: Size(minTarget, minTarget),
                              padding: EdgeInsets.zero,
                            ),
                            onPressed: () {
                              unawaited(HapticFeedback.lightImpact());
                              ref
                                  .read(eventAxisProvider.notifier)
                                  .toggleEventDone(event.id);
                            },
                            icon: Container(
                              width: 19,
                              height: 19,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: done
                                    ? (dark
                                          ? Colors.white.withValues(alpha: 0.22)
                                          : const Color(0xFFCBD5E1))
                                    : Colors.transparent,
                                border: Border.all(
                                  color: done
                                      ? Colors.transparent
                                      : titleColor.withValues(alpha: 0.52),
                                  width: 1.5,
                                ),
                              ),
                              child: done
                                  ? const Icon(
                                      Icons.check_rounded,
                                      size: 13,
                                      color: Colors.white,
                                    )
                                  : null,
                            ),
                          ),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  event.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.blockTitle.copyWith(
                                    color: titleColor,
                                    fontWeight: done
                                        ? FontWeight.w400
                                        : FontWeight.w500,
                                    decoration: done
                                        ? TextDecoration.lineThrough
                                        : null,
                                    decorationColor: titleColor,
                                  ),
                                ),
                                if (metaParts.isNotEmpty) ...<Widget>[
                                  const SizedBox(height: 2),
                                  Text(
                                    metaParts.join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.axisTick.copyWith(
                                      color: metaColor,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            effectiveDirectTarget != null
                                ? Icons.arrow_forward_rounded
                                : (isExpanded
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded),
                            size: 18,
                            color: metaColor.withValues(alpha: 0.78),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                AnimatedSize(
                  duration: animDuration,
                  curve: AppMotion.emphasized,
                  alignment: Alignment.topCenter,
                  child: isExpanded
                      ? Padding(
                          key: ValueKey<String>(
                            'rightDrawerInlineChooser-${event.id}',
                          ),
                          padding: const EdgeInsets.fromLTRB(12, 0, 10, 10),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Divider(
                                height: 12,
                                thickness: 1,
                                color: scheme.outlineVariant.withValues(
                                  alpha: 0.45,
                                ),
                              ),
                              Text(
                                '归入到：',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: metaColor,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: <Widget>[
                                  for (final node in activeNodes)
                                    _buildTriggerChip(
                                      context: context,
                                      key: ValueKey<String>(
                                        'rightDrawerInlineBind-${event.id}-${node.id}',
                                      ),
                                      node: node,
                                      selected: false,
                                      onTap: () => _assignEvent(
                                        context,
                                        day,
                                        event,
                                        node,
                                      ),
                                    ),
                                  _buildActionPillChip(
                                    context: context,
                                    key: ValueKey<String>(
                                      'rightDrawerInlineAddNode-${event.id}',
                                    ),
                                    icon: Icons.add_rounded,
                                    label: '新建',
                                    onTap: () => unawaited(
                                      _createTriggerAndMaybeBind(
                                        context,
                                        day,
                                        eventToBind: event,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTriggerChip({
    required BuildContext context,
    required Key key,
    required TriggerNode node,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final accent = Color(node.colorArgb ?? AppColors.eventPaletteArgb[0]);
    final bg = selected
        ? (dark ? scheme.primaryContainer : accent.withValues(alpha: 0.18))
        : (dark ? scheme.surfaceContainerHigh : Colors.white);
    final borderColor = selected
        ? (dark ? scheme.primary : EventBlockStyle.selectedBorder(accent, dark: false))
        : scheme.outlineVariant.withValues(alpha: dark ? 0.55 : 0.8);
    final textColor = selected
        ? (dark ? scheme.onPrimaryContainer : scheme.onSurface)
        : scheme.onSurface;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: borderColor,
              width: selected ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  node.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: textColor,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActionPillChip({
    required BuildContext context,
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 15, color: scheme.primary),
              const SizedBox(width: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 右下角 Material 3 圆角方形扩展列表入口：常规 52×52dp，浅主色容器底与轻阴影。
/// 行为链模式下当存在待归入日程时，右上角叠加轻量化数字角标。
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

    final button = Material(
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
