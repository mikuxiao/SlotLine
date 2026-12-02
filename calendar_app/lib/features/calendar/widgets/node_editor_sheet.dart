import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import 'node_category_deck.dart' show kPeriodSlotIcons, periodSlotIconAt;

/// 共用节点编辑抽屉的用户操作结果类型。
enum NodeEditorAction { saved, archived, deleted }

/// 共用节点编辑抽屉的纯值表单结果（供当前日节点与阶段 4 模板库节点共同复用）。
class NodeEditorValue {
  const NodeEditorValue({
    required this.title,
    required this.colorArgb,
    required this.iconIndex,
    this.startMinutes,
    this.endMinutes,
  });

  final String title;
  final int colorArgb;
  final int iconIndex;
  final int? startMinutes;
  final int? endMinutes;

  bool get hasTimeRange => startMinutes != null && endMinutes != null;
}

/// 纯值模式结果（供模板库等无需直接写入今日骨架的调用方使用）。
class NodeEditorValueResult {
  const NodeEditorValueResult({required this.action, this.value});

  final NodeEditorAction action;
  final NodeEditorValue? value;
}

/// 当前日节点编辑结果（已直接持久化到 [EventAxisNotifier]）。
class NodeEditorResult {
  const NodeEditorResult({
    required this.action,
    this.nodeKey,
    this.periodSlot,
    this.triggerNode,
    this.value,
  });

  final NodeEditorAction action;
  final String? nodeKey;
  final PeriodSlot? periodSlot;
  final TriggerNode? triggerNode;
  final NodeEditorValue? value;
}

/// 打开纯值模式共用节点编辑抽屉（适合模板节点等只返回编辑结果的场景）。
Future<NodeEditorValueResult?> showNodeEditorValueSheet({
  required BuildContext context,
  NodeEditorValue? initialValue,
  String? title,
  String? sourceTag,
  bool? isEditing,
  bool allowArchive = false,
  bool allowTimeRange = true,
  bool recordUsedTitleOnSave = true,
}) {
  final resolvedEditing = isEditing ?? (initialValue != null);
  return _presentNodeEditorModal(
    context: context,
    sheet: _NodeEditorSheet(
      initialValue: initialValue,
      sheetTitle: title ?? (resolvedEditing ? '编辑节点' : '新建节点'),
      sourceTag: sourceTag,
      isEditing: resolvedEditing,
      allowArchive: allowArchive,
      allowTimeRange: allowTimeRange,
      recordUsedTitleOnSave: recordUsedTitleOnSave,
    ),
  );
}

Future<NodeEditorValueResult?> _presentNodeEditorModal({
  required BuildContext context,
  required Widget sheet,
}) {
  final scheme = Theme.of(context).colorScheme;
  final dark = context.isDark;
  return showModalBottomSheet<NodeEditorValueResult>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: dark
        ? scheme.surfaceContainerLow
        : scheme.surfaceContainerLowest,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    clipBehavior: Clip.antiAlias,
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (_) => sheet,
  );
}

void _showNodeFeedbackSnack(
  ScaffoldMessengerState? messenger, {
  required String message,
  required double minTarget,
  required Color undoColor,
  VoidCallback? onUndo,
}) {
  if (messenger == null) return;
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: AppConstants.undoSnackbarDuration,
        content: onUndo == null
            ? Text(message)
            : Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(message),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: Size(minTarget, minTarget),
                      foregroundColor: undoColor,
                    ),
                    onPressed: () {
                      messenger.hideCurrentSnackBar();
                      onUndo();
                    },
                    child: const Text('撤销'),
                  ),
                ],
              ),
      ),
    );
}

