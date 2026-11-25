import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide DayPeriod;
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

/// 视图二：「时段」纸面横线格视图，按上午/下午/晚上分组呈现并直接读写 `EventRepository`。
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
  final _focusNode = FocusNode();

  DayPeriod? _editingPeriod;
  int _editingEmptyIndex = 0;
  String? _editingEventId;
  int? _pickedHour;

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
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _clearEditingState() {
    _editingPeriod = null;
    _editingEmptyIndex = 0;
    _editingEventId = null;
    _pickedHour = null;
    _textController.clear();
  }

  void _startEditNew(DayPeriod period, int emptyIndex) {
    setState(() {
      _editingEventId = null;
      _editingPeriod = period;
      _editingEmptyIndex = emptyIndex;
      _pickedHour = null;
      _textController.clear();
    });
    _requestFocus();
  }

  void _startEditExisting(Event event) {
    setState(() {
      _editingPeriod = DayPeriod.fromTime(event.startTime);
      _editingEventId = event.id;
      _pickedHour = event.startTime.hour;
      _textController.text = event.title;
      _textController.selection = TextSelection.collapsed(
        offset: _textController.text.length,
      );
    });
    _requestFocus();
  }

  void _requestFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  Future<void> _commitEditor({required bool continueNext}) async {
    final period = _editingPeriod;
    if (period == null) return;

    final rawText = _textController.text.trim();
    final existingId = _editingEventId;
    final repo = ref.read(eventRepositoryProvider);
    final settings = ref.read(settingsProvider);

    if (existingId != null) {
      final target = widget.events
          .where((e) => e.id == existingId)
          .firstOrNull;
      if (target != null) {
        if (rawText.isEmpty) {
          await _deleteEvent(target);
        } else {
          final newRange = _pickedHour != null && _pickedHour != target.startTime.hour
              ? clampSameDayRange(
                  widget.day,
                  _pickedHour!,
                  0,
                  target.duration.inMinutes,
                )
              : null;
          final updated = target.copyWith(
            title: rawText,
            startTime: newRange?.start,
            endTime: newRange?.end,
          );
          if (updated != target) {
            await repo.updateEvent(updated);
          }
        }
      }
      if (!mounted) return;
      if (continueNext) {
        setState(() {
          _editingEventId = null;
          _editingEmptyIndex = 0;
          _pickedHour = null;
          _textController.clear();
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
      final range = EventAxisNotifier.buildPeriodEventRange(
        widget.day,
        period,
        settings.defaultDurationMinutes,
        hour: _pickedHour,
        minute: _pickedHour != null ? 0 : null,
        existingCountInPeriod: periodCount,
      );
      final created = Event.create(
        title: rawText,
        startTime: range.start,
        endTime: range.end,
        color: settings.defaultEventColor,
      );
      await repo.createEvent(created);
    }

    if (!mounted) return;
    if (continueNext && rawText.isNotEmpty) {
      setState(() {
        _pickedHour = null;
        _textController.clear();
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
              _isEditing ? 160 : AppConstants.xl * 2,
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
            pickedHour: _pickedHour,
            minTarget: minTarget,
            onPickHour: (hour) => setState(() => _pickedHour = hour),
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
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
  }) {
    final rowHeight = math.max(48.0, minTarget);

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
                          timeLabel: _pickedHour != null
                              ? '${_pickedHour.toString().padLeft(2, '0')}:00'
                              : TimeUtils.hhmm(event.startTime),
                          rowHeight: rowHeight,
                          minTarget: minTarget,
                          tokens: tokens,
                          scheme: scheme,
                          onDelete: () => unawaited(_deleteEvent(event)),
                        )
                      : _buildItemRow(
                          event: event,
                          done: doneIds.contains(event.id),
                          rowHeight: rowHeight,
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
                          timeLabel: _pickedHour != null
                              ? '${_pickedHour.toString().padLeft(2, '0')}:00'
                              : '',
                          rowHeight: rowHeight,
                          minTarget: minTarget,
                          tokens: tokens,
                          scheme: scheme,
                        )
                      : _buildEmptyRow(
                          period: period,
                          emptyIndex: k,
                          rowHeight: rowHeight,
                          tokens: tokens,
                        ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildItemRow({
    required Event event,
    required bool done,
    required double rowHeight,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
  }) {
    final duration = AppMotion.resolve(context, AppMotion.fast);

    return InkWell(
      key: ValueKey<String>('periodItem-${event.id}'),
      onTap: () => _startEditExisting(event),
      child: Container(
        constraints: BoxConstraints(minHeight: rowHeight),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: tokens.halfHourLine, width: 1),
          ),
        ),
        padding: const EdgeInsets.only(right: AppConstants.md),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: AppConstants.timeAxisWidth,
              child: Padding(
                padding: const EdgeInsets.only(right: 9),
                child: Text(
                  TimeUtils.hhmm(event.startTime),
                  textAlign: TextAlign.right,
                  style: AppTextStyles.axisTick.copyWith(
                    color: tokens.axisLabel,
                  ),
                ),
              ),
            ),
            IconButton(
              key: ValueKey<String>('periodCheck-${event.id}'),
              tooltip: done ? '标记为未完成' : '标记为已完成',
              style: IconButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
                padding: EdgeInsets.zero,
              ),
              onPressed: () =>
                  ref.read(eventAxisProvider.notifier).toggleEventDone(event.id),
              icon: AnimatedContainer(
                duration: duration,
                curve: AppMotion.emphasized,
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? scheme.primary : Colors.transparent,
                  border: Border.all(
                    color: done ? scheme.primary : tokens.fadedText,
                    width: 1.5,
                  ),
                ),
                child: done
                    ? Icon(
                        Icons.check_rounded,
                        size: 12,
                        color: scheme.onPrimary,
                      )
                    : null,
              ),
            ),
            Expanded(
              child: Text(
                event.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: done ? tokens.axisLabel : scheme.onSurface,
                  decoration: done ? TextDecoration.lineThrough : null,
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
    required this.pickedHour,
    required this.minTarget,
    required this.onPickHour,
    required this.onDone,
  });

  final DayPeriod period;
  final int? pickedHour;
  final double minTarget;
  final ValueChanged<int?> onPickHour;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shadows = context.dragShadows;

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
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    _TimeChip(
                      label: '默认',
                      selected: pickedHour == null,
                      onTap: () => onPickHour(null),
                    ),
                    const SizedBox(width: 6),
                    for (final h in period.quickHours) ...<Widget>[
                      _TimeChip(
                        label: '${h.toString().padLeft(2, '0')}:00',
                        selected: pickedHour == h,
                        onTap: () => onPickHour(h),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppConstants.xs),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Flexible(
                    child: Text(
                      '可选挂载左侧时刻 · 回车连写下一行',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: context.timelineTokens.axisLabel,
                      ),
                    ),
                  ),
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

class _TimeChip extends StatelessWidget {
  const _TimeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ChoiceChip(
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
