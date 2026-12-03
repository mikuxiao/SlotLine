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
import '../../../data/models/item_meta_model.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/item_meta_provider.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import '../pages/item_editor_page.dart';
import 'batch_bottom_bar.dart';
import 'checkin_stats_sheet.dart';
import 'event_block.dart';
import 'item_meta_badges.dart';
import 'more_menu_panel.dart';
import 'node_category_deck.dart' show periodSlotIconAt;

/// 视图二：「清单」统一节点流（形态 A）：
/// - 时间段（带时间范围）与触发器（无时间段）共处同一根 `52dp` 引导细线自由混排；
/// - 同一节点内，凡带显式时刻的日程严格按时间升序排在前，无时刻日程排在后；
/// - 每个未折叠节点底部常驻与卡片等宽的虚线新建热区，零跳变原位录入；
/// - 显式时刻标签支持点击一键跳转定位到刻度轴对应位置。
class PeriodTimelineView extends ConsumerStatefulWidget {
  const PeriodTimelineView({
    super.key,
    required this.day,
    required this.events,
    required this.now,
    this.onJumpToTimeline,
  });

  final DateTime day;
  final List<Event> events;
  final DateTime now;
  final ValueChanged<Event>? onJumpToTimeline;

  @override
  ConsumerState<PeriodTimelineView> createState() => _PeriodTimelineViewState();
}

