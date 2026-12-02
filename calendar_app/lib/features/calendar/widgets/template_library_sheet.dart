import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/settings_provider.dart';
import 'node_category_deck.dart' show periodSlotIconAt;
import 'node_editor_sheet.dart';

/// 打开「行为链模板库」底部大圆角抽屉（支持列表排序、原位改名备注、主界面画风节点编辑与修改历史撤回）。
Future<void> showChainTemplatesSheet({
  required BuildContext context,
  required WidgetRef ref,
  required DateTime day,
  required void Function(String templateName, ChainDayData? previousSnapshot)
  onApplied,
}) {
  return _presentTemplateModal<void>(
    context,
    builder: (sheetContext) => _ChainTemplatesSheet(
      day: day,
      onApplied: (name, snap) {
        Navigator.of(sheetContext).pop();
        onApplied(name, snap);
      },
    ),
  );
}

Future<T?> _presentTemplateModal<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  final scheme = Theme.of(context).colorScheme;
  final dark = context.isDark;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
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
    builder: builder,
  );
}

enum _InlineEditField { name, note }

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
  String? _activeTemplateId;
  String? _inlineTplId;
  _InlineEditField? _inlineField;
  VoidCallback? _flushInlineEditCallback;

  String? _toastMessage;
  String? _toastUndoHistoryId;
  Timer? _toastTimer;

  @override
  void dispose() {
    _toastTimer?.cancel();
    super.dispose();
  }

  void _startInlineEdit(String tplId, _InlineEditField field) {
    if (_inlineTplId == tplId && _inlineField == field) return;
    _flushInlineEdit();
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _inlineTplId = tplId;
      _inlineField = field;
    });
  }

  void _registerFlushCallback(VoidCallback cb) {
    _flushInlineEditCallback = cb;
  }

  void _unregisterFlushCallback(VoidCallback cb) {
    if (identical(_flushInlineEditCallback, cb)) {
      _flushInlineEditCallback = null;
    }
  }

  void _flushInlineEdit() {
    _flushInlineEditCallback?.call();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _commitInlineEdit(String tplId, _InlineEditField field, String rawValue) {
    final axis = ref.read(eventAxisProvider.notifier);
    var changed = false;
    if (field == _InlineEditField.name) {
      changed = axis.renameTemplate(tplId, rawValue);
    } else {
      changed = axis.updateTemplateNote(tplId, rawValue);
    }
    if (mounted) {
      setState(() {
        if (_inlineTplId == tplId && _inlineField == field) {
          _inlineTplId = null;
          _inlineField = null;
          _flushInlineEditCallback = null;
        }
      });
    }
    if (changed) {
      _showToastWithLatestUndo(
        field == _InlineEditField.name ? '模板名称已自动保存' : '模板备注已自动保存',
      );
    }
  }

  void _showToastWithLatestUndo(String message) {
    final latestHistoryId =
        ref.read(eventAxisProvider).templateHistory.firstOrNull?.id;
    _showToast(message, undoHistoryId: latestHistoryId);
  }

  void _showToast(String message, {String? undoHistoryId}) {
    if (!mounted) return;
    _toastTimer?.cancel();
    setState(() {
      _toastMessage = message;
      _toastUndoHistoryId = undoHistoryId;
    });
    _toastTimer = Timer(AppConstants.undoSnackbarDuration, () {
      if (!mounted) return;
      setState(() {
        _toastMessage = null;
        _toastUndoHistoryId = null;
      });
    });
  }

  void _hideToast() {
    _toastTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _toastMessage = null;
      _toastUndoHistoryId = null;
    });
  }

  void _undoHistoryEntry(String historyId) {
    _flushInlineEdit();
    final entry = ref
        .read(eventAxisProvider.notifier)
        .restoreTemplateHistory(historyId);
    if (entry == null) return;
    unawaited(HapticFeedback.lightImpact());
    if (_activeTemplateId != null) {
      final stillExists = ref
          .read(eventAxisProvider)
          .templates
          .any((t) => t.id == _activeTemplateId);
      if (!stillExists) {
        setState(() => _activeTemplateId = null);
      }
    }
    _showToast('已撤回：${entry.summary}');
  }

  void _openTemplateEditor(String tplId) {
    _flushInlineEdit();
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _activeTemplateId = tplId;
    });
  }

  void _closeTemplateEditor() {
    _flushInlineEdit();
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _activeTemplateId = null;
    });
  }

  Future<void> _openSaveTodayDialog() async {
    _flushInlineEdit();
    final axis = ref.read(eventAxisProvider.notifier);
    final activeNodes = axis.resolveUnifiedFlowNodes(widget.day);
    if (activeNodes.isEmpty) {
      _showToast('今日暂无活跃节点，无法存为模板');
      return;
    }

    final result = await showDialog<({String name, String note})>(
      context: context,
      builder: (_) => _SaveTodayTemplateDialog(
        monthDayLabel: TimeUtils.monthDay(widget.day),
        nodeCount: activeNodes.length,
      ),
    );

    if (!mounted || result == null) return;
    final saved = axis.saveCurrentAsTemplate(
      widget.day,
      result.name,
      note: result.note,
    );
    if (saved != null) {
      unawaited(HapticFeedback.lightImpact());
      _showToastWithLatestUndo('已保存模板「${saved.name}」');
    }
  }

  Future<void> _openHistorySheet() async {
    _flushInlineEdit();
    unawaited(HapticFeedback.selectionClick());
    final restored = await _presentTemplateModal<TemplateHistoryEntry>(
      context,
      builder: (_) => const _TemplateHistorySheet(),
    );
    if (!mounted || restored == null) return;
    if (_activeTemplateId != null) {
      final exists = ref
          .read(eventAxisProvider)
          .templates
          .any((t) => t.id == _activeTemplateId);
      if (!exists) {
        setState(() => _activeTemplateId = null);
      }
    }
    _showToast('已撤回：${restored.summary}');
  }

  Future<void> _handleDeleteTemplate(ChainTemplate tpl) async {
    _flushInlineEdit();
    unawaited(HapticFeedback.lightImpact());
    final deleted = ref
        .read(eventAxisProvider.notifier)
        .deleteTemplate(tpl.id);
    if (!deleted) return;
    if (_activeTemplateId == tpl.id) {
      setState(() => _activeTemplateId = null);
    }
    _showToastWithLatestUndo('已删除模板「${tpl.name}」');
  }

  Future<void> _handleRequestApply(
    ChainTemplate tpl, {
    required bool replace,
  }) async {
    _flushInlineEdit();
    if (tpl.nodes.isEmpty) {
      _showToast('该模板暂无节点，请先点击编辑节点添加');
      return;
    }

    final axisState = ref.read(eventAxisProvider);
    final axis = ref.read(eventAxisProvider.notifier);

    if (axisState.skipTemplateApplyConfirm) {
      unawaited(HapticFeedback.selectionClick());
      final snap = axis.applyTemplate(widget.day, tpl.id, replace: replace);
      widget.onApplied(tpl.name, snap);
      return;
    }

    var dontAsk = false;
    final minTarget = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          key: const Key('templateApplyConfirmDialog'),
          title: Text(replace ? '替换当天节点？' : '追加到当天末尾？'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                replace
                    ? '将用模板「${tpl.name}」的 ${tpl.nodes.length} 个节点替换今天当前的节点骨架（已有日程不会丢失）。'
                    : '将把模板「${tpl.name}」的 ${tpl.nodes.length} 个节点追加到今天现有节点后面。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 12),
              InkWell(
                key: const Key('templateApplyDontAskRow'),
                borderRadius: BorderRadius.circular(10),
                onTap: () => setDialogState(() => dontAsk = !dontAsk),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: Checkbox(
                          key: const Key('templateApplyDontAskCheckbox'),
                          value: dontAsk,
                          onChanged: (v) =>
                              setDialogState(() => dontAsk = v ?? false),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '不再提示（之后直接执行）',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
              ),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('templateApplyConfirmBtn'),
              style: FilledButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );

    if (!mounted || confirmed != true) return;
    if (dontAsk) {
      axis.setSkipTemplateApplyConfirm(true);
    }
    unawaited(HapticFeedback.selectionClick());
    final snap = axis.applyTemplate(widget.day, tpl.id, replace: replace);
    widget.onApplied(tpl.name, snap);
  }

  Future<void> _openNodeEditorForTemplate(
    ChainTemplate tpl, {
    int? nodeIndex,
  }) async {
    _flushInlineEdit();
    final isNew = nodeIndex == null;
    final existing = isNew ? null : tpl.nodes[nodeIndex];
    final defaultColor =
        AppColors.nodePaletteArgb[tpl.nodes.length %
            AppColors.nodePaletteArgb.length];

    final result = await showNodeEditorValueSheet(
      context: context,
      initialValue: existing != null
          ? NodeEditorValue(
              title: existing.title,
              colorArgb: existing.colorArgb,
              iconIndex: existing.iconIndex,
              startMinutes: existing.startMinutes,
              endMinutes: existing.endMinutes,
            )
          : NodeEditorValue(
              title: '',
              colorArgb: defaultColor,
              iconIndex: TriggerNode.defaultIconIndex,
            ),
      title: isNew ? '新增模板节点' : '编辑模板节点',
      sourceTag: '来自模板 · 共用编辑器',
      isEditing: !isNew,
      allowArchive: false,
      allowTimeRange: true,
      recordUsedTitleOnSave: true,
    );

    if (!mounted || result == null) return;
    final axis = ref.read(eventAxisProvider.notifier);

    if (result.action == NodeEditorAction.deleted && !isNew) {
      final deleted = axis.deleteTemplateNode(tpl.id, nodeIndex);
      if (deleted) {
        _showToastWithLatestUndo('已删除节点「${existing!.title}」');
      }
      return;
    }

    if (result.action == NodeEditorAction.saved && result.value != null) {
      final val = result.value!;
      final nextNode = ChainTemplateNode(
        title: val.title,
        colorArgb: val.colorArgb,
        iconIndex: val.iconIndex,
        startMinutes: val.startMinutes,
        endMinutes: val.endMinutes,
      );
      if (isNew) {
        if (axis.addTemplateNode(tpl.id, nextNode)) {
          _showToastWithLatestUndo('已新增模板节点「${val.title}」');
        }
      } else {
        if (axis.updateTemplateNode(tpl.id, nodeIndex, nextNode)) {
          _showToastWithLatestUndo('已保存模板节点「${val.title}」');
        }
      }
    }
  }

  void _deleteNodeFromTemplate(ChainTemplate tpl, int nodeIndex) {
    _flushInlineEdit();
    if (nodeIndex < 0 || nodeIndex >= tpl.nodes.length) return;
    final title = tpl.nodes[nodeIndex].title;
    unawaited(HapticFeedback.lightImpact());
    if (ref
        .read(eventAxisProvider.notifier)
        .deleteTemplateNode(tpl.id, nodeIndex)) {
      _showToastWithLatestUndo('已删除节点「$title」');
    }
  }

  @override
  Widget build(BuildContext context) {
    final axisState = ref.watch(eventAxisProvider);
    final colorStyle = DeckColorStyle.fromStorageKey(
      ref.watch(settingsProvider.select((s) => s.deckColorStyle)),
    );
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.9;
    final minSheetHeight = MediaQuery.sizeOf(context).height * 0.68;

    final activeTpl = _activeTemplateId == null
        ? null
        : axisState.templates
              .where((t) => t.id == _activeTemplateId)
              .firstOrNull;
    final inChainEditor = activeTpl != null;
    final historyCount = axisState.templateHistory.length;

    return PopScope(
      canPop: !inChainEditor,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inChainEditor) {
          _closeTemplateEditor();
        }
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: ConstrainedBox(
          key: const Key('templateLibrarySheet'),
          constraints: BoxConstraints(
            minHeight: math.min(minSheetHeight, maxSheetHeight),
            maxHeight: maxSheetHeight,
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _flushInlineEdit,
            child: Stack(
              children: <Widget>[
                Column(
                  mainAxisSize: MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    // 顶部居中拖手条
                    Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 2),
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
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: AppMotion.resolve(context, AppMotion.fast),
                        switchInCurve: AppMotion.emphasized,
                        switchOutCurve: AppMotion.exit,
                        child: inChainEditor
                            ? _buildChainEditorPage(
                                context: context,
                                tpl: activeTpl,
                                historyCount: historyCount,
                                colorStyle: colorStyle,
                                scheme: scheme,
                                dark: dark,
                              )
                            : _buildTemplateListPage(
                                context: context,
                                templates: axisState.templates,
                                historyCount: historyCount,
                                colorStyle: colorStyle,
                                scheme: scheme,
                                dark: dark,
                              ),
                      ),
                    ),
                  ],
                ),
                // 弹层底部悬浮轻提示（支持一键撤回，不会被模态底板遮挡）
                if (_toastMessage != null)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 14,
                    child: _SheetFloatingToast(
                      message: _toastMessage!,
                      undoLabel: _toastUndoHistoryId != null ? '撤回' : null,
                      onUndo: _toastUndoHistoryId == null
                          ? null
                          : () {
                              final id = _toastUndoHistoryId!;
                              _hideToast();
                              _undoHistoryEntry(id);
                            },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTemplateListPage({
    required BuildContext context,
    required List<ChainTemplate> templates,
    required int historyCount,
    required DeckColorStyle colorStyle,
    required ColorScheme scheme,
    required bool dark,
  }) {
    final theme = Theme.of(context);
    final minTarget = UiScale.minTouchTargetOf(context);
    final axis = ref.read(eventAxisProvider.notifier);

    return Column(
      key: const ValueKey<String>('tplListView'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 简洁顶栏：标题「行为链模板库」+ 右上角「修改历史」（带角标）+「将今日存为模板」
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 12, 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 310;
              return Row(
                children: <Widget>[
                  IconButton(
                    key: const Key('closeTemplateLibraryBtn'),
                    tooltip: '关闭',
                    style: IconButton.styleFrom(
                      minimumSize: Size(
                        math.min(minTarget, 42),
                        math.min(minTarget, 42),
                      ),
                      padding: EdgeInsets.zero,
                    ),
                    onPressed: () {
                      _flushInlineEdit();
                      Navigator.of(context).pop();
                    },
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '行为链模板库',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    flex: 0,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          _HistoryBadgeButton(
                            buttonKey: const Key('tplHistoryBtn'),
                            count: historyCount,
                            minTarget: minTarget,
                            scheme: scheme,
                            onTap: () => unawaited(_openHistorySheet()),
                          ),
                          const SizedBox(width: 6),
                          FilledButton.icon(
                            key: const Key('openSaveTodayTemplateBtn'),
                            style: FilledButton.styleFrom(
                              minimumSize: Size(
                                40,
                                math.max(36.0, minTarget - 10),
                              ),
                              padding: EdgeInsets.symmetric(
                                horizontal: compact ? 10 : 12,
                              ),
                              shape: const StadiumBorder(),
                            ),
                            onPressed: () => unawaited(_openSaveTodayDialog()),
                            icon: const Icon(Icons.add_outlined, size: 17),
                            label: Text(
                              compact ? '存为模板' : '将今日存为模板',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
        Expanded(
          child: templates.isEmpty
              ? _buildEmptyTemplateList(
                  context: context,
                  minTarget: minTarget,
                  scheme: scheme,
                  theme: theme,
                )
              : ReorderableListView.builder(
                  key: const Key('templateReorderList'),
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 72),
                  buildDefaultDragHandles: false,
                  proxyDecorator: (child, index, animation) => Material(
                    color: Colors.transparent,
                    elevation: 8,
                    borderRadius: BorderRadius.circular(18),
                    child: child,
                  ),
                  itemCount: templates.length,
                  onReorderItem: (oldIndex, newIndex) {
                    _flushInlineEdit();
                    unawaited(HapticFeedback.selectionClick());
                    axis.reorderTemplates(oldIndex, newIndex);
                    _showToastWithLatestUndo('已调整模板顺序');
                  },
                  itemBuilder: (context, index) {
                    final tpl = templates[index];
                    final isEditingThisCard =
                        _inlineTplId == tpl.id && _inlineField != null;
                    return Padding(
                      key: ValueKey<String>('templateRow-${tpl.id}'),
                      padding: const EdgeInsets.only(bottom: 10),
                      child: ReorderableDelayedDragStartListener(
                        index: index,
                        enabled: !isEditingThisCard,
                        child: _TemplateLibraryCard(
                          tpl: tpl,
                          index: index,
                          colorStyle: colorStyle,
                          editingName:
                              _inlineTplId == tpl.id &&
                              _inlineField == _InlineEditField.name,
                          editingNote:
                              _inlineTplId == tpl.id &&
                              _inlineField == _InlineEditField.note,
                          onRegisterFlush: _registerFlushCallback,
                          onUnregisterFlush: _unregisterFlushCallback,
                          onStartEditName: () =>
                              _startInlineEdit(tpl.id, _InlineEditField.name),
                          onStartEditNote: () =>
                              _startInlineEdit(tpl.id, _InlineEditField.note),
                          onCommitName: (v) => _commitInlineEdit(
                            tpl.id,
                            _InlineEditField.name,
                            v,
                          ),
                          onCommitNote: (v) => _commitInlineEdit(
                            tpl.id,
                            _InlineEditField.note,
                            v,
                          ),
                          onOpenEditor: () => _openTemplateEditor(tpl.id),
                          onDelete: () => unawaited(_handleDeleteTemplate(tpl)),
                          onApplyReplace: () => unawaited(
                            _handleRequestApply(tpl, replace: true),
                          ),
                          onApplyAppend: () => unawaited(
                            _handleRequestApply(tpl, replace: false),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildEmptyTemplateList({
    required BuildContext context,
    required double minTarget,
    required ColorScheme scheme,
    required ThemeData theme,
  }) {
    return Center(
      key: const Key('templateLibraryEmptyState'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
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
                  Icons.bookmarks_outlined,
                  size: 26,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '暂无行为链模板',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '可将今日节点流存为新模板，也可一键恢复内置预设或从右上角修改历史中撤回。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 8,
                children: <Widget>[
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      minimumSize: Size(minTarget, minTarget),
                    ),
                    onPressed: () => unawaited(_openSaveTodayDialog()),
                    icon: const Icon(Icons.add_outlined, size: 18),
                    label: const Text('将今日存为模板'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('restoreBuiltinTemplatesBtn'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size(minTarget, minTarget),
                    ),
                    onPressed: () {
                      unawaited(HapticFeedback.lightImpact());
                      ref
                          .read(eventAxisProvider.notifier)
                          .restoreBuiltinTemplates();
                      _showToastWithLatestUndo('已恢复内置模板');
                    },
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('恢复内置预设'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChainEditorPage({
    required BuildContext context,
    required ChainTemplate tpl,
    required int historyCount,
    required DeckColorStyle colorStyle,
    required ColorScheme scheme,
    required bool dark,
  }) {
    final theme = Theme.of(context);
    final minTarget = UiScale.minTouchTargetOf(context);
    final axis = ref.read(eventAxisProvider.notifier);
    final scaffoldBg = dark
        ? scheme.surfaceContainerLow
        : scheme.surfaceContainerLowest;
    final guideLineColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : AppColors.timelineGuideLine;

    return Column(
      key: ValueKey<String>('tplChainEditorView-${tpl.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 编辑页顶栏：「编辑模板」+ 修改历史按钮
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 12, 8),
          child: Row(
            children: <Widget>[
              IconButton(
                key: const Key('tplEditorBackBtn'),
                tooltip: '返回模板库',
                style: IconButton.styleFrom(
                  minimumSize: Size(
                    math.min(minTarget, 42),
                    math.min(minTarget, 42),
                  ),
                ),
                onPressed: _closeTemplateEditor,
                icon: Icon(
                  Icons.arrow_back_ios_new_rounded,
                  size: 18,
                  color: scheme.onSurface,
                ),
              ),
              Expanded(
                child: Text(
                  '编辑模板',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _HistoryPillButton(
                buttonKey: const Key('tplEditorHistoryBtn'),
                count: historyCount,
                minTarget: minTarget,
                scheme: scheme,
                onTap: () => unawaited(_openHistorySheet()),
              ),
            ],
          ),
        ),
        Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
        // 模板名称 & 备注原位编辑头部卡片
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: dark
                ? scheme.surfaceContainer
                : scheme.surfaceContainerLow.withValues(alpha: 0.65),
            border: Border(
              bottom: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.7),
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: _InlineEditableText(
                      displayKey: const Key('tplEditorNameDisplay'),
                      fieldKey: const Key('tplEditorNameInput'),
                      value: tpl.name,
                      placeholder: '输入模板名称…',
                      editing:
                          _inlineTplId == tpl.id &&
                          _inlineField == _InlineEditField.name,
                      maxLength: 20,
                      textStyle: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                      placeholderStyle: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                      scheme: scheme,
                      dark: dark,
                      onRegisterFlush: _registerFlushCallback,
                      onUnregisterFlush: _unregisterFlushCallback,
                      onStartEdit: () =>
                          _startInlineEdit(tpl.id, _InlineEditField.name),
                      onCommit: (v) =>
                          _commitInlineEdit(tpl.id, _InlineEditField.name, v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _TemplateBadge(builtin: tpl.builtin, scheme: scheme),
                ],
              ),
              const SizedBox(height: 4),
              _InlineEditableText(
                displayKey: const Key('tplEditorNoteDisplay'),
                fieldKey: const Key('tplEditorNoteInput'),
                value: tpl.note,
                placeholder: '点击这里写模板备注，点空白处自动保存…',
                editing:
                    _inlineTplId == tpl.id &&
                    _inlineField == _InlineEditField.note,
                maxLength: 60,
                maxLines: 2,
                textStyle: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.35,
                ),
                placeholderStyle: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                  height: 1.35,
                ),
                scheme: scheme,
                dark: dark,
                onRegisterFlush: _registerFlushCallback,
                onUnregisterFlush: _unregisterFlushCallback,
                onStartEdit: () =>
                    _startInlineEdit(tpl.id, _InlineEditField.note),
                onCommit: (v) =>
                    _commitInlineEdit(tpl.id, _InlineEditField.note, v),
              ),
            ],
          ),
        ),
        // 主界面画风（52dp 左侧垂直引导细线 + 彩色圆点 + 节点行 + 底部等宽虚线「＋ 添加节点…」）
        Expanded(
          child: ListView(
            key: const Key('tplChainTimelineBody'),
            padding: const EdgeInsets.fromLTRB(0, 12, 0, 76),
            children: <Widget>[
              if (tpl.nodes.isNotEmpty)
                SlidableAutoCloseBehavior(
                  child: ReorderableListView.builder(
                    key: const Key('tplNodeReorderList'),
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    proxyDecorator: (child, index, animation) => Material(
                      color: Colors.transparent,
                      elevation: 6,
                      borderRadius: BorderRadius.circular(12),
                      child: child,
                    ),
                    itemCount: tpl.nodes.length,
                    onReorderItem: (oldIndex, newIndex) {
                      _flushInlineEdit();
                      unawaited(HapticFeedback.selectionClick());
                      axis.reorderTemplateNodes(tpl.id, oldIndex, newIndex);
                      _showToastWithLatestUndo('已调整节点顺序');
                    },
                    itemBuilder: (context, index) {
                      final node = tpl.nodes[index];
                      return _TemplateTimelineNodeRow(
                        key: ObjectKey(node),
                        tplId: tpl.id,
                        node: node,
                        index: index,
                        isFirst: index == 0,
                        colorStyle: colorStyle,
                        guideLineColor: guideLineColor,
                        scaffoldBg: scaffoldBg,
                        scheme: scheme,
                        dark: dark,
                        onTap: () => unawaited(
                          _openNodeEditorForTemplate(tpl, nodeIndex: index),
                        ),
                        onDelete: () => _deleteNodeFromTemplate(tpl, index),
                      );
                    },
                  ),
                ),
              // 底部主界面同款等宽虚线新增行「＋ 添加节点…」
              _TemplateQuickAddRow(
                hasUpperNodes: tpl.nodes.isNotEmpty,
                guideLineColor: guideLineColor,
                scaffoldBg: scaffoldBg,
                scheme: scheme,
                dark: dark,
                onTap: () => unawaited(_openNodeEditorForTemplate(tpl)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TemplateLibraryCard extends StatelessWidget {
  const _TemplateLibraryCard({
    required this.tpl,
    required this.index,
    required this.colorStyle,
    required this.editingName,
    required this.editingNote,
    required this.onRegisterFlush,
    required this.onUnregisterFlush,
    required this.onStartEditName,
    required this.onStartEditNote,
    required this.onCommitName,
    required this.onCommitNote,
    required this.onOpenEditor,
    required this.onDelete,
    required this.onApplyReplace,
    required this.onApplyAppend,
  });

  final ChainTemplate tpl;
  final int index;
  final DeckColorStyle colorStyle;
  final bool editingName;
  final bool editingNote;
  final ValueChanged<VoidCallback> onRegisterFlush;
  final ValueChanged<VoidCallback> onUnregisterFlush;
  final VoidCallback onStartEditName;
  final VoidCallback onStartEditNote;
  final ValueChanged<String> onCommitName;
  final ValueChanged<String> onCommitNote;
  final VoidCallback onOpenEditor;
  final VoidCallback onDelete;
  final VoidCallback onApplyReplace;
  final VoidCallback onApplyAppend;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);

    return Container(
      key: ValueKey<String>('templateCard-${tpl.id}'),
      decoration: BoxDecoration(
        color: dark ? scheme.surfaceContainer : scheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: dark ? 0.55 : 0.8),
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.16 : 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // 卡片头部：名称 + 徽章 + 备注 + 编辑节点 / 删除 / 拖把
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: _InlineEditableText(
                              displayKey: ValueKey<String>(
                                'tplCardName-${tpl.id}',
                              ),
                              fieldKey: ValueKey<String>(
                                'tplCardNameInput-${tpl.id}',
                              ),
                              value: tpl.name,
                              placeholder: '模板名称',
                              editing: editingName,
                              maxLength: 20,
                              textStyle: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurface,
                              ),
                              placeholderStyle: theme.textTheme.titleSmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                              scheme: scheme,
                              dark: dark,
                              onRegisterFlush: onRegisterFlush,
                              onUnregisterFlush: onUnregisterFlush,
                              onStartEdit: onStartEditName,
                              onCommit: onCommitName,
                            ),
                          ),
                          const SizedBox(width: 6),
                          _TemplateBadge(builtin: tpl.builtin, scheme: scheme),
                        ],
                      ),
                      const SizedBox(height: 3),
                      _InlineEditableText(
                        displayKey: ValueKey<String>('tplCardNote-${tpl.id}'),
                        fieldKey: ValueKey<String>(
                          'tplCardNoteInput-${tpl.id}',
                        ),
                        value: tpl.note,
                        placeholder: '点击添加模板备注…',
                        editing: editingNote,
                        maxLength: 60,
                        maxLines: 2,
                        textStyle: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                        placeholderStyle: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
                        ),
                        scheme: scheme,
                        dark: dark,
                        onRegisterFlush: onRegisterFlush,
                        onUnregisterFlush: onUnregisterFlush,
                        onStartEdit: onStartEditNote,
                        onCommit: onCommitNote,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  flex: 0,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        OutlinedButton(
                          key: ValueKey<String>('editTplNodes-${tpl.id}'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 30),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            side: BorderSide(
                              color: scheme.outlineVariant.withValues(
                                alpha: 0.85,
                              ),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                          onPressed: onOpenEditor,
                          child: Text(
                            '编辑节点',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        IconButton(
                          key: ValueKey<String>('deleteTpl-${tpl.id}'),
                          tooltip: '删除模板',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(
                            minWidth: 30,
                            minHeight: 30,
                          ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(30, 30),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.zero,
                          ),
                          onPressed: onDelete,
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        ReorderableDragStartListener(
                          key: ValueKey<String>('dragTpl-${tpl.id}'),
                          index: index,
                          child: SizedBox(
                            width: 26,
                            height: 30,
                            child: Icon(
                              Icons.drag_handle_rounded,
                              size: 18,
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.72,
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
            const SizedBox(height: 10),
            // 多彩和谐线条图标节点串联流（点击也可进入主界面画风编辑页）
            Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey<String>('tplFlowPreview-${tpl.id}'),
                borderRadius: BorderRadius.circular(12),
                onTap: onOpenEditor,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: tpl.nodes.isEmpty
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHigh.withValues(
                              alpha: 0.5,
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                Icons.add_circle_outline_rounded,
                                size: 15,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '暂无节点 · 点击进入添加节点',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : Wrap(
                          spacing: 5,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            for (int i = 0; i < tpl.nodes.length; i++) ...<Widget>[
                              _TemplateFlowNodeChip(
                                node: tpl.nodes[i],
                                colorStyle: colorStyle,
                                scheme: scheme,
                                dark: dark,
                              ),
                              if (i < tpl.nodes.length - 1)
                                Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 12,
                                  color: scheme.onSurfaceVariant.withValues(
                                    alpha: 0.45,
                                  ),
                                ),
                            ],
                          ],
                        ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            // 底部简洁操作按钮：「替换」与「追加」
            Row(
              children: <Widget>[
                Expanded(
                  child: FilledButton.tonal(
                    key: ValueKey<String>('applyReplace-${tpl.id}'),
                    style: FilledButton.styleFrom(
                      minimumSize: Size(0, math.max(38.0, minTarget - 8)),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: onApplyReplace,
                    child: const Text(
                      '替换',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    key: ValueKey<String>('applyAppend-${tpl.id}'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size(0, math.max(38.0, minTarget - 8)),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      side: BorderSide(
                        color: scheme.outlineVariant.withValues(alpha: 0.9),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: onApplyAppend,
                    child: const Text(
                      '追加',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TemplateFlowNodeChip extends StatelessWidget {
  const _TemplateFlowNodeChip({
    required this.node,
    required this.colorStyle,
    required this.scheme,
    required this.dark,
  });

  final ChainTemplateNode node;
  final DeckColorStyle colorStyle;
  final ColorScheme scheme;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final accent = Color(node.colorArgb);
    final visual = AppColors.resolveDeckVisual(
      style: colorStyle,
      accent: accent,
      dark: dark,
      selected: false,
      scheme: scheme,
    );
    final chipBorder = dark
        ? AppColors.sidebarClassicDarkAccentFor(accent).withValues(alpha: 0.42)
        : AppColors.sidebarClassicIconBgFor(accent);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: visual.fill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: chipBorder, width: 1.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            periodSlotIconAt(node.iconIndex),
            size: 13,
            color: visual.iconColor,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              node.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: visual.textColor,
              ),
            ),
          ),
          if (node.hasTimeRange) ...<Widget>[
            const SizedBox(width: 4),
            Text(
              node.rangeLabel!,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w500,
                fontFeatures: AppTextStyles.tabularFigures,
                color: visual.textColor.withValues(alpha: 0.65),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TemplateBadge extends StatelessWidget {
  const _TemplateBadge({required this.builtin, required this.scheme});

  final bool builtin;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final bg = builtin
        ? scheme.primary.withValues(alpha: 0.12)
        : const Color(0xFF10B981).withValues(alpha: 0.14);
    final fg = builtin ? scheme.primary : const Color(0xFF059669);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        builtin ? '预设' : '我的',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

class _SaveTodayTemplateDialog extends StatefulWidget {
  const _SaveTodayTemplateDialog({
    required this.monthDayLabel,
    required this.nodeCount,
  });

  final String monthDayLabel;
  final int nodeCount;

  @override
  State<_SaveTodayTemplateDialog> createState() =>
      _SaveTodayTemplateDialogState();
}

class _SaveTodayTemplateDialogState extends State<_SaveTodayTemplateDialog> {
  final _nameCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _nameCtrl.text.trim();
    final resolvedName = trimmed.isEmpty
        ? '我的${widget.monthDayLabel}节律'
        : trimmed;
    Navigator.of(context).pop((name: resolvedName, note: _noteCtrl.text.trim()));
  }

  InputDecoration _fieldDecoration(ColorScheme scheme, String hint) =>
      InputDecoration(
        hintText: hint,
        counterText: '',
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final minTarget = UiScale.minTouchTargetOf(context);
    return AlertDialog(
      key: const Key('saveTodayTemplateDialog'),
      title: const Text('将今日节点存为模板'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              '将保存 ${widget.monthDayLabel} 的 ${widget.nodeCount} 个活跃节点（含颜色、图标与时段）。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('newTemplateNameInput'),
              controller: _nameCtrl,
              autofocus: true,
              maxLength: 20,
              textInputAction: TextInputAction.next,
              decoration: _fieldDecoration(scheme, '模板名称（如：高能工作日）'),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('newTemplateNoteInput'),
              controller: _noteCtrl,
              maxLength: 60,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: _fieldDecoration(scheme, '模板备注（可选，如：适合深度专注日）'),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          style: TextButton.styleFrom(minimumSize: Size(minTarget, minTarget)),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('saveTemplateBtn'),
          style: FilledButton.styleFrom(
            minimumSize: Size(minTarget, minTarget),
          ),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// 支持「点击原位改字，失焦或回车自动保存」的统一文字组件。
class _InlineEditableText extends StatefulWidget {
  const _InlineEditableText({
    required this.displayKey,
    required this.fieldKey,
    required this.value,
    required this.placeholder,
    required this.editing,
    required this.maxLength,
    this.maxLines = 1,
    required this.textStyle,
    required this.placeholderStyle,
    required this.scheme,
    required this.dark,
    required this.onRegisterFlush,
    required this.onUnregisterFlush,
    required this.onStartEdit,
    required this.onCommit,
  });

  final Key displayKey;
  final Key fieldKey;
  final String value;
  final String placeholder;
  final bool editing;
  final int maxLength;
  final int maxLines;
  final TextStyle? textStyle;
  final TextStyle? placeholderStyle;
  final ColorScheme scheme;
  final bool dark;
  final ValueChanged<VoidCallback> onRegisterFlush;
  final ValueChanged<VoidCallback> onUnregisterFlush;
  final VoidCallback onStartEdit;
  final ValueChanged<String> onCommit;

  @override
  State<_InlineEditableText> createState() => _InlineEditableTextState();
}

class _InlineEditableTextState extends State<_InlineEditableText> {
  TextEditingController? _ctrl;
  FocusNode? _focusNode;
  bool _committed = false;

  @override
  void initState() {
    super.initState();
    if (widget.editing) {
      _activateEditor();
    }
  }

  @override
  void didUpdateWidget(covariant _InlineEditableText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.editing && !oldWidget.editing) {
      _activateEditor();
    } else if (!widget.editing && oldWidget.editing) {
      _deactivateEditor();
    }
  }

  void _activateEditor() {
    _committed = false;
    _ctrl = TextEditingController(text: widget.value);
    _focusNode = FocusNode()..addListener(_onFocusChange);
    widget.onRegisterFlush(_commitIfNeeded);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.editing || _focusNode == null) return;
      _focusNode!.requestFocus();
      _ctrl!.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _ctrl!.text.length,
      );
    });
  }

  void _deactivateEditor() {
    widget.onUnregisterFlush(_commitIfNeeded);
    _focusNode?.removeListener(_onFocusChange);
    _focusNode?.dispose();
    _ctrl?.dispose();
    _focusNode = null;
    _ctrl = null;
  }

  void _onFocusChange() {
    if (_focusNode != null && !_focusNode!.hasFocus && !_committed) {
      _commitIfNeeded();
    }
  }

  void _commitIfNeeded() {
    if (_committed || _ctrl == null) return;
    _committed = true;
    widget.onUnregisterFlush(_commitIfNeeded);
    widget.onCommit(_ctrl!.text);
  }

  @override
  void dispose() {
    _deactivateEditor();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.editing && _ctrl != null && _focusNode != null) {
      return TextFieldTapRegion(
        child: TextField(
          key: widget.fieldKey,
          controller: _ctrl,
          focusNode: _focusNode,
          maxLength: widget.maxLength,
          maxLines: widget.maxLines,
          minLines: 1,
          textInputAction: TextInputAction.done,
          style: widget.textStyle,
          onSubmitted: (_) => _commitIfNeeded(),
          onTapOutside: (_) => _focusNode?.unfocus(),
          decoration: InputDecoration(
            counterText: '',
            isDense: true,
            filled: true,
            fillColor: widget.dark
                ? widget.scheme.surfaceContainerHigh
                : widget.scheme.surfaceContainerLow,
            hintText: widget.placeholder,
            hintStyle: widget.placeholderStyle,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 5,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: widget.scheme.primary, width: 1.2),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: widget.scheme.primary, width: 1.2),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: widget.scheme.primary, width: 1.4),
            ),
          ),
        ),
      );
    }

    final isEmpty = widget.value.trim().isEmpty;
    return GestureDetector(
      key: widget.displayKey,
      behavior: HitTestBehavior.opaque,
      onTap: widget.onStartEdit,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text(
          isEmpty ? widget.placeholder : widget.value,
          maxLines: widget.maxLines,
          overflow: TextOverflow.ellipsis,
          style: isEmpty ? widget.placeholderStyle : widget.textStyle,
        ),
      ),
    );
  }
}

/// 主界面画风（52dp 左侧垂直引导细线 + 彩色圆点 + 3dp 色条节点行）的模板节点行。
class _TemplateTimelineNodeRow extends StatelessWidget {
  const _TemplateTimelineNodeRow({
    super.key,
    required this.tplId,
    required this.node,
    required this.index,
    required this.isFirst,
    required this.colorStyle,
    required this.guideLineColor,
    required this.scaffoldBg,
    required this.scheme,
    required this.dark,
    required this.onTap,
    required this.onDelete,
  });

  final String tplId;
  final ChainTemplateNode node;
  final int index;
  final bool isFirst;
  final DeckColorStyle colorStyle;
  final Color guideLineColor;
  final Color scaffoldBg;
  final ColorScheme scheme;
  final bool dark;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    const rowMinHeight = 52.0;
    final accent = Color(node.colorArgb);
    final visual = AppColors.resolveDeckVisual(
      style: colorStyle,
      accent: accent,
      dark: dark,
      selected: false,
      scheme: scheme,
    );
    final cardBorder = dark
        ? AppColors.sidebarClassicDarkAccentFor(accent).withValues(alpha: 0.4)
        : AppColors.sidebarClassicIconBgFor(accent);

    final cardContent = ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Slidable(
        key: ValueKey<String>('tplNodeSlidable-$tplId-$index'),
        groupTag: 'tpl_editor_nodes_$tplId',
        dragStartBehavior: DragStartBehavior.down,
        endActionPane: ActionPane(
          motion: const BehindMotion(),
          extentRatio: 0.25,
          dismissible: DismissiblePane(
            dismissThreshold: 0.5,
            closeOnCancel: true,
            confirmDismiss: () async {
              onDelete();
              return false;
            },
            onDismissed: () {},
          ),
          children: <Widget>[
            CustomSlidableAction(
              onPressed: (_) => onDelete(),
              backgroundColor: scheme.errorContainer,
              foregroundColor: scheme.onErrorContainer,
              borderRadius: BorderRadius.circular(10),
              padding: EdgeInsets.zero,
              child: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(Icons.delete_outline_rounded, size: 17),
                    SizedBox(width: 3),
                    Text(
                      '删除',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        child: Material(
          color: visual.fill,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: cardBorder, width: 1.0),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey<String>('tplNodeRow-$tplId-$index'),
            onTap: onTap,
            child: Stack(
              children: <Widget>[
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: AppConstants.blockStripeWidth,
                  child: ColoredBox(color: accent),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: rowMinHeight),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                    child: LayoutBuilder(
                      builder: (context, rowConstraints) {
                        final ultraCompact = rowConstraints.maxWidth < 130;
                        return Row(
                          children: <Widget>[
                            if (!ultraCompact) ...<Widget>[
                              Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  color: visual.iconBg,
                                  shape: visual.iconShape,
                                  borderRadius:
                                      visual.iconShape == BoxShape.circle
                                      ? null
                                      : BorderRadius.circular(8),
                                ),
                                child: Icon(
                                  periodSlotIconAt(node.iconIndex),
                                  size: 15,
                                  color: visual.iconColor,
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: Text(
                                node.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.blockTitle.copyWith(
                                  color: visual.textColor,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (node.hasTimeRange && !ultraCompact) ...<Widget>[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: dark
                                      ? Colors.white.withValues(alpha: 0.12)
                                      : Colors.black.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  node.rangeLabel!,
                                  style: AppTextStyles.axisTick.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: visual.textColor.withValues(
                                      alpha: 0.85,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 4),
                            Icon(
                              Icons.edit_outlined,
                              size: 15,
                              color: visual.iconColor.withValues(alpha: 0.55),
                            ),
                            ReorderableDragStartListener(
                              key: ValueKey<String>(
                                'tplNodeDrag-$tplId-$index',
                              ),
                              index: index,
                              child: SizedBox(
                                width: 28,
                                height: 32,
                                child: Icon(
                                  Icons.drag_handle_rounded,
                                  size: 18,
                                  color: visual.textColor.withValues(
                                    alpha: 0.55,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return IntrinsicHeight(
      child: Padding(
        padding: const EdgeInsets.only(right: AppConstants.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // 左侧 52dp 垂直引导细线 + 居中彩色圆点（线头严格与圆点中心对齐）
            SizedBox(
              width: AppConstants.timeAxisWidth,
              child: Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  Column(
                    children: <Widget>[
                      Expanded(
                        child: isFirst
                            ? const SizedBox.shrink()
                            : Container(width: 1, color: guideLineColor),
                      ),
                      Expanded(child: Container(width: 1, color: guideLineColor)),
                    ],
                  ),
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: scaffoldBg, width: 1.6),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: AppConstants.cardGap / 2,
                ),
                child: cardContent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 主界面同款 52dp 左侧引导轴 + 底部等宽虚线「＋ 添加节点…」行。
class _TemplateQuickAddRow extends StatelessWidget {
  const _TemplateQuickAddRow({
    required this.hasUpperNodes,
    required this.guideLineColor,
    required this.scaffoldBg,
    required this.scheme,
    required this.dark,
    required this.onTap,
  });

  final bool hasUpperNodes;
  final Color guideLineColor;
  final Color scaffoldBg;
  final ColorScheme scheme;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const rowHeight = 48.0;
    final dashColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.6)
        : AppColors.timelineGuideLine;
    final fillColor = dark
        ? scheme.surfaceContainerLowest.withValues(alpha: 0.45)
        : const Color(0xFFF8FAFC);
    final hintColor = scheme.onSurfaceVariant;

    return IntrinsicHeight(
      child: Padding(
        padding: const EdgeInsets.only(right: AppConstants.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              width: AppConstants.timeAxisWidth,
              child: Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  if (hasUpperNodes)
                    Column(
                      children: <Widget>[
                        Expanded(
                          child: Container(width: 1, color: guideLineColor),
                        ),
                        const Expanded(child: SizedBox.shrink()),
                      ],
                    ),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: scaffoldBg,
                      shape: BoxShape.circle,
                      border: Border.all(color: guideLineColor, width: 1.5),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: AppConstants.cardGap / 2,
                ),
                child: Container(
                  height: rowHeight,
                  decoration: BoxDecoration(
                    color: fillColor,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: CustomPaint(
                    painter: _TemplateDashedRRectPainter(
                      color: dashColor,
                      radius: 10,
                      strokeWidth: 1.4,
                    ),
                    child: Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: const Key('tplAddNodeRowBtn'),
                        borderRadius: BorderRadius.circular(10),
                        onTap: onTap,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Icon(
                                Icons.add_outlined,
                                size: 17,
                                color: hintColor,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  '添加节点…',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.labelLarge
                                      ?.copyWith(
                                        color: hintColor,
                                        fontWeight: FontWeight.w600,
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
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TemplateDashedRRectPainter extends CustomPainter {
  const _TemplateDashedRRectPainter({
    required this.color,
    required this.radius,
    this.strokeWidth = 1.4,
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
  bool shouldRepaint(covariant _TemplateDashedRRectPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.strokeWidth != strokeWidth;
}

class _HistoryBadgeButton extends StatelessWidget {
  const _HistoryBadgeButton({
    required this.buttonKey,
    required this.count,
    required this.minTarget,
    required this.scheme,
    required this.onTap,
  });

  final Key buttonKey;
  final int count;
  final double minTarget;
  final ColorScheme scheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final size = math.max(36.0, minTarget - 10);
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Material(
          color: Colors.transparent,
          shape: CircleBorder(
            side: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.9),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: buttonKey,
            onTap: onTap,
            child: Tooltip(
              message: '修改历史',
              child: SizedBox(
                width: size,
                height: size,
                child: Icon(
                  Icons.history_outlined,
                  size: 18,
                  color: scheme.onSurface,
                ),
              ),
            ),
          ),
        ),
        if (count > 0)
          Positioned(
            right: -3,
            top: -3,
            child: IgnorePointer(
              child: Container(
                constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: scheme.primary,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: scheme.surface, width: 1.2),
                ),
                alignment: Alignment.center,
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    fontFeatures: AppTextStyles.tabularFigures,
                    color: scheme.onPrimary,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _HistoryPillButton extends StatelessWidget {
  const _HistoryPillButton({
    required this.buttonKey,
    required this.count,
    required this.minTarget,
    required this.scheme,
    required this.onTap,
  });

  final Key buttonKey;
  final int count;
  final double minTarget;
  final ColorScheme scheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      key: buttonKey,
      style: OutlinedButton.styleFrom(
        minimumSize: Size(0, math.max(34.0, minTarget - 12)),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.9)),
        shape: const StadiumBorder(),
      ),
      onPressed: onTap,
      icon: const Icon(Icons.history_outlined, size: 15),
      label: Text(
        count > 0 ? '历史 ($count)' : '历史',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          fontFeatures: AppTextStyles.tabularFigures,
          color: scheme.onSurface,
        ),
      ),
    );
  }
}

class _TemplateHistorySheet extends ConsumerWidget {
  const _TemplateHistorySheet();

  static String _formatHistoryTime(int timestampMs) {
    if (timestampMs <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs);
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final hms = '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
    if (TimeUtils.isSameDay(dt, now)) {
      return hms;
    }
    return '${dt.month}月${dt.day}日 $hms';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(
      eventAxisProvider.select((s) => s.templateHistory),
    );
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;

    return ConstrainedBox(
      key: const Key('templateHistorySheet'),
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
            child: Row(
              children: <Widget>[
                Icon(Icons.history_outlined, size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '模板修改历史',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                if (history.isNotEmpty) ...<Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${history.length}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: AppTextStyles.tabularFigures,
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                IconButton(
                  key: const Key('closeTemplateHistoryBtn'),
                  tooltip: '关闭',
                  style: IconButton.styleFrom(
                    minimumSize: Size(minTarget, minTarget),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
          Flexible(
            child: history.isEmpty
                ? SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 30, 24, 34),
                    child: Column(
                      key: const Key('templateHistoryEmptyState'),
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHigh,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.history_toggle_off_outlined,
                            size: 26,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '暂无修改记录',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '模板改名、备注、排序、删除与增删改节点会自动记录在此（最多保留最近 ${EventAxisState.maxTemplateHistory} 条），可随时撤回。',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                    itemCount: history.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final item = history[index];
                      final timeText = _formatHistoryTime(item.timestampMs);
                      return Container(
                        key: ValueKey<String>('tplHistoryItem-${item.id}'),
                        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                        decoration: BoxDecoration(
                          color: dark
                              ? scheme.surfaceContainer
                              : scheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: scheme.outlineVariant.withValues(
                              alpha: dark ? 0.5 : 0.8,
                            ),
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    item.summary,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                  if (timeText.isNotEmpty) ...<Widget>[
                                    const SizedBox(height: 3),
                                    Text(
                                      timeText,
                                      style: AppTextStyles.axisTick.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonal(
                              key: ValueKey<String>(
                                'tplHistoryUndo-${item.id}',
                              ),
                              style: FilledButton.styleFrom(
                                minimumSize: Size(
                                  math.max(52.0, minTarget),
                                  math.max(34.0, minTarget - 12),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: () {
                                final restored = ref
                                    .read(eventAxisProvider.notifier)
                                    .restoreTemplateHistory(item.id);
                                Navigator.of(context).pop(restored);
                              },
                              child: const Text(
                                '撤回',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _SheetFloatingToast extends StatelessWidget {
  const _SheetFloatingToast({
    required this.message,
    this.undoLabel,
    this.onUndo,
  });

  final String message;
  final String? undoLabel;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const Key('templateSheetToast'),
      color: scheme.inverseSurface,
      elevation: 6,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                message,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onInverseSurface,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (undoLabel != null && onUndo != null) ...<Widget>[
              const SizedBox(width: 8),
              TextButton(
                key: const Key('templateSheetToastUndoBtn'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: scheme.inversePrimary,
                ),
                onPressed: onUndo,
                child: Text(
                  undoLabel!,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