/// 打开当前日共用节点编辑抽屉（支持新建与编辑 `PeriodSlot` / `TriggerNode`，以及时段↔无时段互转）。
Future<NodeEditorResult?> showNodeEditorSheet({
  required BuildContext context,
  required WidgetRef ref,
  required DateTime day,
  List<Event>? dayEvents,
  PeriodSlot? editingPeriodSlot,
  TriggerNode? editingTriggerNode,
  String? title,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final minTarget = UiScale.minTouchTargetOf(context);
  final undoColor = Theme.of(context).colorScheme.inversePrimary;
  final container = ProviderScope.containerOf(context, listen: false);

  final isEditing = editingPeriodSlot != null || editingTriggerNode != null;
  final axisState = container.read(eventAxisProvider);
  final NodeEditorValue? initialValue;
  final LinkedSlotDefaults? linkedDefaults;
  if (editingPeriodSlot != null) {
    initialValue = NodeEditorValue(
      title: editingPeriodSlot.label,
      colorArgb: editingPeriodSlot.colorArgb,
      iconIndex: editingPeriodSlot.iconIndex,
      startMinutes: editingPeriodSlot.startMinutes,
      endMinutes: editingPeriodSlot.endMinutes,
    );
    linkedDefaults = null;
  } else if (editingTriggerNode != null) {
    final linkedSlot = editingTriggerNode.periodSlotId == null
        ? null
        : axisState.activePeriodSlots
              .where((s) => s.id == editingTriggerNode.periodSlotId)
              .firstOrNull;
    initialValue = NodeEditorValue(
      title: editingTriggerNode.title,
      colorArgb: editingTriggerNode.colorArgb ?? AppColors.nodePaletteArgb[0],
      iconIndex: editingTriggerNode.iconIndex,
      // 触发器默认无时间段；仅记录关联时段的起止分钟，供用户按需开启时快速带入。
      startMinutes: null,
      endMinutes: null,
    );
    linkedDefaults = linkedSlot == null
        ? null
        : LinkedSlotDefaults(
            startMinutes: linkedSlot.startMinutes,
            endMinutes: linkedSlot.endMinutes,
          );
  } else {
    initialValue = null;
    linkedDefaults = null;
  }

  final rawResult = await _presentNodeEditorModal(
    context: context,
    sheet: _NodeEditorSheet(
      initialValue: initialValue,
      suggestedTimeRange: linkedDefaults,
      sheetTitle: title ?? (isEditing ? '编辑节点' : '新建节点'),
      isEditing: isEditing,
      allowArchive: isEditing,
      allowTimeRange: true,
      recordUsedTitleOnSave: false,
    ),
  );
  if (rawResult == null) return null;

  switch (rawResult.action) {
    case NodeEditorAction.archived:
      return _applyNodeArchive(
        container: container,
        day: day,
        editingPeriodSlot: editingPeriodSlot,
        editingTriggerNode: editingTriggerNode,
        messenger: messenger,
        minTarget: minTarget,
        undoColor: undoColor,
      );
    case NodeEditorAction.deleted:
      return _applyNodeDelete(
        container: container,
        day: day,
        editingPeriodSlot: editingPeriodSlot,
        editingTriggerNode: editingTriggerNode,
        messenger: messenger,
        minTarget: minTarget,
        undoColor: undoColor,
      );
    case NodeEditorAction.saved:
      final val = rawResult.value;
      if (val == null) return null;
      return _applyNodeSave(
        container: container,
        day: day,
        dayEvents: dayEvents,
        editingPeriodSlot: editingPeriodSlot,
        editingTriggerNode: editingTriggerNode,
        val: val,
      );
  }
}

void _clearFocusIfMatches(ProviderContainer container, String targetKey) {
  if (container.read(activeUnifiedNodeKeyProvider) == targetKey) {
    container.read(activeUnifiedNodeKeyProvider.notifier).state = null;
  }
}

void _remapFocusIfMatches(
  ProviderContainer container,
  String oldKey,
  String newKey,
) {
  if (container.read(activeUnifiedNodeKeyProvider) == oldKey) {
    container.read(activeUnifiedNodeKeyProvider.notifier).state = newKey;
  }
}

NodeEditorResult? _applyNodeArchive({
  required ProviderContainer container,
  required DateTime day,
  required PeriodSlot? editingPeriodSlot,
  required TriggerNode? editingTriggerNode,
  required ScaffoldMessengerState? messenger,
  required double minTarget,
  required Color undoColor,
}) {
  final axis = container.read(eventAxisProvider.notifier);
  if (editingPeriodSlot != null) {
    if (!axis.setPeriodSlotArchived(editingPeriodSlot.id, true)) return null;
    final key = 'p:${editingPeriodSlot.id}';
    _clearFocusIfMatches(container, key);
    _showNodeFeedbackSnack(
      messenger,
      message: '已归档「${editingPeriodSlot.label}」',
      minTarget: minTarget,
      undoColor: undoColor,
      onUndo: () => axis.setPeriodSlotArchived(editingPeriodSlot.id, false),
    );
    return NodeEditorResult(
      action: NodeEditorAction.archived,
      nodeKey: key,
      periodSlot: editingPeriodSlot,
    );
  }
  if (editingTriggerNode != null) {
    axis.setTriggerArchived(day, editingTriggerNode.id, true);
    final key = 't:${editingTriggerNode.id}';
    _clearFocusIfMatches(container, key);
    _showNodeFeedbackSnack(
      messenger,
      message: '已归档「${editingTriggerNode.title}」',
      minTarget: minTarget,
      undoColor: undoColor,
      onUndo: () => axis.setTriggerArchived(day, editingTriggerNode.id, false),
    );
    return NodeEditorResult(
      action: NodeEditorAction.archived,
      nodeKey: key,
      triggerNode: editingTriggerNode,
    );
  }
  return null;
}

NodeEditorResult? _applyNodeDelete({
  required ProviderContainer container,
  required DateTime day,
  required PeriodSlot? editingPeriodSlot,
  required TriggerNode? editingTriggerNode,
  required ScaffoldMessengerState? messenger,
  required double minTarget,
  required Color undoColor,
}) {
  final axis = container.read(eventAxisProvider.notifier);
  if (editingPeriodSlot != null) {
    if (!axis.deletePeriodSlot(editingPeriodSlot.id)) return null;
    final key = 'p:${editingPeriodSlot.id}';
    _clearFocusIfMatches(container, key);
    _showNodeFeedbackSnack(
      messenger,
      message: '已删除「${editingPeriodSlot.label}」',
      minTarget: minTarget,
      undoColor: undoColor,
    );
    return NodeEditorResult(
      action: NodeEditorAction.deleted,
      nodeKey: key,
      periodSlot: editingPeriodSlot,
    );
  }
  if (editingTriggerNode != null) {
    final dateKey = formatAxisDateKey(day);
    final prevSnapshot = container.read(eventAxisProvider).chainDays[dateKey];
    if (axis.deleteTrigger(day, editingTriggerNode.id) == null) return null;
    final key = 't:${editingTriggerNode.id}';
    _clearFocusIfMatches(container, key);
    _showNodeFeedbackSnack(
      messenger,
      message: '已删除「${editingTriggerNode.title}」',
      minTarget: minTarget,
      undoColor: undoColor,
      onUndo: () => axis.restoreDay(day, prevSnapshot),
    );
    return NodeEditorResult(
      action: NodeEditorAction.deleted,
      nodeKey: key,
      triggerNode: editingTriggerNode,
    );
  }
  return null;
}

Future<NodeEditorResult?> _applyNodeSave({
  required ProviderContainer container,
  required DateTime day,
  required List<Event>? dayEvents,
  required PeriodSlot? editingPeriodSlot,
  required TriggerNode? editingTriggerNode,
  required NodeEditorValue val,
}) async {
  final axis = container.read(eventAxisProvider.notifier);

  Future<List<Event>> resolveEvents() async =>
      dayEvents ??
      container.read(eventsProvider(day)).value ??
      await container.read(eventRepositoryProvider).getEventsForDate(day);

  // 编辑已有时间段节点
  if (editingPeriodSlot != null) {
    if (val.hasTimeRange) {
      axis.updatePeriodSlot(
        editingPeriodSlot.id,
        label: val.title,
        startMinutes: val.startMinutes!,
        endMinutes: val.endMinutes!,
        colorArgb: val.colorArgb,
        iconIndex: val.iconIndex,
      );
      final updated = editingPeriodSlot.copyWith(
        label: val.title,
        startMinutes: val.startMinutes,
        endMinutes: val.endMinutes,
        colorArgb: val.colorArgb,
        iconIndex: val.iconIndex,
      );
      return NodeEditorResult(
        action: NodeEditorAction.saved,
        nodeKey: 'p:${updated.id}',
        periodSlot: updated,
        value: val,
      );
    }

    final converted = axis.convertPeriodSlotToTrigger(
      day,
      editingPeriodSlot.id,
      title: val.title,
      colorArgb: val.colorArgb,
      iconIndex: val.iconIndex,
      dayEvents: await resolveEvents(),
    );
    if (converted == null) return null;
    final newKey = 't:${converted.id}';
    _remapFocusIfMatches(container, 'p:${editingPeriodSlot.id}', newKey);
    return NodeEditorResult(
      action: NodeEditorAction.saved,
      nodeKey: newKey,
      triggerNode: converted,
      value: val,
    );
  }

  // 编辑已有无时段触发器节点
  if (editingTriggerNode != null) {
    if (!val.hasTimeRange) {
      axis.updateTrigger(
        day,
        editingTriggerNode.id,
        title: val.title,
        colorArgb: val.colorArgb,
        iconIndex: val.iconIndex,
        periodSlotId: editingTriggerNode.periodSlotId,
      );
      final updated = editingTriggerNode.copyWith(
        title: val.title,
        colorArgb: val.colorArgb,
        iconIndex: val.iconIndex,
      );
      return NodeEditorResult(
        action: NodeEditorAction.saved,
        nodeKey: 't:${updated.id}',
        triggerNode: updated,
        value: val,
      );
    }

    final repo = container.read(eventRepositoryProvider);
    final defaultDuration = container
        .read(settingsProvider)
        .defaultDurationMinutes;
    final converted = await axis.convertTriggerToPeriodSlot(
      day,
      editingTriggerNode.id,
      label: val.title,
      startMinutes: val.startMinutes!,
      endMinutes: val.endMinutes!,
      colorArgb: val.colorArgb,
      iconIndex: val.iconIndex,
      dayEvents: await resolveEvents(),
      rescheduleEvent: repo.reschedule,
      defaultDurationMinutes: defaultDuration,
    );
    if (converted == null) return null;
    final newKey = 'p:${converted.id}';
    _remapFocusIfMatches(container, 't:${editingTriggerNode.id}', newKey);
    return NodeEditorResult(
      action: NodeEditorAction.saved,
      nodeKey: newKey,
      periodSlot: converted,
      value: val,
    );
  }

  // 新建节点：默认无时间段（触发器），开启时间段则建为时间段节点
  if (val.hasTimeRange) {
    final created = axis.addPeriodSlot(
      label: val.title,
      startMinutes: val.startMinutes!,
      endMinutes: val.endMinutes!,
      colorArgb: val.colorArgb,
      iconIndex: val.iconIndex,
    );
    return NodeEditorResult(
      action: NodeEditorAction.saved,
      nodeKey: 'p:${created.id}',
      periodSlot: created,
      value: val,
    );
  }

  final created = axis.addTrigger(
    day,
    val.title,
    colorArgb: val.colorArgb,
    iconIndex: val.iconIndex,
  );
  return NodeEditorResult(
    action: NodeEditorAction.saved,
    nodeKey: 't:${created.id}',
    triggerNode: created,
    value: val,
  );
}

/// 供关联时段的触发器在按需开启时间段时带入默认时段起止分钟。
class LinkedSlotDefaults {
  const LinkedSlotDefaults({
    required this.startMinutes,
    required this.endMinutes,
  });

  final int startMinutes;
  final int endMinutes;
}

class _NodeEditorSheet extends ConsumerStatefulWidget {
  const _NodeEditorSheet({
    required this.sheetTitle,
    required this.isEditing,
    required this.allowArchive,
    required this.allowTimeRange,
    required this.recordUsedTitleOnSave,
    this.initialValue,
    this.suggestedTimeRange,
    this.sourceTag,
  });

  final NodeEditorValue? initialValue;
  final LinkedSlotDefaults? suggestedTimeRange;
  final String sheetTitle;
  final String? sourceTag;
  final bool isEditing;
  final bool allowArchive;
  final bool allowTimeRange;
  final bool recordUsedTitleOnSave;

  @override
  ConsumerState<_NodeEditorSheet> createState() => _NodeEditorSheetState();
}

class _NodeEditorSheetState extends ConsumerState<_NodeEditorSheet> {
  static const int _defaultStartMinutes = 9 * 60;
  static const int _defaultEndMinutes = 12 * 60;

  late final TextEditingController _titleCtrl;
  final FocusNode _titleFocusNode = FocusNode();

  late bool _hasTime;
  late int _startMinutes;
  late int _endMinutes;
  late int _colorArgb;
  late int _iconIndex;
  bool _isTitleFocused = false;
  String? _nameError;

  @override
  void initState() {
    super.initState();
    final init = widget.initialValue;
    _titleCtrl = TextEditingController(text: init?.title ?? '');
    _hasTime = widget.allowTimeRange && (init?.hasTimeRange ?? false);
    _startMinutes =
        init?.startMinutes ??
        widget.suggestedTimeRange?.startMinutes ??
        _defaultStartMinutes;
    _endMinutes =
        init?.endMinutes ??
        widget.suggestedTimeRange?.endMinutes ??
        _defaultEndMinutes;
    if (_endMinutes <= _startMinutes) {
      _endMinutes = (_startMinutes + 60).clamp(
        _startMinutes + 30,
        AppConstants.minutesPerDay,
      );
    }
    _colorArgb = init?.colorArgb ?? AppColors.nodePaletteArgb[0];
    _iconIndex = (init?.iconIndex ?? TriggerNode.defaultIconIndex).clamp(
      0,
      kPeriodSlotIcons.length - 1,
    );

    _titleFocusNode.addListener(_onTitleFocusChange);
    _titleCtrl.addListener(_onTitleTextChanged);
  }

  @override
  void dispose() {
    _titleFocusNode.removeListener(_onTitleFocusChange);
    _titleCtrl.removeListener(_onTitleTextChanged);
    _titleFocusNode.dispose();
    _titleCtrl.dispose();
    super.dispose();
  }

  void _onTitleFocusChange() {
    if (!mounted) return;
    setState(() {
      _isTitleFocused = _titleFocusNode.hasFocus;
    });
  }

  void _onTitleTextChanged() {
    if (!mounted) return;
    setState(() {
      if (_nameError != null && _titleCtrl.text.trim().isNotEmpty) {
        _nameError = null;
      }
    });
  }

  void _focusTitleInput() {
    _titleFocusNode.requestFocus();
    final len = _titleCtrl.text.length;
    _titleCtrl.selection = TextSelection.collapsed(offset: len);
  }

  void _pickHistoryTitle(String title) {
    unawaited(HapticFeedback.selectionClick());
    _titleCtrl.value = TextEditingValue(
      text: title,
      selection: TextSelection.collapsed(offset: title.length),
    );
    _titleFocusNode.unfocus();
    setState(() {
      _nameError = null;
    });
  }

  Future<int?> _pickTimeMinutes(int initialMinutes) async {
    final safeMin = initialMinutes.clamp(0, AppConstants.minutesPerDay - 1);
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: safeMin ~/ 60, minute: safeMin % 60),
      cancelText: '取消',
      confirmText: '确定',
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null) return null;
    return picked.hour * 60 + picked.minute;
  }

  Future<void> _pickStartTime() async {
    _titleFocusNode.unfocus();
    final picked = await _pickTimeMinutes(_startMinutes);
    if (!mounted || picked == null) return;
    setState(() {
      _startMinutes = picked.clamp(0, AppConstants.minutesPerDay - 30);
      if (_endMinutes < _startMinutes + 30) {
        _endMinutes = (_startMinutes + 60).clamp(
          _startMinutes + 30,
          AppConstants.minutesPerDay,
        );
      }
    });
  }

  Future<void> _pickEndTime() async {
    _titleFocusNode.unfocus();
    final picked = await _pickTimeMinutes(
      _endMinutes == AppConstants.minutesPerDay ? 23 * 60 + 59 : _endMinutes,
    );
    if (!mounted || picked == null) return;
    setState(() {
      final resolved = picked == 0 ? AppConstants.minutesPerDay : picked;
      _endMinutes = resolved.clamp(
        _startMinutes + 30,
        AppConstants.minutesPerDay,
      );
    });
  }

  void _handleSave() {
    final trimmed = _titleCtrl.text.trim();
    if (trimmed.isEmpty) {
      unawaited(HapticFeedback.lightImpact());
      setState(() => _nameError = '请先输入节点名称');
      _focusTitleInput();
      return;
    }

    unawaited(HapticFeedback.selectionClick());
    final value = NodeEditorValue(
      title: trimmed,
      colorArgb: _colorArgb,
      iconIndex: _iconIndex,
      startMinutes: _hasTime ? _startMinutes : null,
      endMinutes: _hasTime ? _endMinutes : null,
    );
    if (widget.recordUsedTitleOnSave) {
      ref.read(eventAxisProvider.notifier).recordUsedNodeTitle(trimmed);
    }
    Navigator.of(
      context,
    ).pop(NodeEditorValueResult(action: NodeEditorAction.saved, value: value));
  }

  void _handleArchive() {
    unawaited(HapticFeedback.lightImpact());
    Navigator.of(
      context,
    ).pop(const NodeEditorValueResult(action: NodeEditorAction.archived));
  }

  void _handleDelete() {
    unawaited(HapticFeedback.lightImpact());
    Navigator.of(
      context,
    ).pop(const NodeEditorValueResult(action: NodeEditorAction.deleted));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);
    final axisState = ref.watch(eventAxisProvider);
    final colorStyle = DeckColorStyle.fromStorageKey(
      ref.watch(settingsProvider.select((s) => s.deckColorStyle)),
    );
    final visual = AppColors.resolveDeckVisual(
      style: colorStyle,
      accent: Color(_colorArgb),
      dark: dark,
      selected: true,
      scheme: scheme,
    );

    final historyTitles = axisState.usedNodeTitles.isNotEmpty
        ? axisState.usedNodeTitles
        : EventAxisState.quickTriggers;
    final currentTrimmed = _titleCtrl.text.trim();
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.88;
    final animDuration = AppMotion.resolve(context, AppMotion.fast);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        key: const Key('nodeEditorSheet'),
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => _titleFocusNode.unfocus(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // 顶部拖手
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.outlineVariant,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ),
              // 顶栏：取消 / 标题 / 保存
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 2, 12, 8),
                child: Row(
                  children: <Widget>[
                    TextButton(
                      key: const Key('nodeEditorCancelBtn'),
                      style: TextButton.styleFrom(
                        minimumSize: Size(minTarget, minTarget),
                        foregroundColor: scheme.onSurfaceVariant,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                    Expanded(
                      child: Text(
                        widget.sheetTitle,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    FilledButton(
                      key: const Key('nodeEditorSaveBtn'),
                      style: FilledButton.styleFrom(
                        minimumSize: Size(64, math.max(38.0, minTarget - 8)),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: _handleSave,
                      child: const Text(
                        '保存',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
              // 主滚动内容区
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      // 1. 顶部极简实时预览卡片（标题点击直接改）
                      Row(
                        children: <Widget>[
                          Text(
                            '实时卡片预览（点击标题直接改名）',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              widget.sourceTag ??
                                  (_hasTime ? '带时间段' : '无时间段'),
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      AnimatedContainer(
                        key: const Key('nodeEditorPreviewCard'),
                        duration: animDuration,
                        curve: AppMotion.emphasized,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: visual.fill,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: _nameError != null
                                ? scheme.error
                                : visual.border,
                            width: visual.borderWidth,
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: visual.iconBg,
                                shape: visual.iconShape,
                                borderRadius:
                                    visual.iconShape == BoxShape.circle
                                    ? null
                                    : BorderRadius.circular(9),
                              ),
                              child: Icon(
                                periodSlotIconAt(_iconIndex),
                                size: 17,
                                color: visual.iconColor,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: TextField(
                                      key: const Key('nodeEditorNameInput'),
                                      controller: _titleCtrl,
                                      focusNode: _titleFocusNode,
                                      maxLength: 20,
                                      maxLines: 1,
                                      textInputAction: TextInputAction.done,
                                      cursorColor: visual.iconColor,
                                      onSubmitted: (_) =>
                                          _titleFocusNode.unfocus(),
                                      style: AppTextStyles.blockTitle.copyWith(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: visual.textColor,
                                      ),
                                      decoration: InputDecoration(
                                        filled: false,
                                        isDense: true,
                                        counterText: '',
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                              vertical: 4,
                                            ),
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                        hintText: '点击输入节点名称…',
                                        hintStyle: AppTextStyles.blockTitle
                                            .copyWith(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w500,
                                              color: visual.textColor
                                                  .withValues(alpha: 0.45),
                                            ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  InkWell(
                                    key: const Key('nodeEditorInlineEditCue'),
                                    borderRadius: BorderRadius.circular(999),
                                    onTap: _focusTitleInput,
                                    child: Padding(
                                      padding: const EdgeInsets.all(4),
                                      child: Icon(
                                        Icons.edit_outlined,
                                        size: 15,
                                        color: visual.iconColor.withValues(
                                          alpha: _isTitleFocused ? 0.95 : 0.6,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (_hasTime) ...<Widget>[
                              const SizedBox(width: 6),
                              Container(
                                key: const Key('nodeEditorPreviewTimePill'),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: dark
                                      ? Colors.white.withValues(alpha: 0.12)
                                      : Colors.black.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${PeriodSlot.formatMinutes(_startMinutes)}–${PeriodSlot.formatMinutes(_endMinutes)}',
                                  style: AppTextStyles.axisTick.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: visual.textColor.withValues(
                                      alpha: 0.88,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (_nameError != null) ...<Widget>[
                        const SizedBox(height: 6),
                        Text(
                          _nameError!,
                          key: const Key('nodeEditorNameError'),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),

                      // 2. 用过的历史节点名称胶囊区
                      Row(
                        children: <Widget>[
                          Icon(
                            Icons.history_outlined,
                            size: 15,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '用过的历史节点名称',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        key: const Key('nodeEditorHistoryWrap'),
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          for (final item in historyTitles)
                            _HistoryNameChip(
                              chipKey: ValueKey<String>(
                                'nodeEditorHistoryChip-$item',
                              ),
                              label: item,
                              selected: currentTrimmed == item,
                              selectedFill: visual.fill,
                              selectedBorder: visual.border,
                              selectedText: visual.textColor,
                              dark: dark,
                              scheme: scheme,
                              onTap: () => _pickHistoryTitle(item),
                            ),
                        ],
                      ),

                      if (widget.allowTimeRange) ...<Widget>[
                        const SizedBox(height: 16),
                        // 3. 时间段（可选）按需展开卡片
                        Container(
                          decoration: BoxDecoration(
                            color: dark
                                ? scheme.surfaceContainer
                                : scheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: scheme.outlineVariant.withValues(
                                alpha: dark ? 0.55 : 0.75,
                              ),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  12,
                                  12,
                                  12,
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Text(
                                            '时间段（可选）',
                                            style: theme.textTheme.titleSmall
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w700,
                                                  color: scheme.onSurface,
                                                ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            _hasTime
                                                ? '带时间段的节点'
                                                : '默认无时间段',
                                            key: const Key(
                                              'nodeEditorTimeHintText',
                                            ),
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color:
                                                      scheme.onSurfaceVariant,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    _TimeTogglePill(
                                      buttonKey: const Key(
                                        'nodeEditorTimeToggleBtn',
                                      ),
                                      enabled: _hasTime,
                                      scheme: scheme,
                                      onTap: () {
                                        _titleFocusNode.unfocus();
                                        unawaited(
                                          HapticFeedback.selectionClick(),
                                        );
                                        setState(() => _hasTime = !_hasTime);
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              AnimatedSize(
                                duration: animDuration,
                                curve: AppMotion.emphasized,
                                alignment: Alignment.topCenter,
                                child: _hasTime
                                    ? Column(
                                        children: <Widget>[
                                          Divider(
                                            height: 1,
                                            thickness: 1,
                                            color: scheme.outlineVariant
                                                .withValues(alpha: 0.65),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                              14,
                                              12,
                                              14,
                                              14,
                                            ),
                                            child: Row(
                                              children: <Widget>[
                                                Expanded(
                                                  child: _TimePickerField(
                                                    buttonKey: const Key(
                                                      'nodeEditorStartTimeBtn',
                                                    ),
                                                    label: '开始时间',
                                                    formattedTime:
                                                        PeriodSlot.formatMinutes(
                                                          _startMinutes,
                                                        ),
                                                    minTarget: minTarget,
                                                    dark: dark,
                                                    scheme: scheme,
                                                    onTap: () => unawaited(
                                                      _pickStartTime(),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: _TimePickerField(
                                                    buttonKey: const Key(
                                                      'nodeEditorEndTimeBtn',
                                                    ),
                                                    label: '结束时间',
                                                    formattedTime:
                                                        PeriodSlot.formatMinutes(
                                                          _endMinutes,
                                                        ),
                                                    minTarget: minTarget,
                                                    dark: dark,
                                                    scheme: scheme,
                                                    onTap: () => unawaited(
                                                      _pickEndTime(),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 16),

                      // 4. 和谐 8 色双层圆点色盘
                      Text(
                        '主题色板',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: <Widget>[
                          for (final argb in AppColors.nodePaletteArgb)
                            Expanded(
                              child: Center(
                                child: _ColorRingSwatch(
                                  swatchKey: ValueKey<String>(
                                    'nodeEditorColor-$argb',
                                  ),
                                  color: Color(argb),
                                  selected: _colorArgb == argb,
                                  minTarget: minTarget,
                                  dark: dark,
                                  onTap: () {
                                    _titleFocusNode.unfocus();
                                    unawaited(HapticFeedback.selectionClick());
                                    setState(() => _colorArgb = argb);
                                  },
                                ),
                              ),
                            ),
                        ],
                      ),

                      const SizedBox(height: 16),

                      // 5. 12 枚简约线条图标网格（6 × 2）
                      Text(
                        '简约线条图标',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      _IconGridPicker(
                        selectedIndex: _iconIndex,
                        selectedFill: visual.fill,
                        selectedBorder: Color(_colorArgb),
                        selectedIconColor: visual.iconColor,
                        minTarget: minTarget,
                        dark: dark,
                        scheme: scheme,
                        onSelect: (idx) {
                          _titleFocusNode.unfocus();
                          unawaited(HapticFeedback.selectionClick());
                          setState(() => _iconIndex = idx);
                        },
                      ),

                      // 6. 已有节点操作区：归档 & 删除
                      if (widget.isEditing) ...<Widget>[
                        const SizedBox(height: 18),
                        Divider(
                          height: 1,
                          thickness: 1,
                          color: scheme.outlineVariant.withValues(alpha: 0.7),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: <Widget>[
                            if (widget.allowArchive) ...<Widget>[
                              Expanded(
                                child: OutlinedButton.icon(
                                  key: const Key('nodeEditorArchiveBtn'),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: Size(minTarget, minTarget),
                                    foregroundColor: scheme.onSurface,
                                    side: BorderSide(
                                      color: scheme.outlineVariant,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  onPressed: _handleArchive,
                                  icon: const Icon(
                                    Icons.archive_outlined,
                                    size: 18,
                                  ),
                                  label: const Text(
                                    '归档节点',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: OutlinedButton.icon(
                                key: const Key('nodeEditorDeleteBtn'),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: Size(minTarget, minTarget),
                                  foregroundColor: scheme.error,
                                  side: BorderSide(
                                    color: scheme.error.withValues(alpha: 0.45),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                onPressed: _handleDelete,
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  widget.allowArchive ? '删除' : '删除节点',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ],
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
  }
}

class _HistoryNameChip extends StatelessWidget {
  const _HistoryNameChip({
    required this.chipKey,
    required this.label,
    required this.selected,
    required this.selectedFill,
    required this.selectedBorder,
    required this.selectedText,
    required this.dark,
    required this.scheme,
    required this.onTap,
  });

  final Key chipKey;
  final String label;
  final bool selected;
  final Color selectedFill;
  final Color selectedBorder;
  final Color selectedText;
  final bool dark;
  final ColorScheme scheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? selectedFill
        : scheme.surfaceContainerHigh.withValues(alpha: dark ? 0.7 : 0.78);
    final borderColor = selected
        ? selectedBorder
        : scheme.outlineVariant.withValues(alpha: dark ? 0.55 : 0.72);
    final textColor = selected ? selectedText : scheme.onSurfaceVariant;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: chipKey,
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: borderColor,
              width: selected ? 1.3 : 1.0,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: textColor,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _TimeTogglePill extends StatelessWidget {
  const _TimeTogglePill({
    required this.buttonKey,
    required this.enabled,
    required this.scheme,
    required this.onTap,
  });

  final Key buttonKey;
  final bool enabled;
  final ColorScheme scheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: enabled ? scheme.primary : Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: buttonKey,
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: enabled
                  ? scheme.primary
                  : scheme.primary.withValues(alpha: 0.45),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (!enabled) ...<Widget>[
                Icon(Icons.add_outlined, size: 15, color: scheme.primary),
                const SizedBox(width: 3),
              ],
              Text(
                enabled ? '已开启 · 关闭' : '添加时间段',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: enabled ? scheme.onPrimary : scheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TimePickerField extends StatelessWidget {
  const _TimePickerField({
    required this.buttonKey,
    required this.label,
    required this.formattedTime,
    required this.minTarget,
    required this.dark,
    required this.scheme,
    required this.onTap,
  });

  final Key buttonKey;
  final String label;
  final String formattedTime;
  final double minTarget;
  final bool dark;
  final ColorScheme scheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        Material(
          color: dark
              ? scheme.surfaceContainerHigh
              : scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: buttonKey,
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Container(
              constraints: BoxConstraints(minHeight: math.max(42.0, minTarget - 4)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(
                    alpha: dark ? 0.55 : 0.85,
                  ),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      formattedTime,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: AppTextStyles.tabularFigures,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.schedule_outlined,
                    size: 17,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ColorRingSwatch extends StatelessWidget {
  const _ColorRingSwatch({
    required this.swatchKey,
    required this.color,
    required this.selected,
    required this.minTarget,
    required this.dark,
    required this.onTap,
  });

  final Key swatchKey;
  final Color color;
  final bool selected;
  final double minTarget;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: swatchKey,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: math.max(40.0, minTarget - 4),
        child: Center(
          child: AnimatedContainer(
            duration: AppMotion.resolve(context, AppMotion.fast),
            width: selected ? 34 : 28,
            height: selected ? 34 : 28,
            padding: EdgeInsets.all(selected ? 2.5 : 0),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: selected
                  ? Border.all(color: color, width: 2.0)
                  : Border.all(
                      color: Colors.white.withValues(alpha: dark ? 0.14 : 0.72),
                      width: 1.0,
                    ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
              ),
              child: selected
                  ? const Center(
                      child: Icon(
                        Icons.check_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _IconGridPicker extends StatelessWidget {
  const _IconGridPicker({
    required this.selectedIndex,
    required this.selectedFill,
    required this.selectedBorder,
    required this.selectedIconColor,
    required this.minTarget,
    required this.dark,
    required this.scheme,
    required this.onSelect,
  });

  final int selectedIndex;
  final Color selectedFill;
  final Color selectedBorder;
  final Color selectedIconColor;
  final double minTarget;
  final bool dark;
  final ColorScheme scheme;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    const columns = 6;
    final rows = (kPeriodSlotIcons.length / columns).ceil();
    final cellHeight = math.max(44.0, minTarget - 2);

    return Column(
      children: <Widget>[
        for (int r = 0; r < rows; r++) ...<Widget>[
          if (r > 0) const SizedBox(height: 8),
          Row(
            children: <Widget>[
              for (int c = 0; c < columns; c++) ...<Widget>[
                if (c > 0) const SizedBox(width: 8),
                Expanded(
                  child: _buildCell(
                    context,
                    index: r * columns + c,
                    cellHeight: cellHeight,
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildCell(
    BuildContext context, {
    required int index,
    required double cellHeight,
  }) {
    if (index >= kPeriodSlotIcons.length) {
      return SizedBox(height: cellHeight);
    }
    final active = selectedIndex == index;
    return Material(
      color: active
          ? selectedFill
          : scheme.surfaceContainerHigh.withValues(alpha: dark ? 0.55 : 0.72),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey<String>('nodeEditorIcon-$index'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => onSelect(index),
        child: Container(
          height: cellHeight,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active ? selectedBorder : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Icon(
            kPeriodSlotIcons[index],
            size: 20,
            color: active ? selectedIconColor : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