class _PeriodTimelineViewState extends ConsumerState<PeriodTimelineView>
    with WidgetsBindingObserver {
  static const int _emptyRowCount = 1;
  static const double _cardRadius = AppConstants.blockRadius;
  static const Object _quickAddTapGroupId = Object();
  static const String _batchBarOwnerId = 'period_timeline';

  final _textController = TextEditingController();
  final Map<String, FocusNode> _focusNodes = <String, FocusNode>{};
  final _activeQuickAddKey = GlobalKey();
  late final StateController<BatchBarPayload?> _batchBarController;

  String? _editingNodeKey;
  int _editingEmptyIndex = 0;
  String? _editingEventId;
  DateTime? _lastFocusRequestAt;
  DateTime? _lastDismissedByTapOutsideAt;
  double _lastViewInsetBottom = 0.0;

  bool _isBatchMode = false;
  final Set<String> _selectedEventIds = <String>{};
  List<Event> _latestVisibleEvents = const <Event>[];

  bool get _isEditing => _editingNodeKey != null || _editingEventId != null;

  FocusNode _focusNodeFor(String key) =>
      _focusNodes.putIfAbsent(key, () => FocusNode(debugLabel: 'period:$key'));

  @override
  void initState() {
    super.initState();
    _batchBarController = ref.read(activeBatchBarProvider.notifier);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) return;
    final bottom = View.maybeOf(context)?.viewInsets.bottom ?? 0.0;
    final wasOpen = _lastViewInsetBottom > 0.0;
    _lastViewInsetBottom = bottom;
    if (wasOpen && bottom == 0.0 && _isEditing) {
      final lastReq = _lastFocusRequestAt;
      final elapsed = lastReq == null
          ? const Duration(seconds: 10)
          : DateTime.now().difference(lastReq);
      if (elapsed > const Duration(milliseconds: 450)) {
        unawaited(_commitEditor(continueNext: false));
      }
    }
  }

  @override
  void didUpdateWidget(covariant PeriodTimelineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!TimeUtils.isSameDay(oldWidget.day, widget.day)) {
      _clearEditingState();
      if (_isBatchMode) {
        _exitBatchMode();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncEditingFlag(false);
    if (_batchBarController.state?.ownerId == _batchBarOwnerId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_batchBarController.state?.ownerId == _batchBarOwnerId) {
          _batchBarController.state = null;
        }
      });
    }
    _textController.dispose();
    for (final node in _focusNodes.values) {
      node.dispose();
    }
    _focusNodes.clear();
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

  void _unfocusAll() {
    for (final node in _focusNodes.values) {
      if (node.hasFocus) {
        node.unfocus();
      }
    }
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _clearEditingState() {
    _editingNodeKey = null;
    _editingEmptyIndex = 0;
    _editingEventId = null;
    _textController.clear();
    _unfocusAll();
    _syncEditingFlag(false);
  }

  void _handleTapOutside(PointerDownEvent _) {
    if (_isEditing) {
      _lastDismissedByTapOutsideAt = DateTime.now();
      unawaited(_commitEditor(continueNext: false));
    }
  }

  void _startEditNew(UnifiedFlowNode node, int emptyIndex) {
    final prevEventId = _editingEventId;
    final prevNodeKey = _editingNodeKey;
    final prevDraft = _textController.text.trim();

    if (prevDraft.isNotEmpty) {
      if (prevEventId != null) {
        unawaited(_saveDraftForEvent(prevEventId, prevDraft));
      } else if (prevNodeKey != null && prevNodeKey != node.nodeKey) {
        unawaited(_saveDraftForNode(prevNodeKey, prevDraft));
      }
    }

    setState(() {
      _editingEventId = null;
      _editingNodeKey = node.nodeKey;
      _editingEmptyIndex = emptyIndex;
      _textController.clear();
    });
    _syncEditingFlag(true);
    _requestFocus(node.nodeKey, ensureVisible: true);
  }

  Future<void> _openEventEditor(Event event) async {
    if (_isEditing) {
      await _commitEditor(continueNext: false);
      if (!mounted) return;
    }
    await showEventEditorPage(context, event);
  }

  void _requestFocus(String focusKey, {bool ensureVisible = false}) {
    _lastFocusRequestAt = DateTime.now();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final isQuickAddMatch =
          _editingEventId == null && _editingNodeKey == focusKey;
      final isInlineEditMatch =
          _editingEventId != null && 'edit:$_editingEventId' == focusKey;
      if (!isQuickAddMatch && !isInlineEditMatch) return;

      final fn = _focusNodeFor(focusKey);
      fn.requestFocus();
      unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.show'));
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

  Future<void> _saveDraftForEvent(String eventId, String rawText) async {
    if (rawText.isEmpty) return;
    final target = widget.events.where((e) => e.id == eventId).firstOrNull;
    if (target == null || rawText == target.title) return;
    final repo = ref.read(eventRepositoryProvider);
    final updated = target.copyWith(
      title: rawText,
      updatedAt: DateTime.now(),
    );
    await repo.updateEvent(updated);
  }

  Future<void> _saveDraftForNode(String nodeKey, String rawText) async {
    if (rawText.isEmpty) return;
    final repo = ref.read(eventRepositoryProvider);
    final settings = ref.read(settingsProvider);
    final axisNotifier = ref.read(eventAxisProvider.notifier);
    final axisState = ref.read(eventAxisProvider);
    final allNodes = axisNotifier.resolveUnifiedFlowNodes(widget.day);
    final targetNode = allNodes.where((n) => n.nodeKey == nodeKey).firstOrNull;
    if (targetNode == null) return;

    final slots = axisState.activePeriodSlots;
    final grouped = EventAxisNotifier.groupEventsByUnifiedNodes(
      widget.events,
      allNodes,
      axisState,
    );
    final existingCount =
        (grouped[targetNode.nodeKey] ?? const <Event>[]).length;

    final ({DateTime start, DateTime end}) range;
    if (targetNode.isPeriod) {
      range = EventAxisNotifier.buildSlotEventRange(
        widget.day,
        targetNode.periodSlot!,
        settings.defaultDurationMinutes,
        existingCountInSlot: existingCount,
      );
    } else {
      final trig = targetNode.triggerNode!;
      final linkedSlot =
          (trig.periodSlotId != null && trig.periodSlotId!.isNotEmpty)
          ? slots.where((s) => s.id == trig.periodSlotId).firstOrNull
          : null;
      if (linkedSlot != null) {
        range = EventAxisNotifier.buildSlotEventRange(
          widget.day,
          linkedSlot,
          settings.defaultDurationMinutes,
          existingCountInSlot: existingCount,
        );
      } else {
        final trigNodes = allNodes
            .where((n) => n.isTrigger)
            .toList(growable: false);
        final rawIdx = trigNodes.indexWhere((n) => n.id == trig.id);
        final trigIdx = rawIdx < 0 ? 0 : rawIdx;
        range = EventAxisNotifier.buildChainEventRange(
          widget.day,
          trigIdx,
          math.max(1, trigNodes.length),
          existingCount,
          settings.defaultDurationMinutes,
        );
      }
    }

    final created = Event.create(
      title: rawText,
      startTime: range.start,
      endTime: range.end,
      color: targetNode.isTrigger
          ? targetNode.colorArgb
          : settings.defaultEventColor,
    );
    await repo.createEvent(created);
    if (targetNode.isTrigger) {
      axisNotifier.bindEventToNode(
        widget.day,
        targetNode.triggerNode!.id,
        created.id,
      );
    }
  }

  Future<void> _commitEditor({required bool continueNext}) async {
    final nodeKey = _editingNodeKey;
    final existingId = _editingEventId;
    if (nodeKey == null && existingId == null) return;

    final rawText = _textController.text.trim();

    if (existingId != null) {
      if (rawText.isEmpty) {
        final target = widget.events
            .where((e) => e.id == existingId)
            .firstOrNull;
        if (mounted) {
          if (continueNext && nodeKey != null) {
            setState(() {
              _editingEventId = null;
              _editingEmptyIndex = 0;
              _textController.clear();
            });
            _requestFocus(nodeKey);
          } else {
            setState(_clearEditingState);
          }
        }
        if (target != null) {
          await _deleteEvent(target);
        }
        return;
      }

      if (mounted) {
        if (continueNext && nodeKey != null) {
          setState(() {
            _editingEventId = null;
            _editingEmptyIndex = 0;
            _textController.clear();
          });
          _requestFocus(nodeKey);
        } else {
          setState(_clearEditingState);
        }
      }
      await _saveDraftForEvent(existingId, rawText);
      return;
    }

    if (continueNext && rawText.isNotEmpty) {
      setState(() {
        _textController.clear();
      });
      _requestFocus(nodeKey!);
    } else {
      setState(_clearEditingState);
    }

    if (rawText.isNotEmpty && nodeKey != null) {
      await _saveDraftForNode(nodeKey, rawText);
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
    if (mounted && _editingEventId == event.id) {
      setState(_clearEditingState);
    }
  }

  void _clearBatchBar() {
    if (_batchBarController.state?.ownerId == _batchBarOwnerId) {
      _batchBarController.state = null;
    }
  }

  void _exitBatchMode() {
    _isBatchMode = false;
    _selectedEventIds.clear();
    _clearBatchBar();
    _syncEditingFlag(_isEditing);
  }

  void _enterBatchMode(String eventId) {
    unawaited(HapticFeedback.mediumImpact());
    if (_isEditing) {
      unawaited(_commitEditor(continueNext: false));
    }
    setState(() {
      _isBatchMode = true;
      _selectedEventIds
        ..clear()
        ..add(eventId);
      _syncBatchBar();
    });
    _syncEditingFlag(true);
  }

  void _toggleBatchSelection(String eventId) {
    setState(() {
      if (!_selectedEventIds.add(eventId)) {
        _selectedEventIds.remove(eventId);
      }
      _syncBatchBar();
    });
  }

  void _syncBatchBar() {
    if (!_isBatchMode) {
      _clearBatchBar();
      return;
    }
    final axisState = ref.read(eventAxisProvider);
    final selectedEvents = _latestVisibleEvents
        .where((e) => _selectedEventIds.contains(e.id))
        .toList(growable: false);
    final allSelectedDone =
        selectedEvents.isNotEmpty &&
        selectedEvents.every((e) => axisState.doneEventIds.contains(e.id));

    _batchBarController.state = BatchBarPayload(
      ownerId: _batchBarOwnerId,
      selectedCount: selectedEvents.length,
      allSelectedDone: allSelectedDone,
      onToggleDone: () => _batchToggleDone(selectedEvents, allSelectedDone),
      onPriority: () => unawaited(_batchSetPriority(selectedEvents)),
      onDelete: () => unawaited(_batchDelete(selectedEvents)),
    );
  }

  void _batchToggleDone(List<Event> selectedEvents, bool allSelectedDone) {
    if (selectedEvents.isEmpty) return;
    unawaited(HapticFeedback.lightImpact());
    ref
        .read(eventAxisProvider.notifier)
        .setEventsDone(selectedEvents.map((e) => e.id), !allSelectedDone);
    setState(_exitBatchMode);
  }

  Future<void> _batchSetPriority(List<Event> selectedEvents) async {
    if (selectedEvents.isEmpty) return;
    final picked = await showBatchPrioritySheet(
      context,
      selectedCount: selectedEvents.length,
    );
    if (!mounted || picked == null) return;
    final metaNotifier = ref.read(itemMetaProvider.notifier);
    final metaSnapshot = metaNotifier.batchSetPriority(
      selectedEvents.map((e) => ItemRef.forEvent(e.id)),
      picked,
    );
    setState(_exitBatchMode);
    _showBatchSnack(
      message: '已将 ${selectedEvents.length} 项设为「${picked.label}」',
      actionLabel: '撤销',
      onAction: () => metaNotifier.restoreSnapshot(metaSnapshot),
    );
  }

  Future<void> _batchDelete(List<Event> selectedEvents) async {
    if (selectedEvents.isEmpty) return;
    final repo = ref.read(eventRepositoryProvider);
    final axisNotifier = ref.read(eventAxisProvider.notifier);
    final metaNotifier = ref.read(itemMetaProvider.notifier);
    final axisSnapshot = ref.read(eventAxisProvider);
    final doomedIds = selectedEvents.map((e) => e.id).toList(growable: false);
    final metaSnapshot = metaNotifier.deleteMetas(
      doomedIds.map(ItemRef.forEvent),
    );
    for (final id in doomedIds) {
      await repo.deleteEvent(id);
    }
    axisNotifier.unbindEvents(widget.day, doomedIds);
    if (!mounted) return;
    setState(_exitBatchMode);
    _showBatchSnack(
      message: '已删除 ${selectedEvents.length} 项日程',
      actionLabel: '撤销',
      onAction: () async {
        for (final ev in selectedEvents) {
          await repo.restore(ev);
        }
        axisNotifier.restoreSnapshot(axisSnapshot);
        metaNotifier.restoreSnapshot(metaSnapshot);
      },
    );
  }

  void _showBatchSnack({
    required String message,
    String? actionLabel,
    FutureOr<void> Function()? onAction,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final target = UiScale.minTouchTargetOf(context);
    var acted = false;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: AppConstants.undoSnackbarDuration,
          content: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(message),
              if (actionLabel != null && onAction != null)
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: Size(target, target),
                    foregroundColor: Theme.of(
                      context,
                    ).colorScheme.inversePrimary,
                  ),
                  onPressed: () {
                    if (acted) return;
                    acted = true;
                    messenger.hideCurrentSnackBar();
                    unawaited(Future<void>.value(onAction()));
                  },
                  child: Text(actionLabel),
                ),
            ],
          ),
        ),
      );
  }

  Widget _buildBatchTopBar({
    required double minTarget,
    required ColorScheme scheme,
  }) {
    final allSelected =
        _latestVisibleEvents.isNotEmpty &&
        _latestVisibleEvents.every((e) => _selectedEventIds.contains(e.id));
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppConstants.lg,
        AppConstants.sm,
        AppConstants.lg,
        AppConstants.xs,
      ),
      child: AppSurfaceCard(
        key: const Key('periodBatchTopBar'),
        color: scheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: _cardRadius,
        padding: const EdgeInsets.symmetric(
          horizontal: AppConstants.md,
          vertical: 4,
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '已选 ${_selectedEventIds.length} 项',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
              ),
              onPressed: () {
                setState(() {
                  if (allSelected) {
                    _selectedEventIds.clear();
                  } else {
                    _selectedEventIds
                      ..clear()
                      ..addAll(_latestVisibleEvents.map((e) => e.id));
                  }
                  _syncBatchBar();
                });
              },
              child: Text(allSelected ? '全不选' : '全选'),
            ),
            TextButton(
              key: const Key('periodBatchDoneBtn'),
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
              ),
              onPressed: () => setState(_exitBatchMode),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final axisState = ref.watch(eventAxisProvider);
    final axisNotifier = ref.read(eventAxisProvider.notifier);
    final activeNodeKey = ref.watch(activeUnifiedNodeKeyProvider);
    final tokens = context.timelineTokens;
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);
    final isToday = TimeUtils.isSameDay(widget.day, widget.now);
    final allSlots = axisState.activePeriodSlots;
    final currentSlot = EventAxisNotifier.matchPeriodSlotOrNull(
      widget.now,
      allSlots,
    );

    final allNodes = axisNotifier.resolveUnifiedFlowNodes(widget.day);
    final focusedNode = activeNodeKey == null
        ? null
        : allNodes.where((n) => n.nodeKey == activeNodeKey).firstOrNull;
    final visibleNodes =
        focusedNode != null ? <UnifiedFlowNode>[focusedNode] : allNodes;
    final isSingleCategory = visibleNodes.length == 1;
    final singleNode = isSingleCategory ? visibleNodes.first : null;

    final grouped = EventAxisNotifier.groupEventsByUnifiedNodes(
      widget.events,
      allNodes,
      axisState,
    );

    // 当全部时段已归档（allSlots 为空）且非单节点聚焦时，收集尚未归入活跃触发器的日程，避免已有日程在清单中隐身。
    final assignedIds = <String>{
      for (final list in grouped.values)
        for (final ev in list) ev.id,
    };
    final unassignedEvents = (allSlots.isEmpty && focusedNode == null)
        ? EventAxisNotifier.sortNodeEvents(
            widget.events
                .where((e) => !assignedIds.contains(e.id))
                .toList(growable: false),
            axisState,
          )
        : const <Event>[];
    final archivedCount =
        axisState.archivedPeriodSlots.length +
        axisNotifier.resolveDay(widget.day).archivedNodes.length;

    // 全局首个未完成事件，用于突出「下一步」推进指示（按节点顺序及时间升序计算）
    String? firstActiveEventId;
    for (final node in visibleNodes) {
      for (final ev in grouped[node.nodeKey] ?? const <Event>[]) {
        if (!axisState.doneEventIds.contains(ev.id)) {
          firstActiveEventId = ev.id;
          break;
        }
      }
      if (firstActiveEventId != null) break;
    }
    if (firstActiveEventId == null) {
      for (final ev in unassignedEvents) {
        if (!axisState.doneEventIds.contains(ev.id)) {
          firstActiveEventId = ev.id;
          break;
        }
      }
    }

    final guideLineColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : AppColors.timelineGuideLine;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final checkinStatsEnabled = ref.watch(
      settingsProvider.select((s) => s.checkinStatsEnabled),
    );
    _latestVisibleEvents = <Event>[
      for (final node in visibleNodes)
        ...?grouped[node.nodeKey],
      ...unassignedEvents,
    ];

    return PopScope(
      canPop: !_isBatchMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isBatchMode) {
          setState(_exitBatchMode);
        }
      },
      child: ColoredBox(
        color: scaffoldBg,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () {
            if (_isEditing) unawaited(_commitEditor(continueNext: false));
          },
          child: CustomScrollView(
            key: const Key('periodTimelineList'),
            slivers: <Widget>[
              if (_isBatchMode)
                SliverToBoxAdapter(
                  child: _buildBatchTopBar(
                    minTarget: minTarget,
                    scheme: scheme,
                  ),
                )
              else if (checkinStatsEnabled)
                const SliverToBoxAdapter(
                  child: CheckinStatsSummaryStrip(),
                ),
            if (visibleNodes.isEmpty && unassignedEvents.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: _buildEmptyNodesGuide(
                    context: context,
                    archivedCount: archivedCount,
                    minTarget: minTarget,
                    scheme: scheme,
                  ),
                ),
              )
            else ...<Widget>[
              if (visibleNodes.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: AppConstants.sm),
                    child: _buildEmptyNodesGuide(
                      context: context,
                      archivedCount: archivedCount,
                      minTarget: minTarget,
                      scheme: scheme,
                    ),
                  ),
                ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  0,
                  AppConstants.xs,
                  0,
                  isSingleCategory ? 0 : AppConstants.xl * 3,
                ),
                sliver: SliverList.list(
                  children: <Widget>[
                    for (int i = 0; i < visibleNodes.length; i++)
                      _buildNodeSection(
                        context: context,
                        node: visibleNodes[i],
                        isFirst: i == 0,
                        isLast:
                            i == visibleNodes.length - 1 &&
                            unassignedEvents.isEmpty,
                        items:
                            grouped[visibleNodes[i].nodeKey] ??
                            const <Event>[],
                        firstActiveEventId: firstActiveEventId,
                        isCurrentPeriod:
                            isToday &&
                            visibleNodes[i].isPeriod &&
                            currentSlot != null &&
                            currentSlot.id == visibleNodes[i].periodSlot!.id,
                        collapsed: visibleNodes[i].isPeriod
                            ? axisState.collapsedPeriodSlotIds.contains(
                                visibleNodes[i].periodSlot!.id,
                              )
                            : visibleNodes[i].triggerNode!.collapsed,
                        axisState: axisState,
                        minTarget: minTarget,
                        tokens: tokens,
                        scheme: scheme,
                        guideLineColor: guideLineColor,
                        scaffoldBg: scaffoldBg,
                      ),
                    if (unassignedEvents.isNotEmpty)
                      _buildUnassignedSection(
                        context: context,
                        items: unassignedEvents,
                        isFirst: visibleNodes.isEmpty,
                        firstActiveEventId: firstActiveEventId,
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
            ],
            if (singleNode != null)
              SliverFillRemaining(
                hasScrollBody: false,
                fillOverscroll: true,
                child: GestureDetector(
                  key: const Key('periodSingleBlankHotzone'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    final dismissedAt = _lastDismissedByTapOutsideAt;
                    if (dismissedAt != null &&
                        DateTime.now().difference(dismissedAt) <
                            const Duration(milliseconds: 300)) {
                      return;
                    }
                    if (_isEditing) {
                      unawaited(_commitEditor(continueNext: false));
                    } else {
                      _startEditNew(singleNode, 0);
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
    ),
    );
  }

  Widget _buildEmptyNodesGuide({
    required BuildContext context,
    required int archivedCount,
    required double minTarget,
    required ColorScheme scheme,
  }) {
    final theme = Theme.of(context);
    return Padding(
      key: const Key('periodEmptyNodesGuide'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.xl,
        vertical: AppConstants.lg,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(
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
                Icons.layers_outlined,
                size: 28,
                color: scheme.primary,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '暂无活跃时间段与节点',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              archivedCount > 0
                  ? '当前所有节点已归档（共 $archivedCount 个）。你可以一键恢复，或从屏幕左侧右滑新建时间段与触发器。'
                  : '从屏幕左侧向右滑动，或点击左上角节点入口，即可创建新的时间段或触发器节点。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            if (archivedCount > 0) ...<Widget>[
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                key: const Key('periodOpenArchivedBtn'),
                style: FilledButton.styleFrom(
                  minimumSize: Size(minTarget, minTarget),
                ),
                onPressed: () => unawaited(
                  showArchivedNodesSheet(context, selectedDate: widget.day),
                ),
                icon: const Icon(Icons.unarchive_outlined, size: 18),
                label: Text('查看已归档节点（$archivedCount）'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildUnassignedSection({
    required BuildContext context,
    required List<Event> items,
    required bool isFirst,
    required String? firstActiveEventId,
    required EventAxisState axisState,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
  }) {
    final cardHeight = math.max(AppConstants.cardMinHeight, minTarget);
    final dark = context.isDark;
    const axisCenterX = AppConstants.timeAxisWidth / 2;
    final headerTopPad = isFirst ? 8.0 : 20.0;
    const headerHeight = 28.0;
    final dotCenterY = headerTopPad + headerHeight / 2;
    final doneCount = items
        .where((e) => axisState.doneEventIds.contains(e.id))
        .length;

    return Column(
      key: const Key('periodUnassignedSection'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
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
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: scheme.outline,
                            shape: BoxShape.circle,
                            border: Border.all(color: scaffoldBg, width: 1.5),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final double textScale = MediaQuery.textScalerOf(
                            context,
                          ).scale(1.0).clamp(1.0, 2.0);
                          final double reservedRight =
                              36.0 + 34.0 * textScale + 28.0;
                          final double maxTitleWidth = math.max(
                            0.0,
                            constraints.maxWidth - reservedRight,
                          );
                          return Row(
                            children: <Widget>[
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: maxTitleWidth,
                                ),
                                child: Text(
                                  '未归入节点的日程',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.folderTitle.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: dark
                                        ? scheme.onSurface
                                        : AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Container(
                                  height: 1,
                                  color: dark
                                      ? guideLineColor
                                      : AppColors.divider.withValues(
                                          alpha: 0.75,
                                        ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 10,
                                  right: AppConstants.lg,
                                ),
                                child: Text(
                                  '$doneCount/${items.length}',
                                  style: AppTextStyles.metaText.copyWith(
                                    color: dark
                                        ? tokens.axisLabel
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              ),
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
        for (int idx = 0; idx < items.length; idx++)
          _buildUnifiedBlockRow(
            event: items[idx],
            done: axisState.doneEventIds.contains(items[idx].id),
            isNextActive: items[idx].id == firstActiveEventId,
            hasExplicitTime: axisState.explicitTimedEventIds.contains(
              items[idx].id,
            ),
            explicitDurationMinutes:
                axisState.explicitDurationMinutes[items[idx].id],
            triggerTitle: null,
            blockHeight: cardHeight,
            minTarget: minTarget,
            tokens: tokens,
            scheme: scheme,
            guideLineColor: guideLineColor,
            scaffoldBg: scaffoldBg,
            showBottomGuide: idx < items.length - 1,
          ),
      ],
    );
  }

  Widget _buildNodeSection({
    required BuildContext context,
    required UnifiedFlowNode node,
    required bool isFirst,
    required bool isLast,
    required List<Event> items,
    required String? firstActiveEventId,
    required bool isCurrentPeriod,
    required bool collapsed,
    required EventAxisState axisState,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
  }) {
    final cardHeight = math.max(AppConstants.cardMinHeight, minTarget);
    final dark = context.isDark;
    final doneInNode = items
        .where((e) => axisState.doneEventIds.contains(e.id))
        .length;
    final allNodeDone = items.isNotEmpty && doneInNode == items.length;
    final dotColor = allNodeDone
        ? const Color(0xFF10B981)
        : Color(node.colorArgb);
    const axisCenterX = AppConstants.timeAxisWidth / 2;
    final headerTopPad = isFirst ? 8.0 : 20.0;
    const headerHeight = 28.0;
    final dotCenterY = headerTopPad + headerHeight / 2;
    final animDuration = AppMotion.resolve(context, AppMotion.fast);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 时间段 / 触发器节点头 + 贯穿右侧 1dp 细线 + 完成进度统计 + 折叠指示
        GestureDetector(
          key: ValueKey<String>('nodeHeader-${node.nodeKey}'),
          behavior: HitTestBehavior.opaque,
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            final axis = ref.read(eventAxisProvider.notifier);
            if (node.isPeriod) {
              axis.togglePeriodSlotCollapsed(node.periodSlot!.id);
            } else {
              axis.toggleCollapsed(widget.day, node.triggerNode!.id);
            }
          },
          child: Stack(
            children: <Widget>[
              Positioned(
                left: axisCenterX - 0.5,
                top: isFirst ? dotCenterY : 0,
                bottom: (isLast && collapsed) ? null : 0,
                height: (isLast && collapsed) ? dotCenterY : null,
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
                                ? Key('periodNowDot-${node.id}')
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
                            final double reservedRight =
                                (hasCounter ? (36.0 + 34.0 * textScale) : 16.0) +
                                28.0;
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
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: <Widget>[
                                      if (node.isTrigger) ...<Widget>[
                                        Icon(
                                          periodSlotIconAt(node.iconIndex),
                                          size: 15,
                                          color: Color(node.colorArgb),
                                        ),
                                        const SizedBox(width: 2),
                                      ],
                                      Flexible(
                                        child: Text(
                                          node.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyles.folderTitle
                                              .copyWith(
                                                fontWeight: FontWeight.w600,
                                                color: dark
                                                    ? scheme.onSurface
                                                    : AppColors.textPrimary,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      if (node.isPeriod)
                                        Flexible(
                                          flex: 2,
                                          child: Text(
                                            node.rangeLabel!,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppTextStyles.metaText
                                                .copyWith(
                                                  color: dark
                                                      ? tokens.axisLabel
                                                      : AppColors.textSecondary,
                                                ),
                                          ),
                                        )
                                      else
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: dark
                                                ? scheme.surfaceContainerHigh
                                                : const Color(0xFFE9EEF4),
                                            borderRadius: BorderRadius.circular(
                                              5,
                                            ),
                                          ),
                                          child: Text(
                                            '无时段',
                                            style: AppTextStyles.axisTick
                                                .copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: dark
                                                      ? tokens.axisLabel
                                                      : AppColors.textSecondary,
                                                ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Container(
                                    height: 1,
                                    color: dark
                                        ? guideLineColor
                                        : AppColors.divider.withValues(
                                            alpha: 0.75,
                                          ),
                                  ),
                                ),
                                if (hasCounter)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 10),
                                    child: Text(
                                      '$doneInNode/${items.length}',
                                      maxLines: 1,
                                      style: AppTextStyles.metaText.copyWith(
                                        color: allNodeDone
                                            ? const Color(0xFF10B981)
                                            : (dark
                                                  ? tokens.axisLabel
                                                  : AppColors.textSecondary),
                                      ),
                                    ),
                                  ),
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 4,
                                    right: AppConstants.lg,
                                  ),
                                  child: AnimatedRotation(
                                    duration: animDuration,
                                    turns: collapsed ? -0.25 : 0.0,
                                    child: Icon(
                                      Icons.expand_more_rounded,
                                      size: 18,
                                      color: dark
                                          ? tokens.axisLabel
                                          : AppColors.textMuted,
                                    ),
                                  ),
                                ),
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
        ),
        if (!collapsed) ...<Widget>[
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
                    triggerTitle: null,
                    blockHeight: cardHeight,
                    minTarget: minTarget,
                    tokens: tokens,
                    scheme: scheme,
                    guideLineColor: guideLineColor,
                    scaffoldBg: scaffoldBg,
                  ),
          for (int k = 0; k < _emptyRowCount; k++)
            _buildQuickAddRow(
              node: node,
              emptyIndex: k,
              isActive:
                  _editingEventId == null &&
                  _editingNodeKey == node.nodeKey &&
                  _editingEmptyIndex == k,
              rowHeight: cardHeight,
              tokens: tokens,
              scheme: scheme,
              guideLineColor: guideLineColor,
              scaffoldBg: scaffoldBg,
              showBottomGuide: !(isLast && k == _emptyRowCount - 1),
            ),
        ],
      ],
    );
  }

  Widget _buildTrackSlot({
    Key? key,
    String? timeLabel,
    Color? timeColor,
    VoidCallback? onTapTime,
    required TimelineTokens tokens,
    required Color guideLineColor,
    required Color scaffoldBg,
    bool showBottomGuide = true,
    double? halfLineStopHeight,
    required Widget child,
  }) {
    const axisCenterX = AppConstants.timeAxisWidth / 2;
    final hasTime = timeLabel != null && timeLabel.isNotEmpty;

    final timePill = Container(
      color: scaffoldBg,
      padding: const EdgeInsets.symmetric(
        horizontal: 4,
        vertical: 3,
      ),
      child: Text(
        timeLabel ?? '',
        textAlign: TextAlign.center,
        style: AppTextStyles.axisTick.copyWith(
          color: timeColor ?? tokens.axisLabel,
          fontWeight: FontWeight.w600,
          decoration: onTapTime != null ? TextDecoration.underline : null,
          decorationStyle: TextDecorationStyle.dotted,
        ),
      ),
    );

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
            top: AppConstants.cardGap / 2,
            bottom: AppConstants.cardGap / 2,
            right: AppConstants.lg,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              SizedBox(
                width: AppConstants.timeAxisWidth,
                child: hasTime
                    ? Center(
                        child: onTapTime != null
                            ? Tooltip(
                                message: '在刻度轴定位到 $timeLabel',
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: () {
                                    unawaited(HapticFeedback.selectionClick());
                                    onTapTime();
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                      horizontal: 2,
                                    ),
                                    child: timePill,
                                  ),
                                ),
                              )
                            : timePill,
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
    String? triggerTitle,
    required double blockHeight,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
    bool showBottomGuide = true,
  }) {
    final dark = context.isDark;
    final duration = AppMotion.resolve(context, AppMotion.fast);
    final notesText = event.notes?.trim() ?? '';
    const circleSize = AppConstants.checkCircleSize;
    final btnInset = math.max(
      0.0,
      AppConstants.lg - (minTarget - circleSize) / 2,
    );
    final base = Color(event.color);
    final selectedAccent = EventBlockStyle.selectedBorder(base, dark: dark);

    final Color fill;
    final Color stripe;
    final double stripeWidth;
    final Color titleColor;
    final Color metaColor;
    if (done) {
      fill = dark ? scheme.surfaceContainerLow : const Color(0xFFF1F5F9);
      stripe = dark ? scheme.outlineVariant : const Color(0xFFCBD5E1);
      stripeWidth = AppConstants.blockStripeWidth;
      titleColor = dark
          ? scheme.onSurfaceVariant.withValues(alpha: 0.55)
          : const Color(0xFF94A3B8);
      metaColor = titleColor;
    } else {
      fill = EventBlockStyle.fill(base, dark: dark);
      stripe = EventBlockStyle.stripe(base, dark: dark);
      stripeWidth = isNextActive ? 4.0 : AppConstants.blockStripeWidth;
      titleColor = EventBlockStyle.titleColor(base, dark: dark);
      metaColor = EventBlockStyle.metaColor(base, dark: dark);
    }

    final meta = ref.watch(
      itemMetaProvider.select((s) => s.metaFor(ItemRef.forEvent(event.id))),
    );
    final isBatchSelected = _isBatchMode && _selectedEventIds.contains(event.id);
    final primaryAccent = dark ? scheme.primary : AppColors.primary;
    final cardFill = isBatchSelected
        ? scheme.primaryContainer.withValues(alpha: dark ? 0.30 : 0.38)
        : fill;

    final card = Material(
      color: cardFill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
        side: isBatchSelected
            ? BorderSide(color: primaryAccent, width: 1.5)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey<String>('periodItem-${event.id}'),
        borderRadius: BorderRadius.circular(_cardRadius),
        onTap: _isBatchMode
            ? () => _toggleBatchSelection(event.id)
            : () => unawaited(_openEventEditor(event)),
        onLongPress: () => _enterBatchMode(event.id),
        child: Stack(
          children: <Widget>[
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: stripeWidth,
              child: ColoredBox(color: isBatchSelected ? primaryAccent : stripe),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: blockHeight),
              child: Padding(
                padding: EdgeInsets.fromLTRB(btnInset, 6, AppConstants.lg, 6),
                child: Row(
                  children: <Widget>[
                    IconButton(
                      key: ValueKey<String>('periodCheck-${event.id}'),
                      tooltip: _isBatchMode
                          ? (isBatchSelected ? '取消选择' : '选择')
                          : (done ? '标记为未完成' : '标记为已完成'),
                      style: IconButton.styleFrom(
                        minimumSize: Size(minTarget, minTarget),
                        padding: EdgeInsets.zero,
                      ),
                      onPressed: () {
                        if (_isBatchMode) {
                          _toggleBatchSelection(event.id);
                          return;
                        }
                        unawaited(HapticFeedback.lightImpact());
                        ref
                            .read(eventAxisProvider.notifier)
                            .toggleEventDone(event.id);
                      },
                      icon: AnimatedContainer(
                        duration: duration,
                        curve: AppMotion.emphasized,
                        width: circleSize,
                        height: circleSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _isBatchMode
                              ? (isBatchSelected
                                    ? primaryAccent
                                    : Colors.transparent)
                              : (done
                                    ? (dark
                                          ? Colors.white.withValues(alpha: 0.22)
                                          : const Color(0xFFCBD5E1))
                                    : (isNextActive && !dark
                                          ? Colors.white
                                          : Colors.transparent)),
                          border: Border.all(
                            color: _isBatchMode
                                ? (isBatchSelected
                                      ? Colors.transparent
                                      : (dark
                                            ? scheme.onSurfaceVariant
                                            : AppColors.textMuted))
                                : (done
                                      ? Colors.transparent
                                      : (isNextActive
                                            ? selectedAccent
                                            : titleColor.withValues(alpha: 0.52))),
                            width: _isBatchMode
                                ? 1.5
                                : (isNextActive ? 1.8 : 1.5),
                          ),
                        ),
                        child: (_isBatchMode ? isBatchSelected : done)
                            ? Icon(
                                Icons.check_rounded,
                                size: 13,
                                color: _isBatchMode
                                    ? scheme.onPrimary
                                    : Colors.white,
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
                                const SizedBox(width: 8),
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
                                    style: AppTextStyles.statusBadge.copyWith(
                                      color: dark
                                          ? const Color(0xFF111827)
                                          : Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (notesText.isNotEmpty ||
                              (triggerTitle != null &&
                                  triggerTitle.isNotEmpty)) ...<Widget>[
                            const SizedBox(height: 2),
                            Wrap(
                              spacing: 8,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: <Widget>[
                                if (triggerTitle != null &&
                                    triggerTitle.isNotEmpty)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Icon(
                                        Icons.bolt_rounded,
                                        size: 12,
                                        color: metaColor,
                                      ),
                                      const SizedBox(width: 2),
                                      Text(
                                        triggerTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyles.metaText.copyWith(
                                          fontSize: 12,
                                          color: metaColor,
                                        ),
                                      ),
                                    ],
                                  ),
                                if (notesText.isNotEmpty)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Icon(
                                        Icons.notes_rounded,
                                        size: 12,
                                        color: metaColor,
                                      ),
                                      const SizedBox(width: 4),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 180,
                                        ),
                                        child: Text(
                                          notesText,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyles.metaText
                                              .copyWith(
                                                fontSize: 12,
                                                color: metaColor,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ],
                          ItemMetaBadges(meta: meta, color: metaColor),
                        ],
                      ),
                    ),
                    if (explicitDurationMinutes != null) ...<Widget>[
                      const SizedBox(width: 6),
                      Text(
                        TimeUtils.durationLabel(
                          Duration(minutes: explicitDurationMinutes),
                        ),
                        style: AppTextStyles.metaText.copyWith(
                          fontSize: 12,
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
    );

    return _buildTrackSlot(
      timeLabel: hasExplicitTime ? TimeUtils.hhmm(event.startTime) : '',
      onTapTime: hasExplicitTime && widget.onJumpToTimeline != null
          ? () => widget.onJumpToTimeline!(event)
          : null,
      tokens: tokens,
      guideLineColor: guideLineColor,
      scaffoldBg: scaffoldBg,
      showBottomGuide: showBottomGuide,
      halfLineStopHeight: (blockHeight + AppConstants.cardGap) / 2,
      child: card,
    );
  }

  Widget _buildQuickAddRow({
    required UnifiedFlowNode node,
    required int emptyIndex,
    required bool isActive,
    required double rowHeight,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
    required bool showBottomGuide,
  }) {
    final dark = context.isDark;
    final animDuration = AppMotion.resolve(context, AppMotion.fast);
    final minTarget = UiScale.minTouchTargetOf(context);
    const circleSize = AppConstants.checkCircleSize;
    final btnInset = math.max(
      0.0,
      AppConstants.lg - (minTarget - circleSize) / 2,
    );
    final alignedTextGap = math.max(
      12.0,
      btnInset + minTarget - AppConstants.lg - circleSize,
    );
    final primaryAccent = dark ? scheme.primary : AppColors.primary;
    final subtleHintColor = dark ? tokens.axisLabel : AppColors.textSecondary;
    final dashColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : AppColors.timelineGuideLine;
    final idleFill = dark
        ? scheme.surfaceContainerLowest.withValues(alpha: 0.45)
        : AppColors.cardSurface.withValues(alpha: 0.72);
    final activeFill = dark
        ? scheme.surfaceContainerLow
        : AppColors.cardSurface;
    final textStyle = AppTextStyles.todoBody.copyWith(
      color: dark ? scheme.onSurface : AppColors.textPrimary,
    );
    final hintLabel = node.isPeriod
        ? '点击写下${node.title}安排…'
        : '在「${node.title}」添加动作…';
    final inputHint = node.isPeriod ? '写下${node.title}安排…' : '输入动作…';

    final innerContent = SizedBox(
      height: rowHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppConstants.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            SizedBox(
              width: circleSize,
              height: 24,
              child: Center(
                child: AnimatedSwitcher(
                  duration: animDuration,
                  switchInCurve: AppMotion.emphasized,
                  switchOutCurve: AppMotion.exit,
                  child: isActive
                      ? Container(
                          key: const ValueKey<String>('quickAddCircle'),
                          width: circleSize,
                          height: circleSize,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: primaryAccent,
                              width: 1.8,
                            ),
                          ),
                        )
                      : Icon(
                          Icons.add_rounded,
                          key: const ValueKey<String>('quickAddPlus'),
                          size: 20,
                          color: subtleHintColor,
                        ),
                ),
              ),
            ),
            SizedBox(width: alignedTextGap),
            Expanded(
              child: isActive
                  ? KeyedSubtree(
                      key: ValueKey<String>(
                        'periodInlineInput-${node.nodeKey}-$emptyIndex',
                      ),
                      child: TextField(
                        key: const Key('periodInlineInput'),
                        controller: _textController,
                        focusNode: _focusNodeFor(node.nodeKey),
                        autofocus: true,
                        groupId: _quickAddTapGroupId,
                        onTap: () => _requestFocus(node.nodeKey),
                        onTapOutside: _handleTapOutside,
                        maxLines: 1,
                        minLines: 1,
                        textAlignVertical: TextAlignVertical.center,
                        textInputAction: TextInputAction.done,
                        cursorColor: primaryAccent,
                        style: textStyle,
                        decoration: InputDecoration(
                          hintText: inputHint,
                          hintStyle: textStyle.copyWith(
                            color: subtleHintColor,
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
                      ),
                    )
                  : Text(
                      hintLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: subtleHintColor,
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
                        ? primaryAccent
                        : (dark
                              ? scheme.primaryContainer.withValues(alpha: 0.72)
                              : AppColors.primaryContainer),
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
                                    : (dark
                                          ? scheme.onPrimaryContainer
                                          : primaryAccent),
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

    return _buildTrackSlot(
      key: isActive
          ? _activeQuickAddKey
          : ValueKey<String>('periodQuickAdd-${node.nodeKey}-$emptyIndex'),
      tokens: tokens,
      guideLineColor: guideLineColor,
      scaffoldBg: scaffoldBg,
      showBottomGuide: showBottomGuide,
      halfLineStopHeight: (rowHeight + AppConstants.cardGap) / 2,
      child: TapRegion(
        groupId: _quickAddTapGroupId,
        child: AnimatedContainer(
          duration: animDuration,
          curve: AppMotion.emphasized,
          height: rowHeight,
          decoration: BoxDecoration(
            color: isActive ? activeFill : idleFill,
            borderRadius: BorderRadius.circular(_cardRadius),
            border: isActive
                ? Border.all(color: primaryAccent, width: 1.5)
                : null,
          ),
          child: CustomPaint(
            painter: isActive
                ? null
                : _DashedRRectPainter(
                    color: dashColor,
                    radius: _cardRadius,
                    strokeWidth: 1.2,
                  ),
            child: isActive
                ? GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _requestFocus(node.nodeKey),
                    child: innerContent,
                  )
                : Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(_cardRadius),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: ValueKey<String>(
                        'periodEmpty-${node.nodeKey}-$emptyIndex',
                      ),
                      borderRadius: BorderRadius.circular(_cardRadius),
                      onTap: () => _startEditNew(node, emptyIndex),
                      child: innerContent,
                    ),
                  ),
          ),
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
    required Color guideLineColor,
    required Color scaffoldBg,
    bool showBottomGuide = true,
    VoidCallback? onDelete,
  }) {
    final dark = context.isDark;
    final primaryAccent = dark ? scheme.primary : AppColors.primary;
    const circleSize = AppConstants.checkCircleSize;
    final btnInset = math.max(
      0.0,
      AppConstants.lg - (minTarget - circleSize) / 2,
    );
    final editFocusKey = 'edit:${_editingEventId ?? ""}';
    final compact = rowHeight < AppConstants.blockRangeHeight;
    final editTextStyle =
        (compact ? AppTextStyles.blockTitleSmall : AppTextStyles.blockTitle)
            .copyWith(color: tokens.blockTitle);

    return _buildTrackSlot(
      key: key,
      timeLabel: timeLabel,
      timeColor: primaryAccent,
      tokens: tokens,
      guideLineColor: guideLineColor,
      scaffoldBg: scaffoldBg,
      showBottomGuide: showBottomGuide,
      halfLineStopHeight: (rowHeight + AppConstants.cardGap) / 2,
      child: TapRegion(
        groupId: _quickAddTapGroupId,
        child: Container(
          decoration: BoxDecoration(
            color: dark ? scheme.surfaceContainerLow : AppColors.cardSurface,
            borderRadius: BorderRadius.circular(_cardRadius),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_cardRadius),
            border: Border.all(
              color: primaryAccent,
              width: 1.5,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: rowHeight),
            child: Padding(
              padding: EdgeInsets.fromLTRB(btnInset, 0, AppConstants.md, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: minTarget,
                      height: rowHeight,
                      child: Center(
                        child: Container(
                          width: circleSize,
                          height: circleSize,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: primaryAccent,
                              width: 1.8,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        key: const Key('periodInlineInput'),
                        controller: _textController,
                        focusNode: _focusNodeFor(editFocusKey),
                        autofocus: true,
                        groupId: _quickAddTapGroupId,
                        onTap: () => _requestFocus(editFocusKey),
                        onTapOutside: _handleTapOutside,
                        maxLines: 1,
                        minLines: 1,
                        textAlignVertical: TextAlignVertical.center,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) =>
                            unawaited(_commitEditor(continueNext: false)),
                        cursorColor: primaryAccent,
                        style: editTextStyle,
                        decoration: InputDecoration(
                          hintText: '写下安排…',
                          hintStyle: editTextStyle.copyWith(
                            fontWeight: FontWeight.w400,
                            color: dark
                                ? tokens.selectedCellText.withValues(alpha: 0.72)
                                : tokens.axisLabel,
                          ),
                          isDense: true,
                          filled: false,
                          contentPadding: EdgeInsets.zero,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (onDelete != null)
                          TextButton(
                            key: const Key('periodDeleteBtn'),
                            style: TextButton.styleFrom(
                              minimumSize: Size(minTarget, rowHeight),
                              foregroundColor: scheme.error,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                            onPressed: onDelete,
                            child: const Text('删除'),
                          ),
                        TextButton(
                          key: const Key('periodInlineDone'),
                          style: TextButton.styleFrom(
                            minimumSize: Size(minTarget, rowHeight),
                            foregroundColor: primaryAccent,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: () =>
                              unawaited(_commitEditor(continueNext: false)),
                          child: const Text('完成'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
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
