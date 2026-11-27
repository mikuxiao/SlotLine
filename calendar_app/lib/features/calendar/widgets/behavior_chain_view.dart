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
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import 'event_block.dart';
import 'inline_input_card.dart';

/// 视图三：「行为链」贯穿细线专注视图（参照 `code_artifact.html` 方案 A）：
/// - 左侧 `52dp` 时间/引导轴贯穿全部触发点节点与动作卡片，触发点头部采用圆点 + 标题 + 贯穿 1dp 横线 + 完成统计；
/// - 触发点（阶段骨架）增删改排与模板库独占留在左侧弹性拉出面板（[InteractiveSwipeNodeDeck]），主页面不铺陈节点管理按钮；
/// - 取消右滑完成，保留左侧圆圈点击完成与长按整理模式；全区域右滑无冲突呼出左侧面板；
/// - 卡片视觉与刻度时间轴完全统一（8dp 圆角、默认蓝 + 6 核心色手调莫兰迪浅底、3dp 色条、同色选中加强边框）；
/// - 单击待办立即原位选中出光标并唤起软键盘，支持回车/失焦自动保存；
/// - 每个触发点底部常驻「添加动作…」占位行，支持零跳变原位输入、回车连写与失焦静默创建；
/// - 长按待办进入整理模式，支持多选批量完成/移动/删除与同级 `ReorderableListView` 拖把排序。
class BehaviorChainView extends ConsumerStatefulWidget {
  const BehaviorChainView({
    super.key,
    required this.day,
    required this.events,
    this.onOpenDeck,
  });

  final DateTime day;
  final List<Event> events;
  final VoidCallback? onOpenDeck;

  @override
  ConsumerState<BehaviorChainView> createState() => _BehaviorChainViewState();
}

class _BehaviorChainViewState extends ConsumerState<BehaviorChainView> {
  static const double _cardRadius = AppConstants.blockRadius;

  final _textController = TextEditingController();
  final _focusNode = FocusNode();
  final _activeEditorKey = GlobalKey();

  bool _isAddingAction = false;
  String? _editingNodeId;
  String? _editingEventId;
  late int _pickedColor = ref.read(settingsProvider).defaultEventColor;

  String? _batchNodeId;
  final Set<String> _selectedBatchIds = <String>{};

  bool _hasEverFocused = false;
  bool _isCommitting = false;

