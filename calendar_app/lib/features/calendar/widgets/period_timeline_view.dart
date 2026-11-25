import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide DayPeriod;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import 'event_block.dart';

/// 视图二：「时段」轴视图
/// - 新建任务默认不带时间（除非手动设置时刻），创建后展示为统一高度的日程块；
/// - 支持右滑快捷切换完成态；
/// - 软键盘上方编辑工具条内嵌时间长短、备注与可选时刻。
class PeriodTimelineView extends ConsumerStatefulWidget {
  const PeriodTimelineView({
    super.key,
    required this.day,
    required this.events,
    required this.now,
  });

  final DateTime day;
  final List<Event> events;
  final DateTime now;

  @override
  ConsumerState<PeriodTimelineView> createState() => _PeriodTimelineViewState();
}

class _PeriodTimelineViewState extends ConsumerState<PeriodTimelineView> {
  static const int _emptyRowCount = 2;

  final _textController = TextEditingController();
  final _notesController = TextEditingController();
  final _focusNode = FocusNode();

  DayPeriod? _editingPeriod;
  int _editingEmptyIndex = 0;
  String? _editingEventId;
  TimeOfDay? _pickedTimeOfDay;
  late int _pickedDurationMinutes =
      ref.read(settingsProvider).defaultDurationMinutes;

  bool get _isEditing => _editingPeriod != null || _editingEventId != null;

