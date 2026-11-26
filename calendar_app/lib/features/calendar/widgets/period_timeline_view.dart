import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import 'event_block.dart';
import 'inline_input_card.dart';

/// 视图二：「时段」轴视图
/// - 新建任务默认无时间、无时长（仅显式设置时才在卡片两侧展示），创建后为统一高度的日程块；
/// - 使用 `flutter_slidable` 仅对右侧卡片启用右滑完成/恢复，左侧时刻保持固定不动；
/// - 软键盘上方编辑条提供可选时刻、`±1 / ±5 / ±20` 分钟时长步进器与备注输入。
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
  static const int _emptyRowCount = 1;
  static const double _cardRadius = AppConstants.blockRadius;

  final _textController = TextEditingController();
  final _focusNode = FocusNode();
  final _activeQuickAddKey = GlobalKey();

  String? _editingSlotId;
  int _editingEmptyIndex = 0;
  String? _editingEventId;

  bool get _isEditing => _editingSlotId != null || _editingEventId != null;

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
    _editingSlotId = null;
    _editingEmptyIndex = 0;
    _editingEventId = null;
    _textController.clear();
    _syncEditingFlag(false);
  }

  void _startEditNew(PeriodSlot slot, int emptyIndex) {
    setState(() {
      _editingEventId = null;
      _editingSlotId = slot.id;
      _editingEmptyIndex = emptyIndex;
      _textController.clear();
    });
    _syncEditingFlag(true);
    _requestFocus(ensureVisible: true);
  }

  void _startEditExisting(Event event) {
    final slots = ref.read(eventAxisProvider).activePeriodSlots;
    final matched = EventAxisNotifier.matchPeriodSlot(event.startTime, slots);
    setState(() {
      _editingSlotId = matched.id;
      _editingEventId = event.id;
      _textController.text = event.title;
      _textController.selection = TextSelection.collapsed(
        offset: _textController.text.length,
      );
    });
    _syncEditingFlag(true);
    _requestFocus();
  }

  void _requestFocus({bool ensureVisible = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      if (ensureVisible) {
        final scrollDuration = AppMotion.resolve(context, AppMotion.medium);
        Future<void>.delayed(const Duration(milliseconds: 120), () {
          final ctx = _activeQuickAddKey.currentContext;
          if (mounted && ctx != null && ctx.mounted) {
            unawaited(
              Scrollable.ensureVisible(
                ctx,
                duration: scrollDuration,
                curve: AppMotion.emphasized,
                alignment: 0.42,
              ),
            );
          }
        });
      }
    });
  }

  Future<void> _commitEditor({required bool continueNext}) async {
    final slotId = _editingSlotId;
    if (slotId == null) return;

    final rawText = _textController.text.trim();
    final existingId = _editingEventId;
    final repo = ref.read(eventRepositoryProvider);
    final settings = ref.read(settingsProvider);
    final axisState = ref.read(eventAxisProvider);
    final slots = axisState.activePeriodSlots;
    final slot =
        slots.where((s) => s.id == slotId).firstOrNull ??
        EventAxisState.defaultPeriodSlots.first;

    if (existingId != null) {
      final target = widget.events
          .where((e) => e.id == existingId)
          .firstOrNull;
      if (target != null) {
        if (rawText.isEmpty) {
          await _deleteEvent(target);
        } else if (rawText != target.title) {
          final updated = target.copyWith(
            title: rawText,
            updatedAt: DateTime.now(),
          );
          await repo.updateEvent(updated);
        }
      }
      if (!mounted) return;
      if (continueNext) {
        setState(() {
          _editingEventId = null;
          _editingEmptyIndex = 0;
          _textController.clear();
        });
        _requestFocus();
      } else {
        setState(_clearEditingState);
      }
      return;
    }

    if (rawText.isNotEmpty) {
      final slotCount = widget.events
          .where(
            (e) =>
                EventAxisNotifier.matchPeriodSlot(e.startTime, slots).id ==
                slot.id,
          )
          .length;
      final range = EventAxisNotifier.buildSlotEventRange(
        widget.day,
        slot,
        settings.defaultDurationMinutes,
        existingCountInSlot: slotCount,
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
    final activeSlotId = ref.watch(activePeriodSlotIdProvider);
    final tokens = context.timelineTokens;
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);
    final isToday = TimeUtils.isSameDay(widget.day, widget.now);
    final allSlots = axisState.activePeriodSlots;
    final currentSlot = EventAxisNotifier.matchPeriodSlot(widget.now, allSlots);

    final focusedSlot = activeSlotId == null
        ? null
        : allSlots.where((s) => s.id == activeSlotId).firstOrNull;
    final visibleSlots =
        focusedSlot != null ? <PeriodSlot>[focusedSlot] : allSlots;
    final isSingleCategory = visibleSlots.length == 1;
    final singleSlot = isSingleCategory ? visibleSlots.first : null;

    final grouped = <String, List<Event>>{
      for (final slot in allSlots) slot.id: <Event>[],
    };
    for (final event in widget.events) {
      final matched = EventAxisNotifier.matchPeriodSlot(
        event.startTime,
        allSlots,
      );
      grouped[matched.id]?.add(event);
    }

    // 全局首个未完成事件，用于突出「下一步」推进指示
    String? firstActiveEventId;
    for (final slot in visibleSlots) {
      for (final ev in grouped[slot.id] ?? const <Event>[]) {
        if (!axisState.doneEventIds.contains(ev.id)) {
          firstActiveEventId = ev.id;
          break;
        }
      }
      if (firstActiveEventId != null) break;
    }

    final guideLineColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : const Color(0xFFD5DCE6);
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () {
        if (_isEditing) unawaited(_commitEditor(continueNext: false));
      },
      child: SlidableAutoCloseBehavior(
        child: CustomScrollView(
          key: const Key('periodTimelineList'),
          slivers: <Widget>[
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                0,
                AppConstants.xs,
                0,
                isSingleCategory ? 0 : AppConstants.xl * 3,
              ),
              sliver: SliverList.list(
                children: <Widget>[
                  for (int i = 0; i < visibleSlots.length; i++)
                    _buildPeriodSection(
                      context: context,
                      slot: visibleSlots[i],
                      isFirst: i == 0,
                      isLast: i == visibleSlots.length - 1,
                      borderlessQuickAdd: isSingleCategory,
                      items: grouped[visibleSlots[i].id] ?? const <Event>[],
                      firstActiveEventId: firstActiveEventId,
                      isCurrentPeriod:
                          isToday && currentSlot.id == visibleSlots[i].id,
                      axisState: axisState,
                      minTarget: minTarget,
                      tokens: tokens,
                      scheme: scheme,
                      guideLineColor: guideLineColor,
                      scaffoldBg: scaffoldBg,
                    ),
                ],
              ),
            ),
            if (singleSlot != null)
              SliverFillRemaining(
                hasScrollBody: false,
                fillOverscroll: true,
                child: GestureDetector(
                  key: const Key('periodSingleBlankHotzone'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (_isEditing) {
                      unawaited(_commitEditor(continueNext: false));
                    } else {
                      _startEditNew(singleSlot, 0);
                    }
                  },
                  child: const SizedBox(
                    width: double.infinity,
                    height: AppConstants.xl * 3,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPeriodSection({
    required BuildContext context,
    required PeriodSlot slot,
    required bool isFirst,
    required bool isLast,
    required bool borderlessQuickAdd,
    required List<Event> items,
    required String? firstActiveEventId,
    required bool isCurrentPeriod,
    required EventAxisState axisState,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
  }) {
    final cardHeight = math.max(52.0, minTarget + 4.0);
    final dark = context.isDark;
    final doneInSlot = items
        .where((e) => axisState.doneEventIds.contains(e.id))
        .length;
    final allSlotDone = items.isNotEmpty && doneInSlot == items.length;
    final dotColor = allSlotDone ? const Color(0xFF10B981) : Color(slot.colorArgb);
    const axisCenterX = AppConstants.timeAxisWidth / 2;
    final headerTopPad = isFirst ? 8.0 : 20.0;
    const headerHeight = 28.0;
    final dotCenterY = headerTopPad + headerHeight / 2;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 方案一（时间刻度节点 + 贯穿右侧 1dp 细线 + 右侧完成进度统计）
        Stack(
          children: <Widget>[
            Positioned(
              left: axisCenterX - 0.5,
              top: isFirst ? dotCenterY : 0,
              bottom: 0,
              width: 1,
              child: ColoredBox(color: guideLineColor),
            ),
            Padding(
              padding: EdgeInsets.only(top: headerTopPad, bottom: 4),
              child: SizedBox(
                height: headerHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    SizedBox(
                      width: AppConstants.timeAxisWidth,
                      child: Center(
                        child: Container(
                          key: isCurrentPeriod
                              ? Key('periodNowDot-${slot.id}')
                              : null,
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: dotColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: scaffoldBg, width: 1.5),
                            boxShadow: isCurrentPeriod
                                ? <BoxShadow>[
                                    BoxShadow(
                                      color: dotColor.withValues(
                                        alpha: dark ? 0.35 : 0.24,
                                      ),
                                      spreadRadius: 3,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (BuildContext context, BoxConstraints constraints) {
                          final bool hasCounter = items.isNotEmpty;
                          final double textScale = MediaQuery.textScalerOf(
                            context,
                          ).scale(1.0).clamp(1.0, 2.0);
                          final double reservedRight = hasCounter
                              ? (36.0 + 34.0 * textScale)
                              : AppConstants.lg;
                          final double maxTitleWidth = math.max(
                            0.0,
                            constraints.maxWidth - reservedRight,
                          );
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: <Widget>[
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: maxTitleWidth,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: <Widget>[
                                    Flexible(
                                      child: Text(
                                        slot.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyles.blockTitle
                                            .copyWith(
                                              fontWeight: FontWeight.w700,
                                              color: scheme.onSurface,
                                            ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      flex: 2,
                                      child: Text(
                                        slot.rangeLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyles.axisTick.copyWith(
                                          color: tokens.axisLabel,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (hasCounter) ...<Widget>[
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Container(
                                    height: 1,
                                    color: guideLineColor,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 10,
                                    right: AppConstants.lg,
                                  ),
                                  child: Text(
                                    '$doneInSlot/${items.length}',
                                    maxLines: 1,
                                    style: AppTextStyles.axisTick.copyWith(
                                      color: allSlotDone
                                          ? const Color(0xFF10B981)
                                          : tokens.axisLabel,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        for (final event in items)
          _editingEventId == event.id
              ? _buildEditingRow(
                  key: ValueKey<String>('periodEdit-${event.id}'),
                  timeLabel: axisState.explicitTimedEventIds.contains(event.id)
                      ? TimeUtils.hhmm(event.startTime)
                      : '',
                  rowHeight: cardHeight,
                  minTarget: minTarget,
                  tokens: tokens,
                  scheme: scheme,
                  guideLineColor: guideLineColor,
                  scaffoldBg: scaffoldBg,
                  onDelete: () => unawaited(_deleteEvent(event)),
                )
              : _buildUnifiedBlockRow(
                  event: event,
                  done: axisState.doneEventIds.contains(event.id),
                  isNextActive: event.id == firstActiveEventId,
                  hasExplicitTime: axisState.explicitTimedEventIds.contains(
                    event.id,
                  ),
                  explicitDurationMinutes:
                      axisState.explicitDurationMinutes[event.id],
                  blockHeight: cardHeight,
                  minTarget: minTarget,
                  tokens: tokens,
                  scheme: scheme,
                  guideLineColor: guideLineColor,
                  scaffoldBg: scaffoldBg,
                ),
        for (int k = 0; k < _emptyRowCount; k++)
          _buildQuickAddRow(
            slot: slot,
            emptyIndex: k,
            isActive:
                _editingEventId == null &&
                _editingSlotId == slot.id &&
                _editingEmptyIndex == k,
            borderlessIdle: borderlessQuickAdd,
            rowHeight: cardHeight,
            tokens: tokens,
            scheme: scheme,
            guideLineColor: guideLineColor,
            scaffoldBg: scaffoldBg,
            showBottomGuide: !(isLast && k == _emptyRowCount - 1),
          ),
      ],
    );
  }

  Widget _buildTrackSlot({
    Key? key,
    String? timeLabel,
    Color? timeColor,
    required TimelineTokens tokens,
    required Color guideLineColor,
    required Color scaffoldBg,
    bool showBottomGuide = true,
    double? halfLineStopHeight,
    required Widget child,
  }) {
    const axisCenterX = AppConstants.timeAxisWidth / 2;
    final hasTime = timeLabel != null && timeLabel.isNotEmpty;

    return Stack(
      key: key,
      children: <Widget>[
        Positioned(
          left: axisCenterX - 0.5,
          top: 0,
          bottom: showBottomGuide ? 0 : null,
          height: showBottomGuide ? null : (halfLineStopHeight ?? 32.0),
          width: 1,
          child: ColoredBox(color: guideLineColor),
        ),
        Padding(
          padding: const EdgeInsets.only(
            top: 3,
            bottom: 3,
            right: AppConstants.lg,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              SizedBox(
                width: AppConstants.timeAxisWidth,
                child: hasTime
                    ? Center(
                        child: Container(
                          color: scaffoldBg,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 3,
                            vertical: 2,
                          ),
                          child: Text(
                            timeLabel,
                            textAlign: TextAlign.center,
                            style: AppTextStyles.axisTick.copyWith(
                              color: timeColor ?? tokens.axisLabel,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              Expanded(child: child),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildUnifiedBlockRow({
    required Event event,
    required bool done,
    required bool isNextActive,
    required bool hasExplicitTime,
    required int? explicitDurationMinutes,
    required double blockHeight,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
  }) {
    final dark = context.isDark;
    final base = Color(event.color);
    final duration = AppMotion.resolve(context, AppMotion.fast);
    final notesText = event.notes?.trim() ?? '';

    final Color fill;
    final Color? ring;
    final Color stripe;
    final double stripeWidth;
    final Color titleColor;
    final Color metaColor;
    final List<BoxShadow>? cardShadow;
    final Color selectedAccent = EventBlockStyle.selectedBorder(
      base,
      dark: dark,
    );

    if (done) {
      fill = dark ? scheme.surfaceContainerLow : const Color(0xFFF1F5F9);
      ring = dark
          ? scheme.outlineVariant.withValues(alpha: 0.32)
          : const Color(0xFFE2E8F0);
      stripe = dark ? scheme.outlineVariant : const Color(0xFFCBD5E1);
      stripeWidth = AppConstants.blockStripeWidth;
      titleColor = dark
          ? scheme.onSurfaceVariant.withValues(alpha: 0.55)
          : const Color(0xFF94A3B8);
      metaColor = titleColor;
      cardShadow = null;
    } else {
      fill = EventBlockStyle.fill(base, dark: dark);
      ring = EventBlockStyle.ring(base, dark: dark);
      stripe = EventBlockStyle.stripe(base, dark: dark);
      stripeWidth = isNextActive ? 4.0 : AppConstants.blockStripeWidth;
      titleColor = EventBlockStyle.titleColor(base, dark: dark);
      metaColor = EventBlockStyle.metaColor(base, dark: dark);
      cardShadow = null;
    }

    final card = InkWell(
      key: ValueKey<String>('periodItem-${event.id}'),
      borderRadius: BorderRadius.circular(_cardRadius),
      onTap: () => _startEditExisting(event),
      child: Container(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(_cardRadius),
          boxShadow: cardShadow,
        ),
        foregroundDecoration: ring != null
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(_cardRadius),
                border: Border.all(
                  color: ring,
                  width: AppConstants.blockRingWidth,
                ),
              )
            : null,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(_cardRadius),
          child: Stack(
            children: <Widget>[
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: stripeWidth,
                child: ColoredBox(color: stripe),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: blockHeight),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
                  child: Row(
                    children: <Widget>[
                      IconButton(
                        key: ValueKey<String>('periodCheck-${event.id}'),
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
                          width: 19,
                          height: 19,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: done
                                ? (dark
                                      ? Colors.white.withValues(alpha: 0.22)
                                      : const Color(0xFFCBD5E1))
                                : (isNextActive && !dark
                                      ? Colors.white
                                      : Colors.transparent),
                            border: Border.all(
                              color: done
                                  ? Colors.transparent
                                  : (isNextActive
                                        ? scheme.primary
                                        : titleColor.withValues(alpha: 0.52)),
                              width: isNextActive ? 1.8 : 1.5,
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
                            Row(
                              children: <Widget>[
                                Flexible(
                                  child: Text(
                                    event.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.blockTitle.copyWith(
                                      color: titleColor,
                                      fontWeight: done
                                          ? FontWeight.w400
                                          : (isNextActive
                                                ? FontWeight.w600
                                                : FontWeight.w500),
                                      decoration: done
                                          ? TextDecoration.lineThrough
                                          : null,
                                      decorationColor: titleColor,
                                    ),
                                  ),
                                ),
                                if (isNextActive && !done) ...<Widget>[
                                  const SizedBox(width: 6),
                                  Container(
                                    key: Key('periodNextBadge-${event.id}'),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: selectedAccent,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      '下一步',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            fontSize: 10,
                                            height: 1.1,
                                            fontWeight: FontWeight.w600,
                                            color: dark
                                                ? const Color(0xFF111827)
                                                : Colors.white,
                                          ),
                                    ),
                                  ),
                                ],
                              ],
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
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.blockMeta.copyWith(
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
                      if (explicitDurationMinutes != null) ...<Widget>[
                        const SizedBox(width: 6),
                        Text(
                          TimeUtils.durationLabel(
                            Duration(minutes: explicitDurationMinutes),
                          ),
                          style: AppTextStyles.axisTick.copyWith(
                            color: metaColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return _buildTrackSlot(
      timeLabel: hasExplicitTime ? TimeUtils.hhmm(event.startTime) : '',
      tokens: tokens,
      guideLineColor: guideLineColor,
      scaffoldBg: scaffoldBg,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_cardRadius),
        child: Slidable(
          key: ValueKey<String>('periodSwipe-${event.id}'),
          groupTag: 'period_timeline_items',
          dragStartBehavior: DragStartBehavior.down,
          startActionPane: ActionPane(
            motion: const BehindMotion(),
            extentRatio: 0.25,
            dismissible: DismissiblePane(
              dismissThreshold: 0.48,
              closeOnCancel: true,
              confirmDismiss: () async {
                unawaited(HapticFeedback.lightImpact());
                ref
                    .read(eventAxisProvider.notifier)
                    .setEventDone(event.id, !done);
                return false;
              },
              onDismissed: () {},
            ),
            children: <Widget>[
              CustomSlidableAction(
                onPressed: (_) {
                  unawaited(HapticFeedback.lightImpact());
                  ref
                      .read(eventAxisProvider.notifier)
                      .setEventDone(event.id, !done);
                },
                backgroundColor: done
                    ? scheme.surfaceContainerHigh
                    : scheme.primaryContainer,
                foregroundColor: done
                    ? scheme.onSurfaceVariant
                    : scheme.onPrimaryContainer,
                borderRadius: BorderRadius.circular(_cardRadius),
                padding: EdgeInsets.zero,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        done
                            ? Icons.replay_rounded
                            : Icons.check_circle_rounded,
                        size: 18,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        done ? '恢复' : '完成',
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: done
                                  ? scheme.onSurfaceVariant
                                  : scheme.onPrimaryContainer,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          child: card,
        ),
      ),
    );
  }

  Widget _buildQuickAddRow({
    required PeriodSlot slot,
    required int emptyIndex,
    required bool isActive,
    bool borderlessIdle = false,
    required double rowHeight,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
    required bool showBottomGuide,
  }) {
    final dark = context.isDark;
    final animDuration = AppMotion.resolve(context, AppMotion.fast);
    final isBorderlessIdle = borderlessIdle && !isActive;
    final subtleHintColor = tokens.axisLabel.withValues(
      alpha: dark ? 0.68 : 0.65,
    );
    final dashColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : const Color(0xFFCBD5E1);
    final idleFill = dark
        ? scheme.surfaceContainerLowest.withValues(alpha: 0.45)
        : const Color(0xFFF8FAFC);
    final activeFill = dark ? scheme.surfaceContainerLowest : Colors.white;
    final textStyle = AppTextStyles.blockTitle.copyWith(
      color: tokens.blockTitle,
    );

    final innerContent = SizedBox(
      height: rowHeight,
      child: Padding(
        padding: isBorderlessIdle
            ? const EdgeInsets.fromLTRB(0, 0, 10, 0)
            : const EdgeInsets.fromLTRB(12, 0, 10, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            SizedBox(
              width: isBorderlessIdle ? 18 : 24,
              height: 24,
              child: Center(
                child: AnimatedSwitcher(
                  duration: animDuration,
                  switchInCurve: AppMotion.emphasized,
                  switchOutCurve: AppMotion.exit,
                  child: isActive
                      ? Container(
                          key: const ValueKey<String>('quickAddCircle'),
                          width: 19,
                          height: 19,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: scheme.primary,
                              width: 1.6,
                            ),
                          ),
                        )
                      : Icon(
                          Icons.add_rounded,
                          key: const ValueKey<String>('quickAddPlus'),
                          size: 18,
                          color: isBorderlessIdle
                              ? subtleHintColor
                              : tokens.axisLabel,
                        ),
                ),
              ),
            ),
            SizedBox(width: isBorderlessIdle ? 6 : 8),
            Expanded(
              child: isActive
                  ? TextField(
                      key: const Key('periodInlineInput'),
                      controller: _textController,
                      focusNode: _focusNode,
                      maxLines: 1,
                      minLines: 1,
                      textAlignVertical: TextAlignVertical.center,
                      textInputAction: TextInputAction.done,
                      cursorColor: scheme.primary,
                      style: textStyle,
                      decoration: InputDecoration(
                        hintText: '写下${slot.label}安排…',
                        hintStyle: textStyle.copyWith(
                          fontWeight: FontWeight.w400,
                          color: tokens.axisLabel,
                        ),
                        isDense: true,
                        filled: false,
                        contentPadding: EdgeInsets.zero,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                      ),
                      onSubmitted: (_) =>
                          unawaited(_commitEditor(continueNext: false)),
                    )
                  : Text(
                      isBorderlessIdle ? '添加动作…' : '点击写下${slot.label}安排…',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: isBorderlessIdle
                          ? textStyle.copyWith(
                              fontWeight: FontWeight.w400,
                              color: subtleHintColor,
                            )
                          : Theme.of(context).textTheme.labelMedium?.copyWith(
                              color: tokens.axisLabel,
                            ),
                    ),
            ),
            if (isActive) ...<Widget>[
              const SizedBox(width: 8),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _textController,
                builder: (context, value, _) {
                  final hasText = value.text.trim().isNotEmpty;
                  return Material(
                    color: hasText
                        ? scheme.primary
                        : scheme.primaryContainer.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(8),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const Key('periodQuickAddConfirmBtn'),
                      onTap: () =>
                          unawaited(_commitEditor(continueNext: false)),
                      child: Container(
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.center,
                        child: Text(
                          '添加',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: hasText
                                    ? scheme.onPrimary
                                    : scheme.onPrimaryContainer,
                              ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );

    final trackSlot = _buildTrackSlot(
      key: isActive
          ? _activeQuickAddKey
          : ValueKey<String>('periodQuickAdd-${slot.id}-$emptyIndex'),
      tokens: tokens,
      guideLineColor: guideLineColor,
      scaffoldBg: scaffoldBg,
      showBottomGuide: showBottomGuide,
      halfLineStopHeight: (rowHeight + 6) / 2,
      child: AnimatedContainer(
        duration: animDuration,
        curve: AppMotion.emphasized,
        height: rowHeight,
        decoration: BoxDecoration(
          color: isActive
              ? activeFill
              : (isBorderlessIdle ? Colors.transparent : idleFill),
          borderRadius: BorderRadius.circular(_cardRadius),
          border: isActive
              ? Border.all(color: scheme.primary, width: 2.0)
              : null,
          boxShadow: isActive
              ? <BoxShadow>[
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: dark ? 0.24 : 0.12),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: CustomPaint(
          painter: (isActive || isBorderlessIdle)
              ? null
              : _DashedRRectPainter(
                  color: dashColor,
                  radius: _cardRadius,
                  strokeWidth: 1.5,
                ),
          child: isActive
              ? innerContent
              : Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(_cardRadius),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey<String>('periodEmpty-${slot.id}-$emptyIndex'),
                    borderRadius: BorderRadius.circular(_cardRadius),
                    onTap: () => _startEditNew(slot, emptyIndex),
                    child: innerContent,
                  ),
                ),
        ),
      ),
    );

    if (isBorderlessIdle) {
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => _startEditNew(slot, emptyIndex),
        child: trackSlot,
      );
    }
    return trackSlot;
  }

  Widget _buildEditingRow({
    required Key key,
    required String timeLabel,
    required double rowHeight,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
    bool showBottomGuide = true,
    VoidCallback? onDelete,
  }) {
    final baseColor = Color(
      _editingEventId != null
          ? (widget.events
                    .where((e) => e.id == _editingEventId)
                    .firstOrNull
                    ?.color ??
                ref.read(settingsProvider).defaultEventColor)
          : ref.read(settingsProvider).defaultEventColor,
    );

    return _buildTrackSlot(
      key: key,
      timeLabel: timeLabel,
      timeColor: scheme.primary,
      tokens: tokens,
      guideLineColor: guideLineColor,
      scaffoldBg: scaffoldBg,
      showBottomGuide: showBottomGuide,
      halfLineStopHeight: (rowHeight + 6) / 2,
      child: InlineEventCardFrame(
        fieldKey: const Key('periodInlineInput'),
        baseColor: baseColor,
        controller: _textController,
        focusNode: _focusNode,
        hintText: '写下安排…',
        borderRadius: _cardRadius,
        expand: false,
        minHeight: rowHeight,
        contentPadding: const EdgeInsets.fromLTRB(4, 0, 10, 0),
        leading: SizedBox(
          width: minTarget,
          height: rowHeight,
          child: Center(
            child: Container(
              width: 19,
              height: 19,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: EventBlockStyle.selectedBorder(
                    baseColor,
                    dark: context.isDark,
                  ).withValues(alpha: 0.72),
                  width: 1.5,
                ),
              ),
            ),
          ),
        ),
        onSubmitted: (_) => unawaited(_commitEditor(continueNext: false)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (onDelete != null)
              TextButton(
                key: const Key('periodDeleteBtn'),
                style: TextButton.styleFrom(
                  minimumSize: Size(minTarget, rowHeight),
                  foregroundColor: scheme.error,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: onDelete,
                child: const Text('删除'),
              ),
            TextButton(
              key: const Key('periodInlineDone'),
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, rowHeight),
                foregroundColor: scheme.primary,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () => unawaited(_commitEditor(continueNext: false)),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 圆角虚线边框绘制器，用于明确表达「点击写下xx安排…」新建热区。
class _DashedRRectPainter extends CustomPainter {
  const _DashedRRectPainter({
    required this.color,
    required this.radius,
    this.strokeWidth = 1.5,
  });

  final Color color;
  final double radius;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    ).deflate(strokeWidth / 2);
    final path = Path()..addRRect(rrect);

    const dashWidth = 5.0;
    const dashGap = 4.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = math.min(distance + dashWidth, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dashWidth + dashGap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.strokeWidth != strokeWidth;
}
