import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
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

enum _ChainEditKind { addTrigger, renameTrigger, addAction, editAction }

/// 视图三：「行为链 / 事件轴」视图，支持跨日沿用昨日触发点、专属模板库，并与 `EventRepository` 实时互通。
class BehaviorChainView extends ConsumerStatefulWidget {
  const BehaviorChainView({super.key, required this.day, required this.events});

  final DateTime day;
  final List<Event> events;

  @override
  ConsumerState<BehaviorChainView> createState() => _BehaviorChainViewState();
}

class _BehaviorChainViewState extends ConsumerState<BehaviorChainView> {
  final _textController = TextEditingController();
  final _focusNode = FocusNode();

  _ChainEditKind? _editKind;
  int _insertIndex = 0;
  String? _editingNodeId;
  String? _editingEventId;
  late int _pickedColor = ref.read(settingsProvider).defaultEventColor;

  bool get _isEditing => _editKind != null;

  @override
  void didUpdateWidget(covariant BehaviorChainView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!TimeUtils.isSameDay(oldWidget.day, widget.day)) {
      _clearEdit();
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

  void _clearEdit() {
    _editKind = null;
    _insertIndex = 0;
    _editingNodeId = null;
    _editingEventId = null;
    _textController.clear();
    _syncEditingFlag(false);
  }

  void _requestFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _openAddTrigger(int index) {
    setState(() {
      _editKind = _ChainEditKind.addTrigger;
      _insertIndex = index;
      _editingNodeId = null;
      _editingEventId = null;
      _textController.clear();
    });
    _syncEditingFlag(true);
    _requestFocus();
  }

  void _openRenameTrigger(TriggerNode node) {
    setState(() {
      _editKind = _ChainEditKind.renameTrigger;
      _editingNodeId = node.id;
      _editingEventId = null;
      _textController.text = node.title;
      _textController.selection = TextSelection.collapsed(
        offset: _textController.text.length,
      );
    });
    _syncEditingFlag(true);
    _requestFocus();
  }

  void _openAddAction(String nodeId) {
    setState(() {
      _editKind = _ChainEditKind.addAction;
      _editingNodeId = nodeId;
      _editingEventId = null;
      _pickedColor = ref.read(settingsProvider).defaultEventColor;
      _textController.clear();
    });
    _syncEditingFlag(true);
    _requestFocus();
  }

  void _openEditAction(String nodeId, Event event) {
    setState(() {
      _editKind = _ChainEditKind.editAction;
      _editingNodeId = nodeId;
      _editingEventId = event.id;
      _pickedColor = event.color;
      _textController.text = event.title;
      _textController.selection = TextSelection.collapsed(
        offset: _textController.text.length,
      );
    });
    _syncEditingFlag(true);
    _requestFocus();
  }

  Future<void> _commitEditor({
    required bool continueFlow,
    String? overrideText,
  }) async {
    final kind = _editKind;
    if (kind == null) return;

    final rawText = (overrideText ?? _textController.text).trim();
    final axis = ref.read(eventAxisProvider.notifier);
    final repo = ref.read(eventRepositoryProvider);
    final settings = ref.read(settingsProvider);

    switch (kind) {
      case _ChainEditKind.addTrigger:
        if (rawText.isEmpty) {
          setState(_clearEdit);
          return;
        }
        final createdNode = axis.addTrigger(
          widget.day,
          rawText,
          index: _insertIndex,
        );
        if (!mounted) return;
        if (continueFlow) {
          // 建完触发点后，光标自动落入该节点的第 1 条动作输入框
          _openAddAction(createdNode.id);
        } else {
          setState(_clearEdit);
        }

      case _ChainEditKind.renameTrigger:
        final nodeId = _editingNodeId;
        if (nodeId != null) {
          if (rawText.isEmpty) {
            await _deleteTriggerNode(nodeId);
          } else {
            axis.renameTrigger(widget.day, nodeId, rawText);
          }
        }
        if (mounted) setState(_clearEdit);

      case _ChainEditKind.addAction:
        final nodeId = _editingNodeId;
        if (nodeId != null && rawText.isNotEmpty) {
          final resolved = axis.resolveDay(widget.day);
          final nodeIdx = resolved.nodes.indexWhere((n) => n.id == nodeId);
          final existingInNode = nodeIdx >= 0
              ? resolved.nodes[nodeIdx].eventIds.length
              : 0;
          final range = EventAxisNotifier.buildChainEventRange(
            widget.day,
            nodeIdx < 0 ? 0 : nodeIdx,
            resolved.nodes.length,
            existingInNode,
            settings.defaultDurationMinutes,
          );
          final created = Event.create(
            title: rawText,
            startTime: range.start,
            endTime: range.end,
            color: _pickedColor,
          );
          await repo.createEvent(created);
          axis.bindEventToNode(widget.day, nodeId, created.id);
        }
        if (!mounted) return;
        if (continueFlow && rawText.isNotEmpty) {
          setState(() => _textController.clear());
          _requestFocus();
        } else {
          setState(_clearEdit);
        }

      case _ChainEditKind.editAction:
        final eventId = _editingEventId;
        if (eventId != null) {
          final target = widget.events
              .where((e) => e.id == eventId)
              .firstOrNull;
          if (target != null) {
            if (rawText.isEmpty) {
              await _deleteSingleEvent(target);
            } else {
              final updated = target.copyWith(
                title: rawText,
                color: _pickedColor,
              );
              if (updated != target) {
                await repo.updateEvent(updated);
              }
            }
          }
        }
        if (mounted) setState(_clearEdit);
    }
  }

  Future<void> _deleteSingleEvent(Event event) async {
    final repo = ref.read(eventRepositoryProvider);
    final axis = ref.read(eventAxisProvider.notifier);
    final undo = ref.read(undoStackProvider.notifier);
    final bus = ref.read(uiEventBusProvider);

    await repo.deleteEvent(event.id);
    axis.unbindEvent(widget.day, event.id);
    undo.push(UndoAction(before: event));
    bus.emit(ShowSnackEvent(message: '已删除「${event.title}」', canUndo: true));
    if (mounted) setState(_clearEdit);
  }

  Future<void> _deleteTriggerNode(String nodeId) async {
    final axis = ref.read(eventAxisProvider.notifier);
    final repo = ref.read(eventRepositoryProvider);
    final daySnapshot = ref.read(eventAxisProvider).chainDays[formatAxisDateKey(widget.day)];

    final removedNode = axis.deleteTrigger(widget.day, nodeId);
    if (removedNode == null) return;

    final deletedEvents = <Event>[];
    for (final evId in removedNode.eventIds) {
      final ev = widget.events.where((e) => e.id == evId).firstOrNull;
      if (ev != null) {
        deletedEvents.add(ev);
        await repo.deleteEvent(ev.id);
      }
    }

    if (!mounted) return;
    _showDayUndoSnack(
      context,
      message: '已删除触发点「${removedNode.title}」',
      onUndo: () async {
        axis.restoreDay(widget.day, daySnapshot);
        for (final ev in deletedEvents) {
          await repo.restore(ev);
        }
      },
    );
  }

  void _showDayUndoSnack(
    BuildContext context, {
    required String message,
    required Future<void> Function() onUndo,
  }) {
    final messenger = ScaffoldMessenger.of(context);
    final target = UiScale.minTouchTargetOf(context);
    var undone = false;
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
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: Size(target, target),
                  foregroundColor: Theme.of(context).colorScheme.inversePrimary,
                ),
                onPressed: () {
                  if (undone) return;
                  undone = true;
                  messenger.hideCurrentSnackBar();
                  unawaited(onUndo());
                },
                child: const Text('撤销'),
              ),
            ],
          ),
        ),
      );
  }

  Future<void> _openTemplatesSheet() async {
    setState(_clearEdit);
    await showChainTemplatesSheet(
      context: context,
      ref: ref,
      day: widget.day,
      onApplied: (tplName, previousSnapshot) {
        if (!mounted) return;
        _showDayUndoSnack(
          context,
          message: '已套用模板「$tplName」',
          onUndo: () async => ref
              .read(eventAxisProvider.notifier)
              .restoreDay(widget.day, previousSnapshot),
        );
      },
    );
  }

  Future<void> _openNodeMenu(
    TriggerNode node,
    int index,
    int totalCount,
  ) async {
    final target = UiScale.minTouchTargetOf(context);
    final axis = ref.read(eventAxisProvider.notifier);

    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.lg,
          AppConstants.sm,
          AppConstants.lg,
          AppConstants.lg,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppSheetHeader(
                title: '节点「${node.title}」',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              const SizedBox(height: AppConstants.xs),
              ListTile(
                minTileHeight: target,
                leading: const Icon(Icons.vertical_align_top_rounded),
                title: const Text('在上方插入新触发点'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _openAddTrigger(index);
                },
              ),
              ListTile(
                minTileHeight: target,
                leading: const Icon(Icons.vertical_align_bottom_rounded),
                title: const Text('在下方插入新触发点'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _openAddTrigger(index + 1);
                },
              ),
              if (index > 0)
                ListTile(
                  minTileHeight: target,
                  leading: const Icon(Icons.arrow_upward_rounded),
                  title: const Text('整组上移一位'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    axis.moveTrigger(widget.day, node.id, -1);
                  },
                ),
              if (index < totalCount - 1)
                ListTile(
                  minTileHeight: target,
                  leading: const Icon(Icons.arrow_downward_rounded),
                  title: const Text('整组下移一位'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    axis.moveTrigger(widget.day, node.id, 1);
                  },
                ),
              ListTile(
                minTileHeight: target,
                leading: const Icon(Icons.edit_outlined),
                title: const Text('重命名触发点'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _openRenameTrigger(node);
                },
              ),
              ListTile(
                minTileHeight: target,
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: Theme.of(sheetContext).colorScheme.error,
                ),
                title: Text(
                  '删除触发点及旗下动作',
                  style: TextStyle(
                    color: Theme.of(sheetContext).colorScheme.error,
                  ),
                ),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_deleteTriggerNode(node.id));
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openEventMenu(
    TriggerNode node,
    Event event,
    int evIndex,
    int evTotal,
    List<TriggerNode> allNodes,
  ) async {
    final target = UiScale.minTouchTargetOf(context);
    final axis = ref.read(eventAxisProvider.notifier);

    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.lg,
          AppConstants.sm,
          AppConstants.lg,
          AppConstants.lg,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppSheetHeader(
                title: event.title,
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              if (evIndex > 0)
                ListTile(
                  minTileHeight: target,
                  leading: const Icon(Icons.arrow_upward_rounded),
                  title: const Text('上移一位'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    axis.reorderEventInNode(widget.day, node.id, event.id, -1);
                  },
                ),
              if (evIndex < evTotal - 1)
                ListTile(
                  minTileHeight: target,
                  leading: const Icon(Icons.arrow_downward_rounded),
                  title: const Text('下移一位'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    axis.reorderEventInNode(widget.day, node.id, event.id, 1);
                  },
                ),
              for (final other in allNodes)
                if (other.id != node.id)
                  ListTile(
                    minTileHeight: target,
                    leading: const Icon(Icons.drive_file_move_outline),
                    title: Text('移至「${other.title}」'),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      axis.moveEventToNode(
                        widget.day,
                        node.id,
                        other.id,
                        event.id,
                      );
                    },
                  ),
              ListTile(
                minTileHeight: target,
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: Theme.of(sheetContext).colorScheme.error,
                ),
                title: Text(
                  '删除动作',
                  style: TextStyle(
                    color: Theme.of(sheetContext).colorScheme.error,
                  ),
                ),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_deleteSingleEvent(event));
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickNodeForUnboundEvent(
    Event event,
    List<TriggerNode> nodes,
  ) async {
    final target = UiScale.minTouchTargetOf(context);
    final axis = ref.read(eventAxisProvider.notifier);

    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.lg,
          AppConstants.sm,
          AppConstants.lg,
          AppConstants.lg,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppSheetHeader(
                title: '将「${event.title}」归入触发点',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              for (final n in nodes)
                ListTile(
                  minTileHeight: target,
                  leading: const Icon(Icons.radio_button_checked_rounded),
                  title: Text(n.title),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    axis.bindEventToNode(widget.day, n.id, event.id);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final axisState = ref.watch(eventAxisProvider);
    final activeNodeId = ref.watch(activeChainNodeIdProvider);
    final dayData = ref.read(eventAxisProvider.notifier).resolveDay(widget.day);
    final nodes = dayData.nodes;
    final tokens = context.timelineTokens;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final minTarget = UiScale.minTouchTargetOf(context);

    final showOnlyUnassigned = activeNodeId == kChainUnassignedFilterId;
    final focusedNode = (!showOnlyUnassigned && activeNodeId != null)
        ? nodes.where((n) => n.id == activeNodeId).firstOrNull
        : null;
    final visibleNodes = showOnlyUnassigned
        ? const <TriggerNode>[]
        : (focusedNode != null ? <TriggerNode>[focusedNode] : nodes);
    final isFocusedMode = showOnlyUnassigned || focusedNode != null;

    final eventsById = <String, Event>{
      for (final e in widget.events) e.id: e,
    };
    final boundEventIds = <String>{};
    final nodeEventsMap = <String, List<Event>>{};
    var boundTotal = 0;
    var boundDone = 0;

    for (final n in nodes) {
      final list = <Event>[];
      for (final id in n.eventIds) {
        final ev = eventsById[id];
        if (ev != null) {
          list.add(ev);
          boundEventIds.add(id);
          boundTotal++;
          if (axisState.doneEventIds.contains(id)) boundDone++;
        }
      }
      nodeEventsMap[n.id] = list;
    }

    final unboundEvents = widget.events
        .where((e) => !boundEventIds.contains(e.id))
        .toList(growable: false);

    // 确定“当前进行中”节点：首个含未完成事件的节点，或首个空节点
    var activeIdx = nodes.indexWhere((n) {
      final list = nodeEventsMap[n.id] ?? const <Event>[];
      return list.any((e) => !axisState.doneEventIds.contains(e.id));
    });
    if (activeIdx < 0) {
      activeIdx = nodes.indexWhere(
        (n) => (nodeEventsMap[n.id] ?? const <Event>[]).isEmpty,
      );
    }

    return Stack(
      children: <Widget>[
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () {
            if (_isEditing) unawaited(_commitEditor(continueFlow: false));
          },
          child: ListView(
            key: const Key('behaviorChainList'),
            padding: EdgeInsets.fromLTRB(
              AppConstants.md,
              AppConstants.sm,
              AppConstants.md,
              _isEditing ? 168 : AppConstants.xl * 3,
            ),
            children: <Widget>[
              // 顶部摘要与专属模板库按钮
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '${nodes.length} 个触发点 · $boundTotal 个动作'
                      '${boundTotal > 0 ? '（$boundDone/$boundTotal）' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelMedium?.copyWith(
                        color: tokens.axisLabel,
                        fontFeatures: AppTextStyles.tabularFigures,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppConstants.sm),
                  OutlinedButton.icon(
                    key: const Key('openChainTemplatesBtn'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size(minTarget, minTarget),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppConstants.md,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _openTemplatesSheet,
                    icon: const Icon(Icons.bookmarks_outlined, size: 18),
                    label: const Text('模板'),
                  ),
                ],
              ),
              const SizedBox(height: AppConstants.sm),

              // 跨日沿用昨日触发点提示横幅
              if (dayData.inheritedFromDateKey != null) ...<Widget>[
                AppSurfaceCard(
                  key: const Key('inheritedBanner'),
                  color: scheme.surface,
                  borderRadius: 12,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppConstants.md,
                    vertical: AppConstants.xs,
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.history_rounded,
                        size: 16,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: AppConstants.sm),
                      Expanded(
                        child: Text(
                          '已默认沿用 ${formatAxisDateLabel(dayData.inheritedFromDateKey!)} 的触发点骨架',
                          style: textTheme.labelMedium?.copyWith(
                            color: tokens.axisLabel,
                          ),
                        ),
                      ),
                      TextButton(
                        key: const Key('bannerChangeTemplateBtn'),
                        style: TextButton.styleFrom(
                          minimumSize: Size(minTarget, minTarget),
                        ),
                        onPressed: _openTemplatesSheet,
                        child: const Text('换模板'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppConstants.sm),
              ],

              // 触发点链条
              for (int i = 0; i < visibleNodes.length; i++) ...<Widget>[
                () {
                  final node = visibleNodes[i];
                  final origIndex = nodes.indexOf(node);
                  return _buildNodeSection(
                    context: context,
                    node: node,
                    index: origIndex < 0 ? i : origIndex,
                    totalNodes: nodes.length,
                    nodeEvents: nodeEventsMap[node.id] ?? const <Event>[],
                    doneIds: axisState.doneEventIds,
                    isActive: (origIndex < 0 ? i : origIndex) == activeIdx,
                    minTarget: minTarget,
                    allNodes: nodes,
                  );
                }(),
                if (!isFocusedMode && i < visibleNodes.length - 1)
                  (_editKind == _ChainEditKind.addTrigger &&
                          _insertIndex == i + 1)
                      ? _buildTriggerInlineEditor(
                          key: ValueKey<String>('midTriggerEd-$i'),
                          hint: '在此处插入触发点…',
                          minTarget: minTarget,
                          onCancel: () => setState(_clearEdit),
                        )
                      : _buildMidInsertTrigger(i + 1, minTarget),
              ],

              // 链尾常驻主入口：添加触发点
              if (!isFocusedMode) ...<Widget>[
                const SizedBox(height: AppConstants.xs),
                if (_editKind == _ChainEditKind.addTrigger &&
                    _insertIndex == nodes.length)
                  _buildTriggerInlineEditor(
                    key: const Key('tailTriggerEditor'),
                    hint: '在什么行为之后…',
                    minTarget: minTarget,
                    onCancel: () => setState(_clearEdit),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(left: 24),
                    child: InkWell(
                      key: const Key('chainAddTriggerBtn'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _openAddTrigger(nodes.length),
                      child: Container(
                        constraints: BoxConstraints(
                          minHeight: math.max(48.0, minTarget),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppConstants.md,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: scheme.outlineVariant,
                            width: 1,
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.add_circle_outline_rounded,
                              size: 18,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: AppConstants.sm),
                            Flexible(
                              child: Text(
                                '添加触发点',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],

              // 未归入触发点的日程（确保与刻度轴、时段完全互通）
              if (focusedNode == null &&
                  (unboundEvents.isNotEmpty || showOnlyUnassigned)) ...<Widget>[
                const SizedBox(height: AppConstants.lg),
                AppSectionHeader('未归入触发点的日程（${unboundEvents.length}）'),
                if (unboundEvents.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppConstants.md,
                    ),
                    child: Text(
                      '今日暂无未归入触发点的独立日程',
                      style: textTheme.bodyMedium?.copyWith(
                        color: tokens.axisLabel,
                      ),
                    ),
                  )
                else
                  for (final ev in unboundEvents) ...<Widget>[
                    _buildActionCard(
                      context: context,
                      event: ev,
                      node: null,
                      evIndex: 0,
                      evTotal: 1,
                      allNodes: nodes,
                      done: axisState.doneEventIds.contains(ev.id),
                      minTarget: minTarget,
                    ),
                    const SizedBox(height: 6),
                  ],
              ],
            ],
          ),
        ),
        if (_isEditing)
          _ChainInlineBar(
            editKind: _editKind!,
            pickedColor: _pickedColor,
            minTarget: minTarget,
            onQuickTrigger: (title) => unawaited(
              _commitEditor(continueFlow: true, overrideText: title),
            ),
            onPickColor: (argb) {
              setState(() => _pickedColor = argb);
              if (_editKind == _ChainEditKind.editAction &&
                  _editingEventId != null) {
                final target = widget.events
                    .where((e) => e.id == _editingEventId)
                    .firstOrNull;
                if (target != null) {
                  unawaited(
                    ref
                        .read(eventRepositoryProvider)
                        .updateEvent(target.copyWith(color: argb)),
                  );
                }
              }
            },
            onDone: () => unawaited(_commitEditor(continueFlow: false)),
          ),
      ],
    );
  }

  Widget _buildNodeSection({
    required BuildContext context,
    required TriggerNode node,
    required int index,
    required int totalNodes,
    required List<Event> nodeEvents,
    required Set<String> doneIds,
    required bool isActive,
    required double minTarget,
    required List<TriggerNode> allNodes,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = context.timelineTokens;
    final textTheme = Theme.of(context).textTheme;
    final doneCount = nodeEvents.where((e) => doneIds.contains(e.id)).length;
    final isDone = nodeEvents.isNotEmpty && doneCount == nodeEvents.length;
    final isRenaming =
        _editKind == _ChainEditKind.renameTrigger && _editingNodeId == node.id;

    final axisColor = isDone ? scheme.primary : tokens.trackBorder;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // 左侧 24dp 轴线与锚点圆点
          SizedBox(
            width: 24,
            child: Column(
              children: <Widget>[
                const SizedBox(height: 14),
                Container(
                  width: isDone ? 16 : 12,
                  height: isDone ? 16 : 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: (isDone || isActive)
                        ? scheme.primary
                        : scheme.surfaceContainerLowest,
                    border: Border.all(
                      color: (isDone || isActive)
                          ? scheme.primary
                          : tokens.axisLabel,
                      width: 2,
                    ),
                    boxShadow: isActive && !isDone
                        ? <BoxShadow>[
                            BoxShadow(
                              color: scheme.primaryContainer,
                              spreadRadius: 4,
                            ),
                          ]
                        : null,
                  ),
                  child: isDone
                      ? Icon(
                          Icons.check_rounded,
                          size: 11,
                          color: scheme.onPrimary,
                        )
                      : null,
                ),
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.only(top: 4),
                    color: axisColor,
                  ),
                ),
              ],
            ),
          ),
          // 右侧触发点卡片与旗下动作卡片
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppSurfaceCard(
                  color: isRenaming
                      ? scheme.primaryContainer.withValues(alpha: 0.45)
                      : scheme.surface,
                  borderRadius: 10,
                  padding: const EdgeInsets.only(left: 10, right: 2),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: math.max(48.0, minTarget),
                    ),
                    child: isRenaming
                        ? Row(
                            children: <Widget>[
                              Expanded(
                                child: TextField(
                                  key: Key('renameTriggerInput-${node.id}'),
                                  controller: _textController,
                                  focusNode: _focusNode,
                                  textInputAction: TextInputAction.done,
                                  style: textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                  decoration: const InputDecoration(
                                    hintText: '在什么行为之后…',
                                    filled: false,
                                    border: InputBorder.none,
                                    isDense: true,
                                  ),
                                  onSubmitted: (_) => unawaited(
                                    _commitEditor(continueFlow: false),
                                  ),
                                ),
                              ),
                              TextButton(
                                style: TextButton.styleFrom(
                                  minimumSize: Size(minTarget, minTarget),
                                  foregroundColor: scheme.error,
                                ),
                                onPressed: () =>
                                    unawaited(_deleteTriggerNode(node.id)),
                                child: const Text('删除'),
                              ),
                            ],
                          )
                        : Row(
                            children: <Widget>[
                              Expanded(
                                child: InkWell(
                                  key: ValueKey<String>(
                                    'triggerTitle-${node.id}',
                                  ),
                                  onTap: () => _openRenameTrigger(node),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                    child: Text(
                                      node.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.bodyMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: isDone
                                            ? tokens.axisLabel
                                            : scheme.onSurface,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              InkWell(
                                key: ValueKey<String>(
                                  'triggerBadge-${node.id}',
                                ),
                                borderRadius: BorderRadius.circular(999),
                                onTap: () => ref
                                    .read(eventAxisProvider.notifier)
                                    .toggleCollapsed(widget.day, node.id),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: (isDone || isActive)
                                        ? scheme.primaryContainer
                                        : scheme.surfaceContainerHigh,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Text(
                                        isDone
                                            ? '已完成 $doneCount/${nodeEvents.length}'
                                            : (nodeEvents.isNotEmpty
                                                  ? '$doneCount/${nodeEvents.length}'
                                                  : '待添加'),
                                        style: AppTextStyles.axisTick.copyWith(
                                          color: (isDone || isActive)
                                              ? scheme.onPrimaryContainer
                                              : tokens.axisLabel,
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      Icon(
                                        node.collapsed
                                            ? Icons.chevron_right_rounded
                                            : Icons.expand_more_rounded,
                                        size: 16,
                                        color: (isDone || isActive)
                                            ? scheme.onPrimaryContainer
                                            : tokens.axisLabel,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              IconButton(
                                key: ValueKey<String>('nodeMenu-${node.id}'),
                                tooltip: '节点操作',
                                style: IconButton.styleFrom(
                                  minimumSize: Size(minTarget, minTarget),
                                ),
                                onPressed: () =>
                                    _openNodeMenu(node, index, totalNodes),
                                icon: Icon(
                                  Icons.more_vert_rounded,
                                  size: 18,
                                  color: tokens.axisLabel,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
                if (!node.collapsed) ...<Widget>[
                  const SizedBox(height: 6),
                  for (int eIdx = 0; eIdx < nodeEvents.length; eIdx++) ...<Widget>[
                    _buildActionCard(
                      context: context,
                      event: nodeEvents[eIdx],
                      node: node,
                      evIndex: eIdx,
                      evTotal: nodeEvents.length,
                      allNodes: allNodes,
                      done: doneIds.contains(nodeEvents[eIdx].id),
                      minTarget: minTarget,
                    ),
                    const SizedBox(height: 6),
                  ],
                  if (_editKind == _ChainEditKind.addAction &&
                      _editingNodeId == node.id)
                    _buildActionInlineEditor(node.id, minTarget)
                  else
                    InkWell(
                      key: ValueKey<String>('addAction-${node.id}'),
                      borderRadius: BorderRadius.circular(AppRadius.event),
                      onTap: () => _openAddAction(node.id),
                      child: Container(
                        constraints: BoxConstraints(
                          minHeight: math.max(44.0, minTarget),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppConstants.md,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(AppRadius.event),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.add_rounded,
                              size: 16,
                              color: tokens.axisLabel,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '添加动作…',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelMedium?.copyWith(
                                  color: tokens.axisLabel,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 4),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionCard({
    required BuildContext context,
    required Event event,
    required TriggerNode? node,
    required int evIndex,
    required int evTotal,
    required List<TriggerNode> allNodes,
    required bool done,
    required double minTarget,
  }) {
    final dark = context.isDark;
    final scheme = Theme.of(context).colorScheme;
    final base = Color(event.color);
    final isEditingThis =
        _editKind == _ChainEditKind.editAction && _editingEventId == event.id;

    if (isEditingThis) {
      return Container(
        key: ValueKey<String>('editActionCard-${event.id}'),
        constraints: BoxConstraints(minHeight: math.max(48.0, minTarget)),
        padding: const EdgeInsets.symmetric(horizontal: AppConstants.sm),
        decoration: BoxDecoration(
          color: scheme.primaryContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(AppRadius.event),
          border: Border.all(color: scheme.primary, width: 1.5),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                key: const Key('chainActionInput'),
                controller: _textController,
                focusNode: _focusNode,
                textInputAction: TextInputAction.done,
                style: Theme.of(context).textTheme.bodyMedium,
                decoration: const InputDecoration(
                  hintText: '要做什么…',
                  filled: false,
                  border: InputBorder.none,
                  isDense: true,
                ),
                onSubmitted: (_) =>
                    unawaited(_commitEditor(continueFlow: false)),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
                foregroundColor: scheme.error,
              ),
              onPressed: () => unawaited(_deleteSingleEvent(event)),
              child: const Text('删除'),
            ),
          ],
        ),
      );
    }

    final fill = EventBlockStyle.fill(base, dark: dark);
    final ring = EventBlockStyle.ring(base, dark: dark);
    final stripe = EventBlockStyle.stripe(base, dark: dark);
    final titleColor = EventBlockStyle.titleColor(base, dark: dark);
    final metaColor = EventBlockStyle.metaColor(base, dark: dark);

    return Opacity(
      opacity: done ? (dark ? 0.85 : 0.72) : 1.0,
      child: DecoratedBox(
        key: ValueKey<String>('chainEvent-${event.id}'),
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
                constraints: BoxConstraints(
                  minHeight: math.max(48.0, minTarget),
                ),
                child: Padding(
                  padding: const EdgeInsets.only(left: 4, right: 2),
                  child: Row(
                    children: <Widget>[
                      IconButton(
                        key: ValueKey<String>('chainCheck-${event.id}'),
                        tooltip: done ? '标记未完成' : '标记完成',
                        style: IconButton.styleFrom(
                          minimumSize: Size(minTarget, minTarget),
                          padding: EdgeInsets.zero,
                        ),
                        onPressed: () => ref
                            .read(eventAxisProvider.notifier)
                            .toggleEventDone(event.id),
                        icon: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: done
                                ? (dark
                                      ? Colors.white.withValues(alpha: 0.28)
                                      : scheme.primary)
                                : Colors.transparent,
                            border: Border.all(
                              color: done
                                  ? (dark ? Colors.white : scheme.primary)
                                  : titleColor.withValues(alpha: 0.55),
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
                        child: InkWell(
                          onTap: () {
                            if (node != null) _openEditAction(node.id, event);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  event.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.w500,
                                        color: titleColor,
                                        decoration: done
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                ),
                                if (node == null)
                                  Text(
                                    '${TimeUtils.hhmm(event.startTime)} – ${TimeUtils.hhmm(event.endTime)}',
                                    style: AppTextStyles.axisTick.copyWith(
                                      color: metaColor,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (node != null) ...<Widget>[
                        IconButton(
                          key: ValueKey<String>('chainColor-${event.id}'),
                          tooltip: '切换色标',
                          style: IconButton.styleFrom(
                            minimumSize: Size(minTarget, minTarget),
                          ),
                          onPressed: () {
                            final curIdx = AppColors.eventPaletteArgb.indexOf(
                              event.color,
                            );
                            final nextColor =
                                AppColors.eventPaletteArgb[(curIdx + 1) %
                                    AppColors.eventPaletteArgb.length];
                            unawaited(
                              ref
                                  .read(eventRepositoryProvider)
                                  .updateEvent(event.copyWith(color: nextColor)),
                            );
                          },
                          icon: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: base,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.9),
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          key: ValueKey<String>('chainEvMenu-${event.id}'),
                          tooltip: '更多操作',
                          style: IconButton.styleFrom(
                            minimumSize: Size(minTarget, minTarget),
                          ),
                          onPressed: () => _openEventMenu(
                            node,
                            event,
                            evIndex,
                            evTotal,
                            allNodes,
                          ),
                          icon: Icon(
                            Icons.more_horiz_rounded,
                            size: 18,
                            color: metaColor,
                          ),
                        ),
                      ] else if (allNodes.isNotEmpty)
                        TextButton(
                          key: ValueKey<String>('bindUnbound-${event.id}'),
                          style: TextButton.styleFrom(
                            minimumSize: Size(minTarget, minTarget),
                            foregroundColor: titleColor,
                          ),
                          onPressed: () =>
                              _pickNodeForUnboundEvent(event, allNodes),
                          child: const Text('归入节点'),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActionInlineEditor(String nodeId, double minTarget) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: ValueKey<String>('addActionEditor-$nodeId'),
      constraints: BoxConstraints(minHeight: math.max(48.0, minTarget)),
      padding: const EdgeInsets.symmetric(horizontal: AppConstants.md),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppRadius.event),
        border: Border.all(color: scheme.primary, width: 1.5),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: TextField(
              key: const Key('chainActionInput'),
              controller: _textController,
              focusNode: _focusNode,
              textInputAction: TextInputAction.done,
              style: Theme.of(context).textTheme.bodyMedium,
              decoration: const InputDecoration(
                hintText: '写下接下来要做的动作…',
                filled: false,
                border: InputBorder.none,
                isDense: true,
              ),
              onSubmitted: (_) => unawaited(_commitEditor(continueFlow: true)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMidInsertTrigger(int insertIndex, double minTarget) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = context.timelineTokens;
    return Row(
      children: <Widget>[
        SizedBox(
          width: 24,
          height: 24,
          child: Center(
            child: Container(width: 2, height: 24, color: tokens.trackBorder),
          ),
        ),
        InkWell(
          key: ValueKey<String>('midInsert-$insertIndex'),
          borderRadius: BorderRadius.circular(999),
          onTap: () => _openAddTrigger(insertIndex),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.add_rounded, size: 14, color: scheme.primary),
                const SizedBox(width: 2),
                Text(
                  '插入触发点',
                  style: AppTextStyles.axisTick.copyWith(color: scheme.primary),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTriggerInlineEditor({
    required Key key,
    required String hint,
    required double minTarget,
    required VoidCallback onCancel,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 24, top: 4, bottom: 4),
      child: Container(
        key: key,
        constraints: BoxConstraints(minHeight: math.max(48.0, minTarget)),
        padding: const EdgeInsets.symmetric(horizontal: AppConstants.sm),
        decoration: BoxDecoration(
          color: scheme.primaryContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: scheme.primary, width: 1.5),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                key: const Key('chainTriggerInput'),
                controller: _textController,
                focusNode: _focusNode,
                textInputAction: TextInputAction.done,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                decoration: InputDecoration(
                  hintText: hint,
                  filled: false,
                  border: InputBorder.none,
                  isDense: true,
                ),
                onSubmitted: (_) =>
                    unawaited(_commitEditor(continueFlow: true)),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
              ),
              onPressed: onCancel,
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChainInlineBar extends StatelessWidget {
  const _ChainInlineBar({
    required this.editKind,
    required this.pickedColor,
    required this.minTarget,
    required this.onQuickTrigger,
    required this.onPickColor,
    required this.onDone,
  });

  final _ChainEditKind editKind;
  final int pickedColor;
  final double minTarget;
  final ValueChanged<String> onQuickTrigger;
  final ValueChanged<int> onPickColor;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shadows = context.dragShadows;
    final isTrigger =
        editKind == _ChainEditKind.addTrigger ||
        editKind == _ChainEditKind.renameTrigger;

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
              if (isTrigger)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      for (final label
                          in EventAxisState.quickTriggers) ...<Widget>[
                        ActionChip(
                          key: ValueKey<String>('quickTrigger-$label'),
                          label: Text(
                            label,
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                          onPressed: () => onQuickTrigger(label),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                )
              else
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      for (final argb
                          in AppColors.eventPaletteArgb) ...<Widget>[
                        GestureDetector(
                          onTap: () => onPickColor(argb),
                          child: Container(
                            width: 28,
                            height: 28,
                            margin: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Color(argb),
                              border: Border.all(
                                color: pickedColor == argb
                                    ? scheme.onSurface
                                    : Colors.transparent,
                                width: 2.5,
                              ),
                            ),
                          ),
                        ),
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
                      isTrigger ? '点快捷触发点或回车，自动续写动作' : '回车连写下一条动作',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: context.timelineTokens.axisLabel,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const Key('chainInlineDoneBtn'),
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

/// 专属「行为链模板库」底部弹层。
Future<void> showChainTemplatesSheet({
  required BuildContext context,
  required WidgetRef ref,
  required DateTime day,
  required void Function(String templateName, ChainDayData? previousSnapshot)
  onApplied,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (sheetContext) => _ChainTemplatesSheet(
      day: day,
      onApplied: (name, snap) {
        Navigator.of(sheetContext).pop();
        onApplied(name, snap);
      },
    ),
  );
}

class _ChainTemplatesSheet extends ConsumerStatefulWidget {
  const _ChainTemplatesSheet({required this.day, required this.onApplied});

  final DateTime day;
  final void Function(String templateName, ChainDayData? previousSnapshot)
  onApplied;

  @override
  ConsumerState<_ChainTemplatesSheet> createState() =>
      _ChainTemplatesSheetState();
}

class _ChainTemplatesSheetState extends ConsumerState<_ChainTemplatesSheet> {
  final _nameController = TextEditingController();

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final axisState = ref.watch(eventAxisProvider);
    final axis = ref.read(eventAxisProvider.notifier);
    final curNodes = axis.resolveDay(widget.day).nodes;
    final minTarget = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.92,
        builder: (context, scrollController) => ListView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(
            AppConstants.lg,
            AppConstants.sm,
            AppConstants.lg,
            AppConstants.xl,
          ),
          children: <Widget>[
            AppSheetHeader(
              title: '行为链模板库',
              onClose: () => Navigator.of(context).pop(),
            ),
            const SizedBox(height: AppConstants.sm),
            AppSurfaceCard(
              color: scheme.surfaceContainerLowest,
              borderRadius: 12,
              padding: const EdgeInsets.all(AppConstants.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    '将 ${TimeUtils.monthDay(widget.day)} 的触发点骨架（${curNodes.length} 个节点）存为新模板',
                    style: textTheme.labelMedium?.copyWith(
                      color: context.timelineTokens.axisLabel,
                    ),
                  ),
                  const SizedBox(height: AppConstants.sm),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          key: const Key('newTemplateNameInput'),
                          controller: _nameController,
                          maxLength: 20,
                          decoration: const InputDecoration(
                            hintText: '输入模板名称，例如：考试周冲刺',
                            counterText: '',
                          ),
                        ),
                      ),
                      const SizedBox(width: AppConstants.sm),
                      FilledButton(
                        key: const Key('saveTemplateBtn'),
                        style: FilledButton.styleFrom(
                          minimumSize: Size(minTarget, minTarget),
                        ),
                        onPressed: curNodes.isEmpty
                            ? null
                            : () {
                                final saved = axis.saveCurrentAsTemplate(
                                  widget.day,
                                  _nameController.text,
                                );
                                if (saved != null) {
                                  _nameController.clear();
                                }
                              },
                        child: const Text('保存'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppConstants.md),
            for (final tpl in axisState.templates) ...<Widget>[
              AppSurfaceCard(
                key: ValueKey<String>('templateCard-${tpl.id}'),
                color: scheme.surfaceContainerLowest,
                borderRadius: 12,
                padding: const EdgeInsets.all(AppConstants.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Row(
                            children: <Widget>[
                              Flexible(
                                child: Text(
                                  tpl.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: AppConstants.sm),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${tpl.builtin ? '内置' : '自定义'} · ${tpl.triggers.length} 节点',
                                  style: AppTextStyles.axisTick.copyWith(
                                    color: context.timelineTokens.axisLabel,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!tpl.builtin)
                          TextButton(
                            key: ValueKey<String>('deleteTpl-${tpl.id}'),
                            style: TextButton.styleFrom(
                              minimumSize: Size(minTarget, minTarget),
                              foregroundColor: scheme.error,
                            ),
                            onPressed: () => axis.deleteTemplate(tpl.id),
                            child: const Text('删除'),
                          ),
                      ],
                    ),
                    const SizedBox(height: AppConstants.sm),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        for (final title in tpl.triggers)
                          Chip(
                            label: Text(
                              title,
                              style: textTheme.labelMedium,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                    const SizedBox(height: AppConstants.sm),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: FilledButton.tonal(
                            key: ValueKey<String>('applyReplace-${tpl.id}'),
                            style: FilledButton.styleFrom(
                              minimumSize: Size(minTarget, minTarget),
                            ),
                            onPressed: () {
                              final snap = axis.applyTemplate(
                                widget.day,
                                tpl.id,
                                replace: true,
                              );
                              widget.onApplied(tpl.name, snap);
                            },
                            child: const Text('替换当天骨架'),
                          ),
                        ),
                        const SizedBox(width: AppConstants.sm),
                        Expanded(
                          child: OutlinedButton(
                            key: ValueKey<String>('applyAppend-${tpl.id}'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: Size(minTarget, minTarget),
                            ),
                            onPressed: () {
                              final snap = axis.applyTemplate(
                                widget.day,
                                tpl.id,
                                replace: false,
                              );
                              widget.onApplied(tpl.name, snap);
                            },
                            child: const Text('追加到末尾'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppConstants.sm),
            ],
          ],
        ),
      ),
    );
  }
}