  bool get _isEditing => _isAddingAction || _editingEventId != null;
  bool get _isBatchMode => _batchNodeId != null;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant BehaviorChainView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!TimeUtils.isSameDay(oldWidget.day, widget.day)) {
      _clearEditorState();
      _exitBatchMode();
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _syncBlockingFlag(false);
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _syncBlockingFlag(bool active) {
    if (!mounted) return;
    Future<void>.microtask(() {
      if (mounted) {
        ref.read(axisInlineEditingProvider.notifier).state = active;
      }
    });
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus) {
      _hasEverFocused = true;
      return;
    }
    if (!_hasEverFocused || !_isEditing || _isCommitting) {
      return;
    }
    Future<void>.microtask(() {
      if (!mounted || !_isEditing || _focusNode.hasFocus || _isCommitting) {
        return;
      }
      unawaited(_commitEditor(continueFlow: false));
    });
  }

  void _clearEditorState() {
    _isAddingAction = false;
    _editingNodeId = null;
    _editingEventId = null;
    _hasEverFocused = false;
    _textController.clear();
    _syncBlockingFlag(_isBatchMode);
  }

  void _exitBatchMode() {
    _batchNodeId = null;
    _selectedBatchIds.clear();
    _syncBlockingFlag(_isEditing);
  }

  void _requestFocus({bool ensureVisible = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isEditing) return;
      _focusNode.requestFocus();
      if (ensureVisible) {
        final scrollDuration = AppMotion.resolve(context, AppMotion.medium);
        Future<void>.delayed(const Duration(milliseconds: 100), () {
          final ctx = _activeEditorKey.currentContext;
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

  Future<void> _openAddAction(String nodeId) async {
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    if (_isEditing) {
      await _commitEditor(continueFlow: false);
      if (!mounted) return;
    }
    if (_isBatchMode) {
      setState(_exitBatchMode);
    }
    setState(() {
      _isAddingAction = true;
      _editingNodeId = nodeId;
      _editingEventId = null;
      _pickedColor = ref.read(settingsProvider).defaultEventColor;
      _hasEverFocused = false;
      _textController.clear();
    });
    _syncBlockingFlag(true);
    _requestFocus(ensureVisible: true);
  }

  Future<void> _openEditAction(String? nodeId, Event event) async {
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    if (_isEditing && _editingEventId == event.id) return;
    if (_isEditing) {
      await _commitEditor(continueFlow: false);
      if (!mounted) return;
    }
    if (_isBatchMode) {
      setState(_exitBatchMode);
    }
    setState(() {
      _isAddingAction = false;
      _editingNodeId = nodeId;
      _editingEventId = event.id;
      _pickedColor = event.color;
      _hasEverFocused = false;
      _textController.text = event.title;
      _textController.selection = TextSelection.collapsed(
        offset: _textController.text.length,
      );
    });
    _syncBlockingFlag(true);
    _requestFocus(ensureVisible: true);
  }

  Future<Event?> _commitEditor({required bool continueFlow}) async {
    if (!_isEditing || _isCommitting) return null;
    _isCommitting = true;
    try {
      final rawText = _textController.text.trim();
      final axis = ref.read(eventAxisProvider.notifier);
      final repo = ref.read(eventRepositoryProvider);
      final settings = ref.read(settingsProvider);

      if (_isAddingAction) {
        final nodeId = _editingNodeId;
        Event? created;
        if (nodeId != null && rawText.isNotEmpty) {
          final resolved = axis.resolveDay(widget.day);
          final activeNodes = resolved.activeNodes;
          final nodeIdx = activeNodes.indexWhere((n) => n.id == nodeId);
          final existingInNode = nodeIdx >= 0
              ? activeNodes[nodeIdx].eventIds.length
              : 0;
          final range = EventAxisNotifier.buildChainEventRange(
            widget.day,
            nodeIdx < 0 ? 0 : nodeIdx,
            activeNodes.length,
            existingInNode,
            settings.defaultDurationMinutes,
          );
          created = Event.create(
            title: rawText,
            startTime: range.start,
            endTime: range.end,
            color: _pickedColor,
          );
          await repo.createEvent(created);
          axis.bindEventToNode(widget.day, nodeId, created.id);
        }
        if (!mounted) return created;
        if (continueFlow && rawText.isNotEmpty) {
          setState(() {
            _textController.clear();
          });
          _requestFocus(ensureVisible: true);
        } else {
          setState(_clearEditorState);
        }
        return created;
      }

      final eventId = _editingEventId;
      Event? result;
      if (eventId != null) {
        final target = widget.events
            .where((e) => e.id == eventId)
            .firstOrNull;
        if (target != null) {
          if (rawText.isNotEmpty && rawText != target.title) {
            final updated = target.copyWith(
              title: rawText,
              color: _pickedColor,
            );
            await repo.updateEvent(updated);
            result = updated;
          } else if (_pickedColor != target.color) {
            final updated = target.copyWith(color: _pickedColor);
            await repo.updateEvent(updated);
            result = updated;
          } else {
            result = target;
          }
        }
      }
      if (mounted) {
        setState(_clearEditorState);
      }
      return result;
    } finally {
      _isCommitting = false;
    }
  }

  void _showChainSnack(
    BuildContext context, {
    required String message,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final messenger = ScaffoldMessenger.of(context);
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
                    onAction();
                  },
                  child: Text(actionLabel),
                ),
            ],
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
                title: '将「${event.title}」归入触发点',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              for (final n in nodes)
                ListTile(
                  minTileHeight: target,
                  leading: const Icon(Icons.bolt_rounded),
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

  Future<void> _batchMoveSelected(List<TriggerNode> allNodes) async {
    if (_selectedBatchIds.isEmpty || allNodes.isEmpty) return;
    final target = UiScale.minTouchTargetOf(context);
    final chosenId = await showModalBottomSheet<String>(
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
                title: '移动 ${_selectedBatchIds.length} 项到触发点',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              for (final n in allNodes)
                ListTile(
                  key: ValueKey<String>('batchMoveTarget-${n.id}'),
                  minTileHeight: target,
                  leading: const Icon(Icons.drive_file_move_outline),
                  title: Text(n.title),
                  onTap: () => Navigator.of(sheetContext).pop(n.id),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || chosenId == null) return;
    ref
        .read(eventAxisProvider.notifier)
        .moveEventsToNode(widget.day, chosenId, _selectedBatchIds);
    setState(_exitBatchMode);
  }

  Future<void> _batchToggleDone(Set<String> doneIds) async {
    if (_selectedBatchIds.isEmpty) return;
    final axis = ref.read(eventAxisProvider.notifier);
    final allDone = _selectedBatchIds.every(doneIds.contains);
    for (final id in _selectedBatchIds) {
      axis.setEventDone(id, !allDone);
    }
    setState(_exitBatchMode);
  }

  Future<void> _batchDeleteSelected() async {
    if (_selectedBatchIds.isEmpty) return;
    final repo = ref.read(eventRepositoryProvider);
    final axis = ref.read(eventAxisProvider.notifier);
    final toDelete = widget.events
        .where((e) => _selectedBatchIds.contains(e.id))
        .toList(growable: false);
    if (toDelete.isEmpty) return;
    for (final ev in toDelete) {
      await repo.deleteEvent(ev.id);
      axis.unbindEvent(widget.day, ev.id);
    }
    if (!mounted) return;
    setState(_exitBatchMode);
    _showChainSnack(
      context,
      message: '已删除 ${toDelete.length} 项动作',
      actionLabel: '撤销',
      onAction: () async {
        for (final ev in toDelete) {
          await repo.restore(ev);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final axisState = ref.watch(eventAxisProvider);
    final activeNodeId = ref.watch(activeChainNodeIdProvider);
    final dayData = ref.read(eventAxisProvider.notifier).resolveDay(widget.day);
    final allNodes = dayData.nodes;
    final nodes = dayData.activeNodes;
    final tokens = context.timelineTokens;
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final textTheme = Theme.of(context).textTheme;
    final minTarget = UiScale.minTouchTargetOf(context);
    final cardHeight = math.max(52.0, minTarget + 4.0);

    final showOnlyUnassigned = activeNodeId == kChainUnassignedFilterId;
    final focusedNode = (!showOnlyUnassigned && activeNodeId != null)
        ? nodes.where((n) => n.id == activeNodeId).firstOrNull
        : null;
    final visibleNodes = showOnlyUnassigned
        ? const <TriggerNode>[]
        : (focusedNode != null ? <TriggerNode>[focusedNode] : nodes);

    final eventsById = <String, Event>{
      for (final e in widget.events) e.id: e,
    };
    final boundEventIds = <String>{};
    final nodeEventsMap = <String, List<Event>>{};

    for (final n in allNodes) {
      final list = <Event>[];
      for (final id in n.eventIds) {
        final ev = eventsById[id];
        if (ev != null) {
          list.add(ev);
          boundEventIds.add(id);
        }
      }
      nodeEventsMap[n.id] = list;
    }

    final unboundEvents = widget.events
        .where((e) => !boundEventIds.contains(e.id))
        .toList(growable: false);

    // 全局首个未完成动作（在当前可见触发点中），用于突出「下一步」推进指示
    String? firstActiveEventId;
    for (final node in visibleNodes) {
      for (final ev in nodeEventsMap[node.id] ?? const <Event>[]) {
        if (!axisState.doneEventIds.contains(ev.id)) {
          firstActiveEventId = ev.id;
          break;
        }
      }
      if (firstActiveEventId != null) break;
    }

    // 首个尚未全部完成的活跃节点，用于左侧状态圆点柔光提示
    var activeNodeIdx = visibleNodes.indexWhere((n) {
      final list = nodeEventsMap[n.id] ?? const <Event>[];
      return list.any((e) => !axisState.doneEventIds.contains(e.id));
    });
    if (activeNodeIdx < 0) {
      activeNodeIdx = visibleNodes.indexWhere(
        (n) => (nodeEventsMap[n.id] ?? const <Event>[]).isEmpty,
      );
    }

    final guideLineColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : const Color(0xFFD5DCE6);
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final showUnboundSection =
        showOnlyUnassigned || (focusedNode == null && unboundEvents.isNotEmpty);
    final isSingleCategory = visibleNodes.length == 1 && !showUnboundSection;
    final singleNode = isSingleCategory ? visibleNodes.first : null;

    return Column(
      children: <Widget>[
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () {
              if (_isEditing) unawaited(_commitEditor(continueFlow: false));
            },
            child: CustomScrollView(
              key: const Key('behaviorChainList'),
              slivers: <Widget>[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    0,
                    AppConstants.xs,
                    0,
                    isSingleCategory
                        ? 0
                        : (_isEditing || _isBatchMode
                              ? AppConstants.md
                              : AppConstants.xl * 3),
                  ),
                  sliver: SliverList.list(
                    children: <Widget>[
                      if (nodes.isEmpty && !showOnlyUnassigned)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppConstants.md,
                            AppConstants.sm,
                            AppConstants.md,
                            AppConstants.sm,
                          ),
                          child: _buildEmptySkeletonGuide(
                            minTarget: minTarget,
                            scheme: scheme,
                            textTheme: textTheme,
                            tokens: tokens,
                          ),
                        )
                      else
                        for (int i = 0; i < visibleNodes.length; i++)
                          _buildNodeSection(
                            context: context,
                            node: visibleNodes[i],
                            isFirst: i == 0,
                            isLast:
                                i == visibleNodes.length - 1 &&
                                !showUnboundSection,
                            borderlessQuickAdd: isSingleCategory,
                            isActiveNode: i == activeNodeIdx,
                            items:
                                nodeEventsMap[visibleNodes[i].id] ??
                                const <Event>[],
                            allNodes: nodes,
                            firstActiveEventId: firstActiveEventId,
                            axisState: axisState,
                            cardHeight: cardHeight,
                            minTarget: minTarget,
                            tokens: tokens,
                            scheme: scheme,
                            guideLineColor: guideLineColor,
                            scaffoldBg: scaffoldBg,
                          ),
                      if (showUnboundSection)
                        _buildUnboundSection(
                          context: context,
                          unboundEvents: unboundEvents,
                          allNodes: nodes,
                          isFirst: visibleNodes.isEmpty,
                          axisState: axisState,
                          cardHeight: cardHeight,
                          minTarget: minTarget,
                          tokens: tokens,
                          scheme: scheme,
                          textTheme: textTheme,
                          guideLineColor: guideLineColor,
                          scaffoldBg: scaffoldBg,
                        ),
                    ],
                  ),
                ),
                if (singleNode != null)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    fillOverscroll: true,
                    child: GestureDetector(
                      key: const Key('chainSingleBlankHotzone'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (_isEditing) {
                          unawaited(_commitEditor(continueFlow: false));
                        } else if (!_isBatchMode) {
                          unawaited(_openAddAction(singleNode.id));
                        }
                      },
                      child: SizedBox(
                        width: double.infinity,
                        height: _isEditing || _isBatchMode
                            ? AppConstants.md
                            : AppConstants.xl * 3,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_isBatchMode)
          _ChainBatchActionBar(
            selectedCount: _selectedBatchIds.length,
            allSelectedDone:
                _selectedBatchIds.isNotEmpty &&
                _selectedBatchIds.every(axisState.doneEventIds.contains),
            canMove: nodes.isNotEmpty,
            minTarget: minTarget,
            onToggleDone: () =>
                unawaited(_batchToggleDone(axisState.doneEventIds)),
            onMove: () => unawaited(_batchMoveSelected(nodes)),
            onDelete: () => unawaited(_batchDeleteSelected()),
          ),
      ],
    );
  }

  Widget _buildEmptySkeletonGuide({
    required double minTarget,
    required ColorScheme scheme,
    required TextTheme textTheme,
    required TimelineTokens tokens,
  }) {
    return AppSurfaceCard(
      key: const Key('chainEmptyGuide'),
      color: scheme.surfaceContainerLowest,
      borderRadius: _cardRadius,
      padding: const EdgeInsets.all(AppConstants.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '还没有触发点骨架',
            style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            '向右滑动屏幕或点击下方按钮，从左侧拉出管理触发点与模板。',
            style: textTheme.bodyMedium?.copyWith(color: tokens.axisLabel),
          ),
          const SizedBox(height: AppConstants.md),
          FilledButton.tonalIcon(
            key: const Key('chainEmptyOpenDeckBtn'),
            style: FilledButton.styleFrom(
              minimumSize: Size(minTarget, minTarget),
            ),
            onPressed: widget.onOpenDeck,
            icon: const Icon(Icons.layers_outlined, size: 18),
            label: const Text('打开左侧触发点面板'),
          ),
        ],
      ),
    );
  }

  Widget _buildTrackHeader({
    required BuildContext context,
    required String title,
    required Color dotColor,
    required bool isFirst,
    required bool isActiveNode,
    required bool allDone,
    required int doneCount,
    required int totalCount,
    required double topPad,
    required TimelineTokens tokens,
    required Color guideLineColor,
    required Color scaffoldBg,
  }) {
    final dark = context.isDark;
    final scheme = Theme.of(context).colorScheme;
    const axisCenterX = AppConstants.timeAxisWidth / 2;
    const headerHeight = 28.0;
    final dotCenterY = topPad + headerHeight / 2;

    return Stack(
      children: <Widget>[
        Positioned(
          left: axisCenterX - 0.5,
          top: isFirst ? dotCenterY : 0,
          bottom: 0,
          width: 1,
          child: ColoredBox(color: guideLineColor),
        ),
        Padding(
          padding: EdgeInsets.only(top: topPad, bottom: 4),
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
                        color: dotColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: scaffoldBg, width: 1.5),
                        boxShadow: isActiveNode && !allDone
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
                    builder:
                        (BuildContext context, BoxConstraints constraints) {
                          final bool hasCounter = totalCount > 0;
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
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.blockTitle.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: scheme.onSurface,
                                  ),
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
                                    '$doneCount/$totalCount',
                                    maxLines: 1,
                                    style: AppTextStyles.axisTick.copyWith(
                                      color: allDone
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
    );
  }

  Widget _buildTrackSlot({
    Key? key,
    String? timeLabel,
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
                              color: tokens.axisLabel,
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

  Widget _buildNodeSection({
    required BuildContext context,
    required TriggerNode node,
    required bool isFirst,
    required bool isLast,
    required bool borderlessQuickAdd,
    required bool isActiveNode,
    required List<Event> items,
    required List<TriggerNode> allNodes,
    required String? firstActiveEventId,
    required EventAxisState axisState,
    required double cardHeight,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
  }) {
    final doneInNode = items
        .where((e) => axisState.doneEventIds.contains(e.id))
        .length;
    final allNodeDone = items.isNotEmpty && doneInNode == items.length;
    final nodeBase = Color(node.colorArgb ?? AppColors.eventPaletteArgb[0]);
    final dotColor = allNodeDone ? const Color(0xFF10B981) : nodeBase;
    final topPad = isFirst ? 8.0 : 20.0;
    final isBatchThisNode = _batchNodeId == node.id;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildTrackHeader(
          context: context,
          title: node.title,
          dotColor: dotColor,
          isFirst: isFirst,
          isActiveNode: isActiveNode,
          allDone: allNodeDone,
          doneCount: doneInNode,
          totalCount: items.length,
          topPad: topPad,
          tokens: tokens,
          guideLineColor: guideLineColor,
          scaffoldBg: scaffoldBg,
        ),
        if (isBatchThisNode) ...<Widget>[
          _buildTrackSlot(
            tokens: tokens,
            guideLineColor: guideLineColor,
            scaffoldBg: scaffoldBg,
            child: _buildBatchTopBar(
              stageEvents: items,
              minTarget: minTarget,
              scheme: scheme,
              textTheme: Theme.of(context).textTheme,
            ),
          ),
          _buildTrackSlot(
            tokens: tokens,
            guideLineColor: guideLineColor,
            scaffoldBg: scaffoldBg,
            showBottomGuide: !isLast,
            child: ReorderableListView.builder(
              key: ValueKey<String>('chainBatchList-${node.id}'),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: items.length,
              onReorderItem: (oldIndex, newIndex) {
                ref
                    .read(eventAxisProvider.notifier)
                    .reorderEventInNodeToIndex(
                      widget.day,
                      node.id,
                      oldIndex,
                      newIndex,
                    );
              },
              itemBuilder: (context, index) {
                final ev = items[index];
                return Padding(
                  key: ValueKey<String>('batchItem-${ev.id}'),
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _buildBatchRow(
                    event: ev,
                    index: index,
                    selected: _selectedBatchIds.contains(ev.id),
                    done: axisState.doneEventIds.contains(ev.id),
                    hasExplicitTime: axisState.explicitTimedEventIds.contains(
                      ev.id,
                    ),
                    cardHeight: cardHeight,
                    minTarget: minTarget,
                    scheme: scheme,
                  ),
                );
              },
            ),
          ),
        ] else ...<Widget>[
          for (final ev in items)
            _buildTrackSlot(
              timeLabel: axisState.explicitTimedEventIds.contains(ev.id)
                  ? TimeUtils.hhmm(ev.startTime)
                  : '',
              tokens: tokens,
              guideLineColor: guideLineColor,
              scaffoldBg: scaffoldBg,
              child: _buildActionCard(
                context: context,
                event: ev,
                node: node,
                allNodes: allNodes,
                done: axisState.doneEventIds.contains(ev.id),
                isNextActive: ev.id == firstActiveEventId,
                explicitDurationMinutes:
                    axisState.explicitDurationMinutes[ev.id],
                cardHeight: cardHeight,
                minTarget: minTarget,
              ),
            ),
          _buildQuickAddActionRow(
            node: node,
            isActive: _isAddingAction && _editingNodeId == node.id,
            borderlessIdle: borderlessQuickAdd,
            rowHeight: cardHeight,
            tokens: tokens,
            scheme: scheme,
            guideLineColor: guideLineColor,
            scaffoldBg: scaffoldBg,
            showBottomGuide: !isLast,
          ),
        ],
      ],
    );
  }

  Widget _buildUnboundSection({
    required BuildContext context,
    required List<Event> unboundEvents,
    required List<TriggerNode> allNodes,
    required bool isFirst,
    required EventAxisState axisState,
    required double cardHeight,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required TextTheme textTheme,
    required Color guideLineColor,
    required Color scaffoldBg,
  }) {
    final doneCount = unboundEvents
        .where((e) => axisState.doneEventIds.contains(e.id))
        .length;
    final allDone =
        unboundEvents.isNotEmpty && doneCount == unboundEvents.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildTrackHeader(
          context: context,
          title: '未归入触发点',
          dotColor: allDone ? const Color(0xFF10B981) : tokens.axisLabel,
          isFirst: isFirst,
          isActiveNode: false,
          allDone: allDone,
          doneCount: doneCount,
          totalCount: unboundEvents.length,
          topPad: isFirst ? 8.0 : 20.0,
          tokens: tokens,
          guideLineColor: guideLineColor,
          scaffoldBg: scaffoldBg,
        ),
        if (unboundEvents.isEmpty)
          _buildTrackSlot(
            tokens: tokens,
            guideLineColor: guideLineColor,
            scaffoldBg: scaffoldBg,
            showBottomGuide: false,
            halfLineStopHeight: 24.0,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppConstants.sm),
              child: Text(
                '今日暂无未归入触发点的独立日程',
                style: textTheme.bodyMedium?.copyWith(color: tokens.axisLabel),
              ),
            ),
          )
        else
          for (int i = 0; i < unboundEvents.length; i++)
            _buildTrackSlot(
              timeLabel: TimeUtils.hhmm(unboundEvents[i].startTime),
              tokens: tokens,
              guideLineColor: guideLineColor,
              scaffoldBg: scaffoldBg,
              showBottomGuide: i < unboundEvents.length - 1,
              halfLineStopHeight: (cardHeight + 6) / 2,
              child: _buildActionCard(
                context: context,
                event: unboundEvents[i],
                node: null,
                allNodes: allNodes,
                done: axisState.doneEventIds.contains(unboundEvents[i].id),
                isNextActive: false,
                explicitDurationMinutes:
                    axisState.explicitDurationMinutes[unboundEvents[i].id],
                cardHeight: cardHeight,
                minTarget: minTarget,
              ),
            ),
      ],
    );
  }

  Widget _buildBatchTopBar({
    required List<Event> stageEvents,
    required double minTarget,
    required ColorScheme scheme,
    required TextTheme textTheme,
  }) {
    final allSelected =
        stageEvents.isNotEmpty &&
        stageEvents.every((e) => _selectedBatchIds.contains(e.id));
    return AppSurfaceCard(
      key: const Key('chainBatchTopBar'),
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
              '整理模式 · 已选 ${_selectedBatchIds.length} 项',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: Size(minTarget, minTarget * 0.78),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () {
              setState(() {
                if (allSelected) {
                  _selectedBatchIds.clear();
                } else {
                  _selectedBatchIds.addAll(stageEvents.map((e) => e.id));
                }
              });
            },
            child: Text(allSelected ? '取消全选' : '全选'),
          ),
          TextButton(
            key: const Key('chainExitBatchBtn'),
            style: TextButton.styleFrom(
              minimumSize: Size(minTarget, minTarget * 0.78),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () => setState(_exitBatchMode),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  Widget _buildBatchRow({
    required Event event,
    required int index,
    required bool selected,
    required bool done,
    required bool hasExplicitTime,
    required double cardHeight,
    required double minTarget,
    required ColorScheme scheme,
  }) {
    final dark = context.isDark;
    final base = Color(event.color);
    final fill = EventBlockStyle.fill(base, dark: dark);
    final stripe = EventBlockStyle.stripe(base, dark: dark);
    final titleColor = EventBlockStyle.titleColor(base, dark: dark);
    final selectedBorder = EventBlockStyle.selectedBorder(base, dark: dark);

    return Material(
      color: fill,
      borderRadius: BorderRadius.circular(_cardRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          setState(() {
            if (!_selectedBatchIds.add(event.id)) {
              _selectedBatchIds.remove(event.id);
            }
          });
        },
        child: Container(
          constraints: BoxConstraints(minHeight: cardHeight),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_cardRadius),
            border: Border.all(
              color: selected ? selectedBorder : scheme.outlineVariant,
              width: selected
                  ? AppConstants.selectedBorderWidth
                  : AppConstants.blockRingWidth,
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
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
                child: Row(
                  children: <Widget>[
                    Checkbox(
                      value: selected,
                      onChanged: (_) {
                        setState(() {
                          if (!_selectedBatchIds.add(event.id)) {
                            _selectedBatchIds.remove(event.id);
                          }
                        });
                      },
                    ),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            event.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.blockTitle.copyWith(
                              color: titleColor,
                              decoration: done
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                          if (hasExplicitTime ||
                              (event.location?.trim().isNotEmpty ?? false))
                            Text(
                              [
                                if (hasExplicitTime)
                                  TimeUtils.hhmm(event.startTime),
                                if (event.location?.trim().isNotEmpty ?? false)
                                  event.location!.trim(),
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.axisTick.copyWith(
                                color: EventBlockStyle.metaColor(
                                  base,
                                  dark: dark,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    ReorderableDragStartListener(
                      key: ValueKey<String>('chainDragHandle-${event.id}'),
                      index: index,
                      child: SizedBox(
                        width: minTarget,
                        height: minTarget,
                        child: Icon(
                          Icons.drag_handle_rounded,
                          color: titleColor.withValues(alpha: 0.72),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActionCard({
    required BuildContext context,
    required Event event,
    required TriggerNode? node,
    required List<TriggerNode> allNodes,
    required bool done,
    required bool isNextActive,
    required int? explicitDurationMinutes,
    required double cardHeight,
    required double minTarget,
  }) {
    final dark = context.isDark;
    final scheme = Theme.of(context).colorScheme;
    final base = Color(event.color);
    final isEditingThis = _editingEventId == event.id;

    if (isEditingThis) {
      final selectedColor = Color(_pickedColor);
      final selectedRing = EventBlockStyle.selectedBorder(
        selectedColor,
        dark: dark,
      );
      return KeyedSubtree(
        key: _activeEditorKey,
        child: TextFieldTapRegion(
          child: InlineEventCardFrame(
            key: ValueKey<String>('editActionCard-${event.id}'),
            fieldKey: const Key('chainActionInput'),
            baseColor: selectedColor,
            focusRingColor: selectedRing,
            controller: _textController,
            focusNode: _focusNode,
            hintText: '写下要做的事…',
            borderRadius: _cardRadius,
            expand: false,
            minHeight: cardHeight,
            contentPadding: const EdgeInsets.fromLTRB(4, 0, 10, 0),
            leading: SizedBox(
              width: minTarget,
              height: cardHeight,
              child: Center(
                child: Container(
                  width: 19,
                  height: 19,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selectedRing.withValues(alpha: 0.72),
                      width: 1.6,
                    ),
                  ),
                ),
              ),
            ),
            onSubmitted: (_) => unawaited(_commitEditor(continueFlow: false)),
          ),
        ),
      );
    }

    final duration = AppMotion.resolve(context, AppMotion.fast);
    final locationText = event.location?.trim() ?? '';
    final notesText = event.notes?.trim() ?? '';

    final Color fill;
    final Color? ring;
    final Color stripe;
    final double stripeWidth;
    final Color titleColor;
    final Color metaColor;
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
    } else {
      fill = EventBlockStyle.fill(base, dark: dark);
      ring = EventBlockStyle.ring(base, dark: dark);
      stripe = EventBlockStyle.stripe(base, dark: dark);
      stripeWidth = isNextActive ? 4.0 : AppConstants.blockStripeWidth;
      titleColor = EventBlockStyle.titleColor(base, dark: dark);
      metaColor = EventBlockStyle.metaColor(base, dark: dark);
    }

    return InkWell(
      key: ValueKey<String>('chainActionTap-${event.id}'),
      borderRadius: BorderRadius.circular(_cardRadius),
      onTap: () => unawaited(_openEditAction(node?.id, event)),
      onLongPress: node != null
          ? () {
              unawaited(HapticFeedback.mediumImpact());
              ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
              if (_isEditing) {
                unawaited(_commitEditor(continueFlow: false));
              }
              setState(() {
                _batchNodeId = node.id;
                _selectedBatchIds
                  ..clear()
                  ..add(event.id);
              });
              _syncBlockingFlag(true);
            }
          : null,
      child: Container(
        key: ValueKey<String>('chainEvent-${event.id}'),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(_cardRadius),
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
                constraints: BoxConstraints(minHeight: cardHeight),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
                  child: Row(
                    children: <Widget>[
                      IconButton(
                        key: ValueKey<String>('chainCheck-${event.id}'),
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
                                        ? selectedAccent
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
                                    maxLines: 2,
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
                                    key: Key('chainNextBadge-${event.id}'),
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
                            if (locationText.isNotEmpty ||
                                notesText.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 2),
                              Wrap(
                                spacing: 8,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: <Widget>[
                                  if (locationText.isNotEmpty)
                                    _MetaInlineTag(
                                      icon: Icons.place_outlined,
                                      text: locationText,
                                      color: metaColor,
                                    ),
                                  if (notesText.isNotEmpty)
                                    _MetaInlineTag(
                                      icon: Icons.notes_rounded,
                                      text: notesText,
                                      color: metaColor,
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
                      if (node == null && allNodes.isNotEmpty)
                        TextButton(
                          key: ValueKey<String>('bindUnbound-${event.id}'),
                          style: TextButton.styleFrom(
                            minimumSize: Size(minTarget, minTarget),
                            foregroundColor: titleColor,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: () =>
                              _pickNodeForUnboundEvent(event, allNodes),
                          child: const Text('归入'),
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

  Widget _buildQuickAddActionRow({
    required TriggerNode node,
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
    final selectedAccent = EventBlockStyle.selectedBorder(
      Color(_pickedColor),
      dark: dark,
    );
    final dashColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : const Color(0xFFCBD5E1);
    final idleFill = dark
        ? scheme.surfaceContainerLowest.withValues(alpha: 0.45)
        : const Color(0xFFF8FAFC);
    final activeFill = EventBlockStyle.fill(Color(_pickedColor), dark: dark);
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
                          key: const ValueKey<String>('chainQuickAddCircle'),
                          width: 19,
                          height: 19,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: selectedAccent,
                              width: 1.6,
                            ),
                          ),
                        )
                      : Icon(
                          Icons.add_rounded,
                          key: const ValueKey<String>('chainQuickAddPlus'),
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
                      key: const Key('chainActionInput'),
                      controller: _textController,
                      focusNode: _focusNode,
                      maxLines: 1,
                      minLines: 1,
                      textAlignVertical: TextAlignVertical.center,
                      textInputAction: TextInputAction.done,
                      cursorColor: selectedAccent,
                      style: textStyle,
                      decoration: InputDecoration(
                        hintText: '写下「${node.title}」后的动作…',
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
                          unawaited(_commitEditor(continueFlow: true)),
                    )
                  : Text(
                      '添加动作…',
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
                        ? selectedAccent
                        : selectedAccent.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(8),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const Key('chainQuickAddConfirmBtn'),
                      onTap: () =>
                          unawaited(_commitEditor(continueFlow: false)),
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
                                    ? (dark
                                          ? const Color(0xFF111827)
                                          : Colors.white)
                                    : scheme.onSurface,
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
          ? _activeEditorKey
          : ValueKey<String>('chainQuickAddSlot-${node.id}'),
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
              ? Border.all(
                  color: selectedAccent,
                  width: AppConstants.selectedBorderWidth,
                )
              : null,
          boxShadow: isActive
              ? <BoxShadow>[
                  BoxShadow(
                    color: selectedAccent.withValues(
                      alpha: dark ? 0.22 : 0.14,
                    ),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: CustomPaint(
          painter: (isActive || isBorderlessIdle)
              ? null
              : _ChainDashedRRectPainter(
                  color: dashColor,
                  radius: _cardRadius,
                  strokeWidth: 1.5,
                ),
          child: isActive
              ? TextFieldTapRegion(child: innerContent)
              : Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(_cardRadius),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey<String>('addAction-${node.id}'),
                    borderRadius: BorderRadius.circular(_cardRadius),
                    onTap: () => unawaited(_openAddAction(node.id)),
                    child: innerContent,
                  ),
                ),
        ),
      ),
    );

    if (isBorderlessIdle) {
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => unawaited(_openAddAction(node.id)),
        child: trackSlot,
      );
    }
    return trackSlot;
  }
}

class _MetaInlineTag extends StatelessWidget {
  const _MetaInlineTag({
    required this.icon,
    required this.text,
    required this.color,
  });

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 3),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 160),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.blockMeta.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

class _ChainBatchActionBar extends StatelessWidget {
  const _ChainBatchActionBar({
    required this.selectedCount,
    required this.allSelectedDone,
    required this.canMove,
    required this.minTarget,
    required this.onToggleDone,
    required this.onMove,
    required this.onDelete,
  });

  final int selectedCount;
  final bool allSelectedDone;
  final bool canMove;
  final double minTarget;
  final VoidCallback onToggleDone;
  final VoidCallback onMove;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasSelection = selectedCount > 0;

    return Padding(
      key: const Key('chainBatchActionBar'),
      padding: const EdgeInsets.fromLTRB(
        AppConstants.md,
        0,
        AppConstants.md,
        AppConstants.inlineBarGap,
      ),
      child: AppSurfaceCard(
        color: scheme.surfaceContainerLowest,
        borderRadius: AppRadius.input,
        boxShadow: context.dragShadows.input,
        padding: const EdgeInsets.symmetric(
          horizontal: AppConstants.sm,
          vertical: AppConstants.xs,
        ),
        child: Wrap(
          alignment: WrapAlignment.spaceEvenly,
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            TextButton.icon(
              key: const Key('chainBatchToggleDoneBtn'),
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
              ),
              onPressed: hasSelection ? onToggleDone : null,
              icon: Icon(
                allSelectedDone
                    ? Icons.replay_rounded
                    : Icons.check_circle_outline_rounded,
                size: 18,
              ),
              label: Text(allSelectedDone ? '恢复' : '完成'),
            ),
            TextButton.icon(
              key: const Key('chainBatchMoveBtn'),
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
              ),
              onPressed: (hasSelection && canMove) ? onMove : null,
              icon: const Icon(Icons.drive_file_move_outline, size: 18),
              label: const Text('移动到…'),
            ),
            TextButton.icon(
              key: const Key('chainBatchDeleteBtn'),
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
                foregroundColor: scheme.error,
              ),
              onPressed: hasSelection ? onDelete : null,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('删除'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 行为链末尾虚线占位框绘制器（与时段视图保持同一套虚线规格）。
class _ChainDashedRRectPainter extends CustomPainter {
  const _ChainDashedRRectPainter({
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
  bool shouldRepaint(covariant _ChainDashedRRectPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// 专属「行为链模板库」底部弹层（从左侧「行为节点」面板呼出）。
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
    final curNodes = axis.resolveDay(widget.day).activeNodes;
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
                            label: Text(title, style: textTheme.labelMedium),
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