  @override
  void didUpdateWidget(covariant PeriodTimelineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!TimeUtils.isSameDay(oldWidget.day, widget.day)) {
      _clearEditingState();
    }
  }

  @override
  void dispose() {
    _syncEditingFlag(false);
    _textController.dispose();
    _notesController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _syncEditingFlag(bool active) {
    if (!mounted) return;
    Future<void>.microtask(() {
      if (mounted) {
        ref.read(axisInlineEditingProvider.notifier).state = active;
      }
    });
  }

  void _clearEditingState() {
    _editingPeriod = null;
    _editingEmptyIndex = 0;
    _editingEventId = null;
    _pickedTimeOfDay = null;
    _pickedDurationMinutes = ref.read(settingsProvider).defaultDurationMinutes;
    _textController.clear();
    _notesController.clear();
    _syncEditingFlag(false);
  }

  void _startEditNew(DayPeriod period, int emptyIndex) {
    setState(() {
      _editingEventId = null;
      _editingPeriod = period;
      _editingEmptyIndex = emptyIndex;
      _pickedTimeOfDay = null;
      _pickedDurationMinutes =
          ref.read(settingsProvider).defaultDurationMinutes;
      _textController.clear();
      _notesController.clear();
    });
    _syncEditingFlag(true);
    _requestFocus();
  }

  void _startEditExisting(Event event) {
    final untimed = ref.read(eventAxisProvider.notifier).isUntimed(event.id);
    setState(() {
      _editingPeriod = DayPeriod.fromTime(event.startTime);
      _editingEventId = event.id;
      _pickedTimeOfDay = untimed
          ? null
          : TimeOfDay(
              hour: event.startTime.hour,
              minute: event.startTime.minute,
            );
      _pickedDurationMinutes = event.duration.inMinutes;
      _textController.text = event.title;
      _textController.selection = TextSelection.collapsed(
        offset: _textController.text.length,
      );
      _notesController.text = event.notes ?? '';
    });
    _syncEditingFlag(true);
    _requestFocus();
  }

  void _requestFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  Future<void> _pickCustomTime() async {
    final period = _editingPeriod ?? DayPeriod.morning;
    final initial =
        _pickedTimeOfDay ?? TimeOfDay(hour: period.defaultHour, minute: 0);
    final chosen = await showTimePicker(context: context, initialTime: initial);
    if (chosen != null && mounted) {
      setState(() => _pickedTimeOfDay = chosen);
      _requestFocus();
    }
  }

  Future<void> _commitEditor({required bool continueNext}) async {
    final period = _editingPeriod;
    if (period == null) return;

    final rawText = _textController.text.trim();
    final rawNotes = _notesController.text.trim();
    final notesValue = rawNotes.isEmpty ? null : rawNotes;
    final existingId = _editingEventId;
    final repo = ref.read(eventRepositoryProvider);
    final axis = ref.read(eventAxisProvider.notifier);
    final settings = ref.read(settingsProvider);

    if (existingId != null) {
      final target = widget.events
          .where((e) => e.id == existingId)
          .firstOrNull;
      if (target != null) {
        if (rawText.isEmpty) {
          await _deleteEvent(target);
        } else {
          final hasManualTime = _pickedTimeOfDay != null;
          final range = hasManualTime
              ? clampSameDayRange(
                  widget.day,
                  _pickedTimeOfDay!.hour,
                  _pickedTimeOfDay!.minute,
                  _pickedDurationMinutes,
                )
              : clampSameDayRange(
                  widget.day,
                  target.startTime.hour,
                  target.startTime.minute,
                  _pickedDurationMinutes,
                );
          final updated = Event(
            id: target.id,
            title: rawText,
            startTime: range.start,
            endTime: range.end,
            color: target.color,
            location: target.location,
            notes: notesValue,
            isAllDay: target.isAllDay,
            calendarId: target.calendarId,
            createdAt: target.createdAt,
            updatedAt: DateTime.now(),
          );
          await repo.updateEvent(updated);
          axis.setEventUntimed(target.id, !hasManualTime);
        }
      }
      if (!mounted) return;
      if (continueNext) {
        setState(() {
          _editingEventId = null;
          _editingEmptyIndex = 0;
          _pickedTimeOfDay = null;
          _pickedDurationMinutes = settings.defaultDurationMinutes;
          _textController.clear();
          _notesController.clear();
        });
        _requestFocus();
      } else {
        setState(_clearEditingState);
      }
      return;
    }

    if (rawText.isNotEmpty) {
      final periodCount = widget.events
          .where((e) => DayPeriod.fromTime(e.startTime) == period)
          .length;
      final hasManualTime = _pickedTimeOfDay != null;
      final range = hasManualTime
          ? clampSameDayRange(
              widget.day,
              _pickedTimeOfDay!.hour,
              _pickedTimeOfDay!.minute,
              _pickedDurationMinutes,
            )
          : EventAxisNotifier.buildPeriodEventRange(
              widget.day,
              period,
              _pickedDurationMinutes,
              existingCountInPeriod: periodCount,
            );
      final created = Event.create(
        title: rawText,
        startTime: range.start,
        endTime: range.end,
        color: settings.defaultEventColor,
        notes: notesValue,
      );
      await repo.createEvent(created);
      axis.setEventUntimed(created.id, !hasManualTime);
    }

    if (!mounted) return;
    if (continueNext && rawText.isNotEmpty) {
      setState(() {
        _pickedTimeOfDay = null;
        _pickedDurationMinutes = settings.defaultDurationMinutes;
        _textController.clear();
        _notesController.clear();
      });
      _requestFocus();
    } else {
      setState(_clearEditingState);
    }
  }

  Future<void> _deleteEvent(Event event) async {
    final repo = ref.read(eventRepositoryProvider);
    final axis = ref.read(eventAxisProvider.notifier);
    final undo = ref.read(undoStackProvider.notifier);
    final bus = ref.read(uiEventBusProvider);

    await repo.deleteEvent(event.id);
    axis.unbindEvent(widget.day, event.id);
    undo.push(UndoAction(before: event));
    bus.emit(ShowSnackEvent(message: '已删除「${event.title}」', canUndo: true));
    if (mounted) {
      setState(_clearEditingState);
    }
  }

  @override
  Widget build(BuildContext context) {
    final axisState = ref.watch(eventAxisProvider);
    final tokens = context.timelineTokens;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final minTarget = UiScale.minTouchTargetOf(context);
    final isToday = TimeUtils.isSameDay(widget.day, widget.now);
    final currentPeriod = DayPeriod.fromTime(widget.now);

    final doneCount = widget.events
        .where((e) => axisState.doneEventIds.contains(e.id))
        .length;
    final grouped = <DayPeriod, List<Event>>{
      for (final p in DayPeriod.values) p: <Event>[],
    };
    for (final event in widget.events) {
      grouped[DayPeriod.fromTime(event.startTime)]!.add(event);
    }

    return Stack(
      children: <Widget>[
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () {
            if (_isEditing) unawaited(_commitEditor(continueNext: false));
          },
          child: ListView(
            key: const Key('periodTimelineList'),
            padding: EdgeInsets.fromLTRB(
              0,
              AppConstants.sm,
              0,
              _isEditing ? 210 : AppConstants.xl * 3,
            ),
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppConstants.lg,
                  AppConstants.xs,
                  AppConstants.lg,
                  AppConstants.sm,
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppConstants.sm,
                  runSpacing: AppConstants.xs,
                  children: <Widget>[
                    Text(
                      '${TimeUtils.monthDay(widget.day)} · ${widget.events.length} 件事',
                      style: textTheme.labelMedium?.copyWith(
                        color: tokens.axisLabel,
                        fontFeatures: AppTextStyles.tabularFigures,
                      ),
                    ),
                    Text(
                      '已完成 $doneCount',
                      style: textTheme.labelMedium?.copyWith(
                        color: tokens.axisLabel,
                        fontFeatures: AppTextStyles.tabularFigures,
                      ),
                    ),
                  ],
                ),
              ),
              for (final period in DayPeriod.values)
                _buildPeriodSection(
                  context: context,
                  period: period,
                  items: grouped[period]!,
                  isCurrentPeriod: isToday && currentPeriod == period,
                  doneIds: axisState.doneEventIds,
                  untimedIds: axisState.untimedEventIds,
                  minTarget: minTarget,
                  tokens: tokens,
                  scheme: scheme,
                ),
            ],
          ),
        ),
        if (_isEditing)
          _PeriodInlineBar(
            period: _editingPeriod!,
            pickedTimeOfDay: _pickedTimeOfDay,
            pickedDurationMinutes: _pickedDurationMinutes,
            notesController: _notesController,
            minTarget: minTarget,
            onPickTimeOfDay: (tod) {
              setState(() => _pickedTimeOfDay = tod);
              _requestFocus();
            },
            onCustomTime: _pickCustomTime,
            onPickDuration: (mins) {
              setState(() => _pickedDurationMinutes = mins);
              _requestFocus();
            },
            onDone: () => unawaited(_commitEditor(continueNext: false)),
          ),
      ],
    );
  }

  Widget _buildPeriodSection({
    required BuildContext context,
    required DayPeriod period,
    required List<Event> items,
    required bool isCurrentPeriod,
    required Set<String> doneIds,
    required Set<String> untimedIds,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
  }) {
    final blockHeight = math.max(56.0, minTarget);
    final emptyHeight = math.max(48.0, minTarget);

    return Padding(
      padding: const EdgeInsets.only(top: AppConstants.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppConstants.timeAxisWidth,
              AppConstants.xs,
              AppConstants.lg,
              AppConstants.xs,
            ),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 2,
              children: <Widget>[
                Text(
                  period.label,
                  style: AppTextStyles.blockTitle.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
                if (isCurrentPeriod)
                  Container(
                    key: Key('periodNowDot-${period.id}'),
                    width: AppConstants.todayDotSize,
                    height: AppConstants.todayDotSize,
                    decoration: BoxDecoration(
                      color: tokens.nowLine,
                      shape: BoxShape.circle,
                    ),
                  ),
                Text(
                  period.rangeLabel,
                  style: AppTextStyles.axisTick.copyWith(
                    color: tokens.axisLabel,
                  ),
                ),
              ],
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: tokens.halfHourLine, width: 1),
              ),
            ),
            child: Column(
              children: <Widget>[
                for (final event in items)
                  _editingEventId == event.id
                      ? _buildEditingRow(
                          key: ValueKey<String>('periodEdit-${event.id}'),
                          timeLabel: _pickedTimeOfDay != null
                              ? _formatTod(_pickedTimeOfDay!)
                              : '',
                          rowHeight: blockHeight,
                          minTarget: minTarget,
                          tokens: tokens,
                          scheme: scheme,
                          onDelete: () => unawaited(_deleteEvent(event)),
                        )
                      : _buildUnifiedBlockRow(
                          event: event,
                          done: doneIds.contains(event.id),
                          untimed: untimedIds.contains(event.id),
                          blockHeight: blockHeight,
                          minTarget: minTarget,
                          tokens: tokens,
                          scheme: scheme,
                        ),
                for (int k = 0; k < _emptyRowCount; k++)
                  (_editingEventId == null &&
                          _editingPeriod == period &&
                          _editingEmptyIndex == k)
                      ? _buildEditingRow(
                          key: ValueKey<String>('periodNew-${period.id}-$k'),
                          timeLabel: _pickedTimeOfDay != null
                              ? _formatTod(_pickedTimeOfDay!)
                              : '',
                          rowHeight: emptyHeight,
                          minTarget: minTarget,
                          tokens: tokens,
                          scheme: scheme,
                        )
                      : _buildEmptyRow(
                          period: period,
                          emptyIndex: k,
                          rowHeight: emptyHeight,
                          tokens: tokens,
                        ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _formatTod(TimeOfDay tod) =>
      '${tod.hour.toString().padLeft(2, '0')}:${tod.minute.toString().padLeft(2, '0')}';

  Widget _buildUnifiedBlockRow({
    required Event event,
    required bool done,
    required bool untimed,
    required double blockHeight,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
  }) {
    final dark = context.isDark;
    final base = Color(event.color);
    final fill = EventBlockStyle.fill(base, dark: dark);
    final ring = EventBlockStyle.ring(base, dark: dark);
    final stripe = EventBlockStyle.stripe(base, dark: dark);
    final titleColor = EventBlockStyle.titleColor(base, dark: dark);
    final metaColor = EventBlockStyle.metaColor(base, dark: dark);
    final duration = AppMotion.resolve(context, AppMotion.fast);
    final notesText = event.notes?.trim() ?? '';

    return Dismissible(
      key: ValueKey<String>('periodSwipe-${event.id}'),
      direction: DismissDirection.startToEnd,
      dismissThresholds: const <DismissDirection, double>{
        DismissDirection.startToEnd: 0.25,
      },
      background: Container(
        margin: const EdgeInsets.fromLTRB(
          AppConstants.timeAxisWidth,
          3,
          AppConstants.md,
          3,
        ),
        padding: const EdgeInsets.symmetric(horizontal: AppConstants.lg),
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(AppRadius.event),
        ),
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              done ? Icons.undo_rounded : Icons.check_circle_rounded,
              size: 18,
              color: scheme.onPrimaryContainer,
            ),
            const SizedBox(width: AppConstants.sm),
            Text(
              done ? '取消完成' : '完成',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ],
        ),
      ),
      confirmDismiss: (_) async {
        unawaited(HapticFeedback.lightImpact());
        ref.read(eventAxisProvider.notifier).toggleEventDone(event.id);
        return false;
      },
      child: Padding(
        padding: const EdgeInsets.only(top: 3, bottom: 3, right: AppConstants.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            SizedBox(
              width: AppConstants.timeAxisWidth,
              child: Padding(
                padding: const EdgeInsets.only(right: 9),
                child: Text(
                  untimed ? '' : TimeUtils.hhmm(event.startTime),
                  textAlign: TextAlign.right,
                  style: AppTextStyles.axisTick.copyWith(
                    color: tokens.axisLabel,
                  ),
                ),
              ),
            ),
            Expanded(
              child: Opacity(
                opacity: done ? (dark ? 0.85 : 0.72) : 1.0,
                child: InkWell(
                  key: ValueKey<String>('periodItem-${event.id}'),
                  borderRadius: BorderRadius.circular(AppRadius.event),
                  onTap: () => _startEditExisting(event),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: fill,
                      borderRadius: BorderRadius.circular(AppRadius.event),
                      boxShadow: <BoxShadow>[
                        if (ring != null)
                          BoxShadow(
                            color: ring,
                            spreadRadius: AppConstants.blockRingWidth,
                          ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.event),
                      child: Stack(
                        children: <Widget>[
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            width: AppConstants.blockStripeWidth,
                            child: ColoredBox(color: stripe),
                          ),
                          ConstrainedBox(
                            constraints: BoxConstraints(minHeight: blockHeight),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(4, 6, 10, 6),
                              child: Row(
                                children: <Widget>[
                                  IconButton(
                                    key: ValueKey<String>(
                                      'periodCheck-${event.id}',
                                    ),
                                    tooltip: done ? '标记为未完成' : '标记为已完成',
                                    style: IconButton.styleFrom(
                                      minimumSize: Size(minTarget, minTarget),
                                      padding: EdgeInsets.zero,
                                    ),
                                    onPressed: () => ref
                                        .read(eventAxisProvider.notifier)
                                        .toggleEventDone(event.id),
                                    icon: AnimatedContainer(
                                      duration: duration,
                                      curve: AppMotion.emphasized,
                                      width: 18,
                                      height: 18,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: done
                                            ? (dark
                                                  ? Colors.white.withValues(
                                                      alpha: 0.28,
                                                    )
                                                  : scheme.primary)
                                            : Colors.transparent,
                                        border: Border.all(
                                          color: done
                                              ? (dark
                                                    ? Colors.white
                                                    : scheme.primary)
                                              : titleColor.withValues(
                                                  alpha: 0.55,
                                                ),
                                          width: 1.5,
                                        ),
                                      ),
                                      child: done
                                          ? const Icon(
                                              Icons.check_rounded,
                                              size: 12,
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
                                          event.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyles.blockTitle
                                              .copyWith(
                                                color: titleColor,
                                                decoration: done
                                                    ? TextDecoration.lineThrough
                                                    : null,
                                              ),
                                        ),
                                        if (notesText.isNotEmpty) ...<Widget>[
                                          const SizedBox(height: 2),
                                          Row(
                                            children: <Widget>[
                                              Icon(
                                                Icons.notes_rounded,
                                                size: 12,
                                                color: metaColor,
                                              ),
                                              const SizedBox(width: 4),
                                              Expanded(
                                                child: Text(
                                                  notesText,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: AppTextStyles.blockMeta
                                                      .copyWith(
                                                        color: metaColor,
                                                      ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    TimeUtils.durationLabel(event.duration),
                                    style: AppTextStyles.axisTick.copyWith(
                                      color: metaColor,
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
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyRow({
    required DayPeriod period,
    required int emptyIndex,
    required double rowHeight,
    required TimelineTokens tokens,
  }) {
    return InkWell(
      key: ValueKey<String>('periodEmpty-${period.id}-$emptyIndex'),
      onTap: () => _startEditNew(period, emptyIndex),
      child: Container(
        constraints: BoxConstraints(minHeight: rowHeight),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: tokens.halfHourLine, width: 1),
          ),
        ),
        child: Row(
          children: <Widget>[
            const SizedBox(width: AppConstants.timeAxisWidth),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: AppConstants.md),
                child: Text(
                  emptyIndex == 0 ? '点击写下${period.label}安排…' : '',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: tokens.fadedText,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditingRow({
    required Key key,
    required String timeLabel,
    required double rowHeight,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    VoidCallback? onDelete,
  }) {
    return Container(
      key: key,
      constraints: BoxConstraints(minHeight: rowHeight),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.45),
        border: Border(
          top: BorderSide(color: tokens.halfHourLine, width: 1),
          left: BorderSide(color: scheme.primary, width: 2),
        ),
      ),
      padding: const EdgeInsets.only(right: AppConstants.sm),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: AppConstants.timeAxisWidth - 2,
            child: Padding(
              padding: const EdgeInsets.only(right: 9),
              child: Text(
                timeLabel,
                textAlign: TextAlign.right,
                style: AppTextStyles.axisTick.copyWith(color: scheme.primary),
              ),
            ),
          ),
          Expanded(
            child: TextField(
              key: const Key('periodInlineInput'),
              controller: _textController,
              focusNode: _focusNode,
              textInputAction: TextInputAction.done,
              style: Theme.of(context).textTheme.bodyMedium,
              decoration: const InputDecoration(
                hintText: '写下安排…',
                filled: false,
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: AppConstants.sm,
                  vertical: 10,
                ),
              ),
              onSubmitted: (_) => unawaited(_commitEditor(continueNext: true)),
            ),
          ),
          if (onDelete != null)
            TextButton(
              key: const Key('periodDeleteBtn'),
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
                foregroundColor: scheme.error,
              ),
              onPressed: onDelete,
              child: const Text('删除'),
            ),
        ],
      ),
    );
  }
}

class _PeriodInlineBar extends StatelessWidget {
  const _PeriodInlineBar({
    required this.period,
    required this.pickedTimeOfDay,
    required this.pickedDurationMinutes,
    required this.notesController,
    required this.minTarget,
    required this.onPickTimeOfDay,
    required this.onCustomTime,
    required this.onPickDuration,
    required this.onDone,
  });

  final DayPeriod period;
  final TimeOfDay? pickedTimeOfDay;
  final int pickedDurationMinutes;
  final TextEditingController notesController;
  final double minTarget;
  final ValueChanged<TimeOfDay?> onPickTimeOfDay;
  final VoidCallback onCustomTime;
  final ValueChanged<int> onPickDuration;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shadows = context.dragShadows;
    final isCustomTime =
        pickedTimeOfDay != null &&
        !(pickedTimeOfDay!.minute == 0 &&
            period.quickHours.contains(pickedTimeOfDay!.hour));

    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.md,
          0,
          AppConstants.md,
          AppConstants.inlineBarGap,
        ),
        child: AppSurfaceCard(
          color: scheme.surfaceContainerLowest,
          borderRadius: AppRadius.input,
          boxShadow: shadows.input,
          padding: const EdgeInsets.symmetric(
            horizontal: AppConstants.sm,
            vertical: AppConstants.xs,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // 行 1：时刻（默认不设时间）
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    _SelectChip(
                      chipKey: const Key('periodTimeNone'),
                      label: '不设时间',
                      selected: pickedTimeOfDay == null,
                      onTap: () => onPickTimeOfDay(null),
                    ),
                    const SizedBox(width: 6),
                    for (final h in period.quickHours) ...<Widget>[
                      _SelectChip(
                        chipKey: ValueKey<String>('periodTime-$h'),
                        label: '${h.toString().padLeft(2, '0')}:00',
                        selected:
                            pickedTimeOfDay?.hour == h &&
                            pickedTimeOfDay?.minute == 0,
                        onTap: () => onPickTimeOfDay(TimeOfDay(hour: h, minute: 0)),
                      ),
                      const SizedBox(width: 6),
                    ],
                    _SelectChip(
                      chipKey: const Key('periodTimeCustom'),
                      label: isCustomTime
                          ? '${pickedTimeOfDay!.hour.toString().padLeft(2, '0')}:${pickedTimeOfDay!.minute.toString().padLeft(2, '0')}'
                          : '自选时刻',
                      selected: isCustomTime,
                      onTap: onCustomTime,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              // 行 2：时间长短
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    for (final mins
                        in EventAxisState.periodDurationOptions) ...<Widget>[
                      _SelectChip(
                        chipKey: ValueKey<String>('periodDur-$mins'),
                        label: TimeUtils.durationLabel(Duration(minutes: mins)),
                        selected: pickedDurationMinutes == mins,
                        onTap: () => onPickDuration(mins),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 4),
              // 行 3：备注 + 完成
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const Key('periodNotesInput'),
                      controller: notesController,
                      maxLines: 1,
                      textInputAction: TextInputAction.done,
                      style: Theme.of(context).textTheme.labelMedium,
                      decoration: InputDecoration(
                        hintText: '添加备注…',
                        prefixIcon: Icon(
                          Icons.notes_rounded,
                          size: 16,
                          color: context.timelineTokens.axisLabel,
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                      ),
                      onSubmitted: (_) => onDone(),
                    ),
                  ),
                  const SizedBox(width: AppConstants.sm),
                  TextButton(
                    key: const Key('periodInlineDone'),
                    style: TextButton.styleFrom(
                      minimumSize: Size(minTarget, minTarget),
                      backgroundColor: scheme.primaryContainer,
                      foregroundColor: scheme.onPrimaryContainer,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppConstants.md,
                      ),
                    ),
                    onPressed: onDone,
                    child: const Text('完成'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectChip extends StatelessWidget {
  const _SelectChip({
    this.chipKey,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Key? chipKey;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ChoiceChip(
      key: chipKey,
      label: Text(
        label,
        style: AppTextStyles.axisTick.copyWith(
          color: selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
        ),
      ),
      selected: selected,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
    );
  }
}
