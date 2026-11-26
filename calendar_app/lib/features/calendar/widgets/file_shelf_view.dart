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
import '../../../data/models/event_model.dart';
import '../../../data/models/file_shelf_models.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/file_shelf_provider.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import 'event_block.dart';
import 'inline_input_card.dart';

/// 底部导航右侧「文件栏」独立跨天视图（文件夹骨架 + 待办执行项）：
/// - 文件夹仅作为结构容器展示全局与子级递归进度（如 2/5），由子级待办全部完成后自动标为完成；
/// - 列表末尾与直到底部导航栏以上的整片空白区域均设为透明点击热区，点空白立即原地出光标建待办或文件夹；
/// - 支持行内轻切换「待办 / 文件夹」，或开头敲空格自动识别为文件夹；空内容失焦自动销毁。
class FileShelfView extends ConsumerStatefulWidget {
  const FileShelfView({super.key});

  @override
  ConsumerState<FileShelfView> createState() => _FileShelfViewState();
}

class _FileShelfViewState extends ConsumerState<FileShelfView> {
  static const double _cardRadius = AppConstants.blockRadius;

  final _textController = TextEditingController();
  final _focusNode = FocusNode();
  final _activeEditorKey = GlobalKey();

  bool _isCreating = false;
  bool _createAsFolder = false;
  String? _editingTodoId;

  bool _isBatchMode = false;
  final Set<String> _selectedTodoIds = <String>{};

  bool _hasEverFocused = false;
  bool _suppressBlurCommit = false;
  bool _isCommitting = false;

  bool get _isEditing => _isCreating || _editingTodoId != null;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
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
    if (!_hasEverFocused ||
        !_isEditing ||
        _suppressBlurCommit ||
        _isCommitting) {
      return;
    }
    Future<void>.microtask(() {
      if (!mounted ||
          !_isEditing ||
          _focusNode.hasFocus ||
          _suppressBlurCommit ||
          _isCommitting) {
        return;
      }
      unawaited(_commitEditor(continueFlow: false));
    });
  }

  void _clearEditorState() {
    _isCreating = false;
    _createAsFolder = false;
    _editingTodoId = null;
    _hasEverFocused = false;
    _suppressBlurCommit = false;
    _textController.clear();
    _syncBlockingFlag(_isBatchMode);
  }

  void _exitBatchMode() {
    _isBatchMode = false;
    _selectedTodoIds.clear();
    _syncBlockingFlag(_isEditing);
  }

  void _requestFocus({bool ensureVisible = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isEditing) return;
      _focusNode.requestFocus();
      if (ensureVisible) {
        final scrollDuration = AppMotion.resolve(context, AppMotion.medium);
        Future<void>.delayed(const Duration(milliseconds: 90), () {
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

  Future<void> _navigateToFolder(String? folderId) async {
    if (_isEditing) {
      await _commitEditor(continueFlow: false);
      if (!mounted) return;
    }
    setState(() {
      _clearEditorState();
      _exitBatchMode();
    });
    ref.read(activeShelfFolderIdProvider.notifier).state = folderId;
  }

  Future<void> _startCreate({bool asFolder = false}) async {
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    if (_isEditing) {
      await _commitEditor(continueFlow: false);
      if (!mounted) return;
    }
    if (_isBatchMode) {
      setState(_exitBatchMode);
    }
    setState(() {
      _isCreating = true;
      _createAsFolder = asFolder;
      _editingTodoId = null;
      _hasEverFocused = false;
      _textController.clear();
    });
    _syncBlockingFlag(true);
    _requestFocus(ensureVisible: true);
  }

  Future<void> _startEditTodo(ShelfTodo todo) async {
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    if (_isEditing && _editingTodoId == todo.id) return;
    if (_isEditing) {
      await _commitEditor(continueFlow: false);
      if (!mounted) return;
    }
    if (_isBatchMode) {
      setState(_exitBatchMode);
    }
    setState(() {
      _isCreating = false;
      _createAsFolder = false;
      _editingTodoId = todo.id;
      _hasEverFocused = false;
      _textController.text = todo.title;
      _textController.selection = TextSelection.collapsed(
        offset: _textController.text.length,
      );
    });
    _syncBlockingFlag(true);
    _requestFocus(ensureVisible: true);
  }

  void _handleCreateTextChanged(String value) {
    if (!_isCreating) return;
    if (!_createAsFolder &&
        (value.startsWith(' ') || value.startsWith('\u3000'))) {
      final stripped = value.replaceFirst(RegExp(r'^[ \u3000]+'), '');
      unawaited(HapticFeedback.selectionClick());
      setState(() => _createAsFolder = true);
      _textController.value = TextEditingValue(
        text: stripped,
        selection: TextSelection.collapsed(offset: stripped.length),
      );
      return;
    }
    if (_createAsFolder && (value == ' ' || value == '\u3000')) {
      unawaited(HapticFeedback.selectionClick());
      setState(() => _createAsFolder = false);
      _textController.value = const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }
  }

  void _toggleCreateMode() {
    if (!_isCreating) return;
    _suppressBlurCommit = true;
    setState(() => _createAsFolder = !_createAsFolder);
    _focusNode.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isCreating && !_focusNode.hasFocus) {
        _focusNode.requestFocus();
      }
      _suppressBlurCommit = false;
    });
  }

  Future<void> _commitEditor({required bool continueFlow}) async {
    if (!_isEditing || _isCommitting) return;
    _isCommitting = true;
    try {
      final notifier = ref.read(fileShelfProvider.notifier);
      final currentFolderId = ref.read(activeShelfFolderIdProvider);
      final defaultColor = ref.read(settingsProvider).defaultEventColor;
      final rawUntrimmed = _textController.text;
      final raw = rawUntrimmed.trim();

      if (_isCreating) {
        var asFolder = _createAsFolder;
        if (!asFolder &&
            (rawUntrimmed.startsWith(' ') ||
                rawUntrimmed.startsWith('\u3000'))) {
          asFolder = true;
        }
        final cleanText = raw;
        if (cleanText.isNotEmpty) {
          if (asFolder) {
            notifier.addFolder(
              parentId: currentFolderId,
              name: cleanText,
              colorArgb: defaultColor,
            );
          } else {
            notifier.addTodo(
              folderId: currentFolderId,
              title: cleanText,
              colorArgb: defaultColor,
            );
          }
        }
        if (!mounted) return;
        if (continueFlow && cleanText.isNotEmpty) {
          setState(() {
            _textController.clear();
          });
          _requestFocus(ensureVisible: true);
        } else {
          setState(_clearEditorState);
        }
        return;
      }

      final todoId = _editingTodoId;
      if (todoId != null) {
        final target = ref
            .read(fileShelfProvider)
            .todos
            .where((t) => t.id == todoId)
            .firstOrNull;
        if (target != null) {
          if (raw.isEmpty) {
            final snapshot = ref.read(fileShelfProvider);
            notifier.deleteTodos(<String>[target.id]);
            if (mounted) {
              _showShelfSnack(
                message: '已删除「${target.title}」',
                actionLabel: '撤销',
                onAction: () => notifier.restoreSnapshot(snapshot),
              );
            }
          } else if (raw != target.title) {
            notifier.updateTodo(target.copyWith(title: raw));
          }
        }
      }
      if (mounted) {
        setState(_clearEditorState);
      }
    } finally {
      _isCommitting = false;
    }
  }

  void _toggleTodoDone(ShelfTodo todo) {
    unawaited(HapticFeedback.lightImpact());
    final notifier = ref.read(fileShelfProvider.notifier);
    final before = ref.read(fileShelfProvider);
    final folderId = todo.folderId;
    final wasCompleted =
        folderId != null && before.isFolderCompleted(folderId);

    notifier.toggleTodoDone(todo.id);

    if (folderId != null && !wasCompleted) {
      final after = ref.read(fileShelfProvider);
      if (after.isFolderCompleted(folderId)) {
        final completedFolder = after.folderById(folderId);
        if (completedFolder != null) {
          final nextPending = _findNextIncompleteFolder(
            after,
            completedFolder,
          );
          _showShelfSnack(
            message: '「${completedFolder.name}」已全部完成',
            actionLabel: nextPending != null
                ? '进入「${nextPending.name}」'
                : null,
            onAction: nextPending != null
                ? () => unawaited(_navigateToFolder(nextPending.id))
                : null,
          );
        }
      }
    }
  }

  ShelfFolder? _findNextIncompleteFolder(
    FileShelfState state,
    ShelfFolder current,
  ) {
    final siblings = state.childFoldersOf(current.parentId);
    final idx = siblings.indexWhere((f) => f.id == current.id);
    if (idx >= 0) {
      for (int offset = 1; offset < siblings.length; offset++) {
        final candidate = siblings[(idx + offset) % siblings.length];
        if (!state.isFolderCompleted(candidate.id)) {
          return candidate;
        }
      }
    }
    for (final f in state.folders) {
      if (f.id != current.id && !state.isFolderCompleted(f.id)) {
        return f;
      }
    }
    return null;
  }

  void _showShelfSnack({
    required String message,
    String? actionLabel,
    VoidCallback? onAction,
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
                    onAction();
                  },
                  child: Text(actionLabel),
                ),
            ],
          ),
        ),
      );
  }

  Future<String?> _pickTargetFolderSheet({
    required String title,
    Set<String> excludedIds = const <String>{},
    String? currentTargetId,
  }) async {
    final shelfState = ref.read(fileShelfProvider);
    final target = UiScale.minTouchTargetOf(context);
    final flatEntries = _flattenFolderTree(shelfState, excludedIds);

    return showModalBottomSheet<String?>(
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AppSheetHeader(
              title: title,
              onClose: () => Navigator.of(sheetContext).pop('__cancel__'),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: <Widget>[
                  ListTile(
                    key: const Key('shelfTreeTarget-root'),
                    minTileHeight: target,
                    leading: const Icon(Icons.folder_open_rounded),
                    title: const Text('文件栏（根目录）'),
                    selected: currentTargetId == null,
                    onTap: () => Navigator.of(sheetContext).pop(''),
                  ),
                  for (final entry in flatEntries)
                    ListTile(
                      key: ValueKey<String>('shelfTreeTarget-${entry.folder.id}'),
                      minTileHeight: target,
                      contentPadding: EdgeInsets.only(
                        left: AppConstants.md + entry.depth * 18.0,
                        right: AppConstants.md,
                      ),
                      leading: Icon(
                        Icons.folder_rounded,
                        color: Color(entry.folder.colorArgb),
                      ),
                      title: Text(
                        entry.folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      selected: currentTargetId == entry.folder.id,
                      onTap: () => Navigator.of(sheetContext).pop(entry.folder.id),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<({ShelfFolder folder, int depth})> _flattenFolderTree(
    FileShelfState shelfState,
    Set<String> excludedIds, {
    String? parentId,
    int depth = 0,
    Set<String>? visited,
  }) {
    final seen = visited ?? <String>{};
    final result = <({ShelfFolder folder, int depth})>[];
    for (final folder in shelfState.childFoldersOf(parentId)) {
      if (excludedIds.contains(folder.id) || !seen.add(folder.id)) continue;
      result.add((folder: folder, depth: depth));
      result.addAll(
        _flattenFolderTree(
          shelfState,
          excludedIds,
          parentId: folder.id,
          depth: depth + 1,
          visited: seen,
        ),
      );
    }
    return result;
  }

  Future<void> _openOutlineSheet() async {
    if (_isEditing) {
      await _commitEditor(continueFlow: false);
      if (!mounted) return;
    }
    final shelfState = ref.read(fileShelfProvider);
    final currentId = ref.read(activeShelfFolderIdProvider);
    final target = UiScale.minTouchTargetOf(context);
    final entries = _flattenFolderTree(shelfState, const <String>{});
    final overall = shelfState.overallProgress;

    final chosen = await showModalBottomSheet<String?>(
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AppSheetHeader(
              title: '全局目录大纲',
              onClose: () => Navigator.of(sheetContext).pop('__cancel__'),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: <Widget>[
                  ListTile(
                    key: const Key('shelfOutlineRoot'),
                    minTileHeight: target,
                    leading: const Icon(Icons.home_outlined),
                    title: const Text('文件栏（根目录）'),
                    trailing: overall.total > 0
                        ? Text('${overall.done}/${overall.total}')
                        : null,
                    selected: currentId == null,
                    onTap: () => Navigator.of(sheetContext).pop(''),
                  ),
                  if (entries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppConstants.lg,
                      ),
                      child: Center(
                        child: Text(
                          '暂无子文件夹',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: context.timelineTokens.axisLabel,
                          ),
                        ),
                      ),
                    )
                  else
                    for (final entry in entries)
                      () {
                        final p = shelfState.recursiveProgressOf(
                          entry.folder.id,
                        );
                        final done = p.total > 0 && p.done == p.total;
                        return ListTile(
                          key: ValueKey<String>(
                            'shelfOutlineItem-${entry.folder.id}',
                          ),
                          minTileHeight: target,
                          contentPadding: EdgeInsets.only(
                            left: AppConstants.md + entry.depth * 18.0,
                            right: AppConstants.md,
                          ),
                          leading: Icon(
                            done
                                ? Icons.check_circle_rounded
                                : Icons.folder_rounded,
                            color: done
                                ? const Color(0xFF10B981)
                                : Color(entry.folder.colorArgb),
                          ),
                          title: Text(
                            entry.folder.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: p.total > 0
                              ? Text(
                                  '${p.done}/${p.total}',
                                  style: AppTextStyles.axisTick.copyWith(
                                    color: done
                                        ? const Color(0xFF10B981)
                                        : context.timelineTokens.axisLabel,
                                    fontWeight: FontWeight.w600,
                                  ),
                                )
                              : null,
                          selected: currentId == entry.folder.id,
                          onTap: () =>
                              Navigator.of(sheetContext).pop(entry.folder.id),
                        );
                      }(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (!mounted || chosen == null || chosen == '__cancel__') return;
    await _navigateToFolder(chosen.isEmpty ? null : chosen);
  }

  Future<void> _openFolderEditSheet(ShelfFolder folder) async {
    if (_isEditing) {
      await _commitEditor(continueFlow: false);
      if (!mounted) return;
    }
    final result = await showModalBottomSheet<_FolderEditAction>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (sheetContext) => _FolderEditSheet(folder: folder),
    );
    if (!mounted || result == null) return;
    final notifier = ref.read(fileShelfProvider.notifier);

    switch (result.type) {
      case _FolderEditType.save:
        notifier.renameFolder(
          folder.id,
          result.name ?? folder.name,
          colorArgb: result.colorArgb,
        );
      case _FolderEditType.move:
        final excluded = ref.read(fileShelfProvider).subtreeFolderIds(folder.id);
        final target = await _pickTargetFolderSheet(
          title: '将「${folder.name}」移动到',
          excludedIds: excluded,
          currentTargetId: folder.parentId,
        );
        if (!mounted || target == null || target == '__cancel__') return;
        notifier.moveFolderToParent(folder.id, target.isEmpty ? null : target);
      case _FolderEditType.delete:
        final snapshot = ref.read(fileShelfProvider);
        final activeId = ref.read(activeShelfFolderIdProvider);
        final doomed = snapshot.subtreeFolderIds(folder.id);
        notifier.deleteFolder(folder.id);
        if (activeId != null && doomed.contains(activeId)) {
          ref.read(activeShelfFolderIdProvider.notifier).state = folder.parentId;
        }
        _showShelfSnack(
          message: '已删除文件夹「${folder.name}」',
          actionLabel: '撤销',
          onAction: () => notifier.restoreSnapshot(snapshot),
        );
    }
  }

  Future<void> _openTodoEditSheet(ShelfTodo todo) async {
    if (_isEditing) {
      await _commitEditor(continueFlow: false);
      if (!mounted) return;
    }
    final result = await showModalBottomSheet<_TodoEditAction>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (sheetContext) => _TodoEditSheet(todo: todo),
    );
    if (!mounted || result == null) return;
    final notifier = ref.read(fileShelfProvider.notifier);

    switch (result.type) {
      case _TodoEditType.save:
        notifier.updateTodo(
          todo.copyWith(
            title: result.title ?? todo.title,
            location: result.location,
            clearLocation: result.location == null,
            notes: result.notes,
            clearNotes: result.notes == null,
            colorArgb: result.colorArgb ?? todo.colorArgb,
          ),
        );
      case _TodoEditType.move:
        final target = await _pickTargetFolderSheet(
          title: '移动到文件夹',
          currentTargetId: todo.folderId,
        );
        if (!mounted || target == null || target == '__cancel__') return;
        notifier.moveTodosToFolder(
          <String>[todo.id],
          target.isEmpty ? null : target,
        );
      case _TodoEditType.scheduleToday:
        final day = ref.read(currentDateProvider);
        final now = DateTime.now();
        final startHour = TimeUtils.isSameDay(day, now)
            ? now.hour.clamp(0, 22)
            : 9;
        final start = DateTime(day.year, day.month, day.day, startHour, 0);
        final durationMins = ref.read(settingsProvider).defaultDurationMinutes;
        final createdEvent = Event.create(
          title: todo.title,
          startTime: start,
          endTime: start.add(Duration(minutes: durationMins)),
          color: todo.colorArgb,
          location: todo.location,
          notes: todo.notes,
        );
        await ref.read(eventRepositoryProvider).createEvent(createdEvent);
        if (!mounted) return;
        notifier.updateTodo(todo.copyWith(linkedEventId: createdEvent.id));
        _showShelfSnack(
          message: '已排入 ${TimeUtils.monthDay(day)} 时间轴',
        );
      case _TodoEditType.delete:
        final snapshot = ref.read(fileShelfProvider);
        notifier.deleteTodos(<String>[todo.id]);
        _showShelfSnack(
          message: '已删除「${todo.title}」',
          actionLabel: '撤销',
          onAction: () => notifier.restoreSnapshot(snapshot),
        );
    }
  }

  Future<void> _batchToggleDone(Set<String> selectedIds, List<ShelfTodo> todos) async {
    if (selectedIds.isEmpty) return;
    final selectedList = todos.where((t) => selectedIds.contains(t.id)).toList();
    final allDone =
        selectedList.isNotEmpty && selectedList.every((t) => t.done);
    ref.read(fileShelfProvider.notifier).setTodosDone(selectedIds, !allDone);
    setState(_exitBatchMode);
  }

  Future<void> _batchMove(String? currentFolderId) async {
    if (_selectedTodoIds.isEmpty) return;
    final target = await _pickTargetFolderSheet(
      title: '移动 ${_selectedTodoIds.length} 项到文件夹',
      currentTargetId: currentFolderId,
    );
    if (!mounted || target == null || target == '__cancel__') return;
    ref
        .read(fileShelfProvider.notifier)
        .moveTodosToFolder(_selectedTodoIds, target.isEmpty ? null : target);
    setState(_exitBatchMode);
  }

  void _batchDelete() {
    if (_selectedTodoIds.isEmpty) return;
    final snapshot = ref.read(fileShelfProvider);
    final count = _selectedTodoIds.length;
    ref.read(fileShelfProvider.notifier).deleteTodos(_selectedTodoIds);
    setState(_exitBatchMode);
    _showShelfSnack(
      message: '已删除 $count 项待办',
      actionLabel: '撤销',
      onAction: () =>
          ref.read(fileShelfProvider.notifier).restoreSnapshot(snapshot),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shelfState = ref.watch(fileShelfProvider);
    final rawFolderId = ref.watch(activeShelfFolderIdProvider);
    final activeFolder = shelfState.folderById(rawFolderId);
    final currentFolderId = activeFolder?.id;
    if (rawFolderId != null && activeFolder == null) {
      Future<void>.microtask(() {
        if (mounted) {
          ref.read(activeShelfFolderIdProvider.notifier).state = null;
        }
      });
    }

    final childFolders = shelfState.childFoldersOf(currentFolderId);
    final directTodos = shelfState.directTodosOf(currentFolderId);
    final breadcrumbs = shelfState.breadcrumbPath(currentFolderId);
    final minTarget = UiScale.minTouchTargetOf(context);
    final cardHeight = math.max(52.0, minTarget + 4.0);
    final scheme = Theme.of(context).colorScheme;
    final tokens = context.timelineTokens;
    final dark = context.isDark;

    final String? nextActiveTodoId = directTodos
        .where((t) => !t.done)
        .firstOrNull
        ?.id;

    return PopScope(
      canPop: currentFolderId == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && currentFolderId != null) {
          unawaited(_navigateToFolder(activeFolder?.parentId));
        }
      },
      child: Column(
        children: <Widget>[
          _buildTopBreadcrumbHeader(
            context: context,
            shelfState: shelfState,
            currentFolder: activeFolder,
            breadcrumbs: breadcrumbs,
            minTarget: minTarget,
            scheme: scheme,
            tokens: tokens,
          ),
          Divider(
            height: 1,
            thickness: 1,
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () {
                if (_isEditing) unawaited(_commitEditor(continueFlow: false));
              },
              child: CustomScrollView(
                key: const Key('fileShelfScroll'),
                slivers: <Widget>[
                  SliverPadding(
                    padding: const EdgeInsets.only(top: AppConstants.sm),
                    sliver: SliverList.list(
                      children: <Widget>[
                        if (_isBatchMode) ...<Widget>[
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppConstants.lg,
                              vertical: 3,
                            ),
                            child: _buildBatchTopBar(
                              directTodos: directTodos,
                              minTarget: minTarget,
                              scheme: scheme,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppConstants.lg,
                            ),
                            child: ReorderableListView.builder(
                              key: const Key('fileShelfBatchList'),
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              buildDefaultDragHandles: false,
                              itemCount: directTodos.length,
                              onReorderItem: (oldIndex, newIndex) {
                                ref
                                    .read(fileShelfProvider.notifier)
                                    .reorderTodos(
                                      currentFolderId,
                                      oldIndex,
                                      newIndex,
                                    );
                              },
                              itemBuilder: (context, index) {
                                final todo = directTodos[index];
                                return Padding(
                                  key: ValueKey<String>(
                                    'shelfBatchItem-${todo.id}',
                                  ),
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: _buildBatchTodoRow(
                                    todo: todo,
                                    index: index,
                                    selected: _selectedTodoIds.contains(todo.id),
                                    cardHeight: cardHeight,
                                    minTarget: minTarget,
                                    scheme: scheme,
                                    dark: dark,
                                  ),
                                );
                              },
                            ),
                          ),
                        ] else ...<Widget>[
                          for (final folder in childFolders)
                            _buildFolderCard(
                              context: context,
                              folder: folder,
                              progress: shelfState.recursiveProgressOf(
                                folder.id,
                              ),
                              cardHeight: cardHeight,
                              scheme: scheme,
                              tokens: tokens,
                              dark: dark,
                            ),
                          if (childFolders.isNotEmpty && directTodos.isNotEmpty)
                            const SizedBox(height: 6),
                          for (final todo in directTodos)
                            _buildTodoCard(
                              context: context,
                              todo: todo,
                              isNextActive: todo.id == nextActiveTodoId,
                              cardHeight: cardHeight,
                              minTarget: minTarget,
                              scheme: scheme,
                              dark: dark,
                            ),
                          _buildQuickCreateRow(
                            context: context,
                            cardHeight: cardHeight,
                            minTarget: minTarget,
                            scheme: scheme,
                            tokens: tokens,
                            dark: dark,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (!_isBatchMode)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      fillOverscroll: true,
                      child: GestureDetector(
                        key: const Key('fileShelfBlankHotzone'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (_isEditing) {
                            unawaited(_commitEditor(continueFlow: false));
                          } else {
                            unawaited(_startCreate(asFolder: false));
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
          if (_isBatchMode)
            _ShelfBatchActionBar(
              selectedCount: _selectedTodoIds.length,
              allSelectedDone:
                  _selectedTodoIds.isNotEmpty &&
                  directTodos
                      .where((t) => _selectedTodoIds.contains(t.id))
                      .every((t) => t.done),
              minTarget: minTarget,
              onToggleDone: () =>
                  unawaited(_batchToggleDone(_selectedTodoIds, directTodos)),
              onMove: () => unawaited(_batchMove(currentFolderId)),
              onDelete: _batchDelete,
            ),
        ],
      ),
    );
  }

  Widget _buildTopBreadcrumbHeader({
    required BuildContext context,
    required FileShelfState shelfState,
    required ShelfFolder? currentFolder,
    required List<ShelfFolder> breadcrumbs,
    required double minTarget,
    required ColorScheme scheme,
    required TimelineTokens tokens,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final leftReserve = math.max(52.0, minTarget + 4);
    final ({int done, int total}) progress = currentFolder == null
        ? shelfState.overallProgress
        : shelfState.recursiveProgressOf(currentFolder.id);
    final allDone = progress.total > 0 && progress.done == progress.total;

    return Padding(
      padding: EdgeInsets.fromLTRB(leftReserve, 4, AppConstants.sm, 4),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: math.max(44.0, minTarget * 0.9)),
        child: Row(
          children: <Widget>[
            Expanded(
              child: breadcrumbs.isEmpty
                  ? Text(
                      '文件栏',
                      key: const Key('fileShelfRootTitle'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    )
                  : SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          InkWell(
                            key: const Key('shelfCrumb-root'),
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => unawaited(_navigateToFolder(null)),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 6,
                              ),
                              child: Text(
                                '文件栏',
                                style: textTheme.bodyMedium?.copyWith(
                                  color: scheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          for (int i = 0; i < breadcrumbs.length; i++) ...<Widget>[
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 16,
                              color: tokens.axisLabel,
                            ),
                            InkWell(
                              key: ValueKey<String>(
                                'shelfCrumb-${breadcrumbs[i].id}',
                              ),
                              borderRadius: BorderRadius.circular(8),
                              onTap: i == breadcrumbs.length - 1
                                  ? null
                                  : () => unawaited(
                                      _navigateToFolder(breadcrumbs[i].id),
                                    ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 6,
                                ),
                                child: Text(
                                  breadcrumbs[i].name,
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: i == breadcrumbs.length - 1
                                        ? scheme.onSurface
                                        : scheme.primary,
                                    fontWeight: i == breadcrumbs.length - 1
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
            ),
            if (progress.total > 0) ...<Widget>[
              const SizedBox(width: 6),
              Text(
                '${progress.done}/${progress.total}',
                key: const Key('fileShelfHeaderProgress'),
                style: AppTextStyles.axisTick.copyWith(
                  color: allDone ? const Color(0xFF10B981) : tokens.axisLabel,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            IconButton(
              key: const Key('fileShelfOutlineBtn'),
              tooltip: '全局大纲树',
              style: IconButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
              ),
              onPressed: () => unawaited(_openOutlineSheet()),
              icon: Icon(
                Icons.account_tree_outlined,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFolderCard({
    required BuildContext context,
    required ShelfFolder folder,
    required ({int done, int total}) progress,
    required double cardHeight,
    required ColorScheme scheme,
    required TimelineTokens tokens,
    required bool dark,
  }) {
    final completed = progress.total > 0 && progress.done == progress.total;
    final accent = completed
        ? const Color(0xFF10B981)
        : Color(folder.colorArgb);
    final cardFill = dark
        ? scheme.surfaceContainerLow
        : Color.lerp(Colors.white, Color(folder.colorArgb), 0.05)!;
    final ratio = progress.total == 0
        ? 0.0
        : (progress.done / progress.total).clamp(0.0, 1.0);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.lg,
        vertical: 3,
      ),
      child: Material(
        color: cardFill,
        borderRadius: BorderRadius.circular(_cardRadius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey<String>('shelfFolder-${folder.id}'),
          borderRadius: BorderRadius.circular(_cardRadius),
          onTap: () => unawaited(_navigateToFolder(folder.id)),
          onDoubleTap: () => unawaited(_openFolderEditSheet(folder)),
          onLongPress: () {
            unawaited(HapticFeedback.mediumImpact());
            unawaited(_openFolderEditSheet(folder));
          },
          child: Container(
            constraints: BoxConstraints(minHeight: cardHeight),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(_cardRadius),
              border: Border.all(
                color: completed
                    ? const Color(0xFF10B981).withValues(alpha: 0.45)
                    : scheme.outlineVariant.withValues(alpha: 0.72),
                width: AppConstants.blockRingWidth,
              ),
            ),
            child: Stack(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 10, 10),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxWidth < 140;
                      final badgeSize = compact ? 24.0 : 32.0;
                      final iconSize = compact ? 15.0 : 19.0;
                      final gap = compact ? 6.0 : 10.0;
                      return Row(
                        children: <Widget>[
                          Container(
                            width: badgeSize,
                            height: badgeSize,
                            decoration: BoxDecoration(
                              color: accent.withValues(
                                alpha: dark ? 0.22 : 0.14,
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              completed
                                  ? Icons.folder_copy_rounded
                                  : Icons.folder_rounded,
                              size: iconSize,
                              color: accent,
                            ),
                          ),
                          SizedBox(width: gap),
                          Expanded(
                            child: Text(
                              folder.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.blockTitle.copyWith(
                                fontWeight: FontWeight.w600,
                                color: completed
                                    ? scheme.onSurface.withValues(alpha: 0.72)
                                    : scheme.onSurface,
                                decoration: completed
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                          ),
                          SizedBox(width: compact ? 4.0 : 8.0),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: math.max(
                                24.0,
                                constraints.maxWidth * 0.42,
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  if (progress.total > 0) ...<Widget>[
                                    Text(
                                      '${progress.done}/${progress.total}',
                                      key: ValueKey<String>(
                                        'shelfFolderProgress-${folder.id}',
                                      ),
                                      style: AppTextStyles.axisTick.copyWith(
                                        color: completed
                                            ? const Color(0xFF10B981)
                                            : tokens.axisLabel,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 18,
                                    color: tokens.axisLabel,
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
                if (progress.total > 0)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 2.5,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: ratio,
                        child: ColoredBox(color: accent),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTodoCard({
    required BuildContext context,
    required ShelfTodo todo,
    required bool isNextActive,
    required double cardHeight,
    required double minTarget,
    required ColorScheme scheme,
    required bool dark,
  }) {
    final base = Color(todo.colorArgb);
    final isEditingThis = _editingTodoId == todo.id;

    if (isEditingThis) {
      final selectedRing = EventBlockStyle.selectedBorder(base, dark: dark);
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppConstants.lg,
          vertical: 3,
        ),
        child: KeyedSubtree(
          key: _activeEditorKey,
          child: TextFieldTapRegion(
            child: InlineEventCardFrame(
              key: ValueKey<String>('shelfEditTodo-${todo.id}'),
              fieldKey: const Key('shelfTodoEditInput'),
              baseColor: base,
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
        ),
      );
    }

    final duration = AppMotion.resolve(context, AppMotion.fast);
    final locationText = todo.location?.trim() ?? '';
    final notesText = todo.notes?.trim() ?? '';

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

    if (todo.done) {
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

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.lg,
        vertical: 3,
      ),
      child: InkWell(
        key: ValueKey<String>('shelfTodoTap-${todo.id}'),
        borderRadius: BorderRadius.circular(_cardRadius),
        onTap: () => unawaited(_startEditTodo(todo)),
        onDoubleTap: () => unawaited(_openTodoEditSheet(todo)),
        onLongPress: () {
          unawaited(HapticFeedback.mediumImpact());
          if (_isEditing) {
            unawaited(_commitEditor(continueFlow: false));
          }
          setState(() {
            _isBatchMode = true;
            _selectedTodoIds
              ..clear()
              ..add(todo.id);
          });
          _syncBlockingFlag(true);
        },
        child: Container(
          key: ValueKey<String>('shelfTodoCard-${todo.id}'),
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
                          key: ValueKey<String>('shelfTodoCheck-${todo.id}'),
                          tooltip: todo.done ? '标记未完成' : '标记完成',
                          style: IconButton.styleFrom(
                            minimumSize: Size(minTarget, minTarget),
                            padding: EdgeInsets.zero,
                          ),
                          onPressed: () => _toggleTodoDone(todo),
                          icon: AnimatedContainer(
                            duration: duration,
                            curve: AppMotion.emphasized,
                            width: 19,
                            height: 19,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: todo.done
                                  ? (dark
                                        ? Colors.white.withValues(alpha: 0.22)
                                        : const Color(0xFFCBD5E1))
                                  : (isNextActive && !dark
                                        ? Colors.white
                                        : Colors.transparent),
                              border: Border.all(
                                color: todo.done
                                    ? Colors.transparent
                                    : (isNextActive
                                          ? selectedAccent
                                          : titleColor.withValues(alpha: 0.52)),
                                width: isNextActive ? 1.8 : 1.5,
                              ),
                            ),
                            child: todo.done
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
                                todo.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.blockTitle.copyWith(
                                  color: titleColor,
                                  fontWeight: todo.done
                                      ? FontWeight.w400
                                      : (isNextActive
                                            ? FontWeight.w600
                                            : FontWeight.w500),
                                  decoration: todo.done
                                      ? TextDecoration.lineThrough
                                      : null,
                                  decorationColor: titleColor,
                                ),
                              ),
                              if (locationText.isNotEmpty ||
                                  notesText.isNotEmpty) ...<Widget>[
                                const SizedBox(height: 2),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 2,
                                  children: <Widget>[
                                    if (locationText.isNotEmpty)
                                      Text(
                                        locationText,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyles.axisTick.copyWith(
                                          color: metaColor,
                                        ),
                                      ),
                                    if (notesText.isNotEmpty)
                                      Text(
                                        notesText,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyles.axisTick.copyWith(
                                          color: metaColor,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ],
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
    );
  }

  Widget _buildQuickCreateRow({
    required BuildContext context,
    required double cardHeight,
    required double minTarget,
    required ColorScheme scheme,
    required TimelineTokens tokens,
    required bool dark,
  }) {
    if (_isCreating) {
      final base = Color(ref.read(settingsProvider).defaultEventColor);
      final selectedRing = EventBlockStyle.selectedBorder(base, dark: dark);
      final fill = EventBlockStyle.fill(base, dark: dark);

      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppConstants.lg,
          vertical: 3,
        ),
        child: KeyedSubtree(
          key: _activeEditorKey,
          child: TextFieldTapRegion(
            child: Container(
              height: cardHeight,
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(_cardRadius),
                border: Border.all(
                  color: selectedRing,
                  width: AppConstants.selectedBorderWidth,
                ),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 150;
                  final sidePad = compact ? 6.0 : 10.0;
                  final iconBox = compact ? 18.0 : 24.0;
                  final gap = compact ? 4.0 : 8.0;
                  final innerMaxWidth = math.max(
                    0.0,
                    constraints.maxWidth - sidePad * 2,
                  );

                  return Padding(
                    padding: EdgeInsets.symmetric(horizontal: sidePad),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: iconBox,
                          height: 24,
                          child: Center(
                            child: _createAsFolder
                                ? Icon(
                                    Icons.folder_outlined,
                                    size: compact ? 16 : 19,
                                    color: selectedRing,
                                  )
                                : Container(
                                    width: compact ? 15 : 18,
                                    height: compact ? 15 : 18,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: selectedRing,
                                        width: 1.6,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                        SizedBox(width: gap),
                        Expanded(
                          child: TextField(
                            key: const Key('fileShelfCreateInput'),
                            controller: _textController,
                            focusNode: _focusNode,
                            maxLines: 1,
                            minLines: 1,
                            textAlignVertical: TextAlignVertical.center,
                            textInputAction: TextInputAction.done,
                            cursorColor: selectedRing,
                            style: AppTextStyles.blockTitle.copyWith(
                              color: tokens.blockTitle,
                            ),
                            decoration: InputDecoration(
                              hintText: _createAsFolder
                                  ? '文件夹名称…'
                                  : '新建待办（敲空格建文件夹）…',
                              hintStyle: AppTextStyles.blockTitle.copyWith(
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
                            onChanged: _handleCreateTextChanged,
                            onSubmitted: (_) =>
                                unawaited(_commitEditor(continueFlow: true)),
                          ),
                        ),
                        SizedBox(width: compact ? 4.0 : 6.0),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.max(32.0, innerMaxWidth * 0.46),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: ExcludeFocus(
                              child: Material(
                                color: _createAsFolder
                                    ? selectedRing.withValues(
                                        alpha: dark ? 0.28 : 0.16,
                                      )
                                    : scheme.surfaceContainerHighest.withValues(
                                        alpha: dark ? 0.6 : 0.72,
                                      ),
                                borderRadius: BorderRadius.circular(999),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  key: const Key('fileShelfCreateModeToggle'),
                                  onTap: _toggleCreateMode,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Icon(
                                          _createAsFolder
                                              ? Icons.folder_rounded
                                              : Icons
                                                    .check_circle_outline_rounded,
                                          size: 14,
                                          color: _createAsFolder
                                              ? selectedRing
                                              : scheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          _createAsFolder ? '文件夹' : '待办',
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelSmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                                color: _createAsFolder
                                                    ? selectedRing
                                                    : scheme.onSurfaceVariant,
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
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
    }

    final subtleHintColor = tokens.axisLabel.withValues(
      alpha: dark ? 0.68 : 0.65,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.lg,
        vertical: 3,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(_cardRadius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('fileShelfQuickAddPrompt'),
          borderRadius: BorderRadius.circular(_cardRadius),
          onTap: () => unawaited(_startCreate(asFolder: false)),
          child: SizedBox(
            height: cardHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: 18,
                    height: 24,
                    child: Center(
                      child: Icon(
                        Icons.add_rounded,
                        size: 18,
                        color: subtleHintColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '新建待办或文件夹…',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.blockTitle.copyWith(
                        fontWeight: FontWeight.w400,
                        color: subtleHintColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBatchTopBar({
    required List<ShelfTodo> directTodos,
    required double minTarget,
    required ColorScheme scheme,
  }) {
    final allSelected =
        directTodos.isNotEmpty &&
        directTodos.every((t) => _selectedTodoIds.contains(t.id));
    return AppSurfaceCard(
      key: const Key('shelfBatchTopBar'),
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
              '已选 ${_selectedTodoIds.length} 项 · 拖动右侧排序',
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
                  _selectedTodoIds.clear();
                } else {
                  _selectedTodoIds
                    ..clear()
                    ..addAll(directTodos.map((t) => t.id));
                }
              });
            },
            child: Text(allSelected ? '全不选' : '全选'),
          ),
          TextButton(
            key: const Key('shelfBatchCancelBtn'),
            style: TextButton.styleFrom(
              minimumSize: Size(minTarget, minTarget),
            ),
            onPressed: () => setState(_exitBatchMode),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  Widget _buildBatchTodoRow({
    required ShelfTodo todo,
    required int index,
    required bool selected,
    required double cardHeight,
    required double minTarget,
    required ColorScheme scheme,
    required bool dark,
  }) {
    final base = Color(todo.colorArgb);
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
            if (!_selectedTodoIds.add(todo.id)) {
              _selectedTodoIds.remove(todo.id);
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
                          if (!_selectedTodoIds.add(todo.id)) {
                            _selectedTodoIds.remove(todo.id);
                          }
                        });
                      },
                    ),
                    Expanded(
                      child: Text(
                        todo.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.blockTitle.copyWith(
                          color: titleColor,
                          decoration: todo.done
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                    ),
                    ReorderableDragStartListener(
                      key: ValueKey<String>('shelfDragHandle-${todo.id}'),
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
}

class _ShelfBatchActionBar extends StatelessWidget {
  const _ShelfBatchActionBar({
    required this.selectedCount,
    required this.allSelectedDone,
    required this.minTarget,
    required this.onToggleDone,
    required this.onMove,
    required this.onDelete,
  });

  final int selectedCount;
  final bool allSelectedDone;
  final double minTarget;
  final VoidCallback onToggleDone;
  final VoidCallback onMove;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasSelection = selectedCount > 0;

    return Padding(
      key: const Key('shelfBatchActionBar'),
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
              key: const Key('shelfBatchToggleDoneBtn'),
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
              key: const Key('shelfBatchMoveBtn'),
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
              ),
              onPressed: hasSelection ? onMove : null,
              icon: const Icon(Icons.drive_file_move_outline, size: 18),
              label: const Text('移动到…'),
            ),
            TextButton.icon(
              key: const Key('shelfBatchDeleteBtn'),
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

enum _FolderEditType { save, move, delete }

class _FolderEditAction {
  const _FolderEditAction._(this.type, {this.name, this.colorArgb});

  const _FolderEditAction.save(String name, int colorArgb)
    : this._(_FolderEditType.save, name: name, colorArgb: colorArgb);

  const _FolderEditAction.move() : this._(_FolderEditType.move);

  const _FolderEditAction.delete() : this._(_FolderEditType.delete);

  final _FolderEditType type;
  final String? name;
  final int? colorArgb;
}

class _FolderEditSheet extends StatefulWidget {
  const _FolderEditSheet({required this.folder});

  final ShelfFolder folder;

  @override
  State<_FolderEditSheet> createState() => _FolderEditSheetState();
}

class _FolderEditSheetState extends State<_FolderEditSheet> {
  late final TextEditingController _nameController = TextEditingController(
    text: widget.folder.name,
  );
  late int _colorArgb = widget.folder.colorArgb;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.lg,
          AppConstants.sm,
          AppConstants.lg,
          AppConstants.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AppSheetHeader(
              title: '编辑文件夹',
              onClose: () => Navigator.of(context).pop(),
            ),
            const SizedBox(height: AppConstants.sm),
            TextField(
              key: const Key('shelfFolderEditNameInput'),
              controller: _nameController,
              maxLength: 40,
              decoration: const InputDecoration(
                labelText: '文件夹名称',
                counterText: '',
              ),
            ),
            const SizedBox(height: AppConstants.md),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: <Widget>[
                for (final argb in AppColors.eventPaletteArgb)
                  GestureDetector(
                    onTap: () => setState(() => _colorArgb = argb),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(argb),
                        border: Border.all(
                          color: _colorArgb == argb
                              ? scheme.onSurface
                              : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppConstants.md),
            Row(
              children: <Widget>[
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size(target, target),
                  ),
                  onPressed: () =>
                      Navigator.of(context).pop(const _FolderEditAction.move()),
                  icon: const Icon(Icons.drive_file_move_outline, size: 18),
                  label: const Text('移动'),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: Size(target, target),
                    foregroundColor: scheme.error,
                  ),
                  onPressed: () => Navigator.of(
                    context,
                  ).pop(const _FolderEditAction.delete()),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('删除'),
                ),
                const Spacer(),
                FilledButton(
                  key: const Key('shelfFolderEditSaveBtn'),
                  style: FilledButton.styleFrom(
                    minimumSize: Size(target, target),
                  ),
                  onPressed: () {
                    final trimmed = _nameController.text.trim();
                    if (trimmed.isEmpty) return;
                    Navigator.of(
                      context,
                    ).pop(_FolderEditAction.save(trimmed, _colorArgb));
                  },
                  child: const Text('保存'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

enum _TodoEditType { save, move, scheduleToday, delete }

class _TodoEditAction {
  const _TodoEditAction._(
    this.type, {
    this.title,
    this.location,
    this.notes,
    this.colorArgb,
  });

  const _TodoEditAction.save({
    required String title,
    String? location,
    String? notes,
    required int colorArgb,
  }) : this._(
         _TodoEditType.save,
         title: title,
         location: location,
         notes: notes,
         colorArgb: colorArgb,
       );

  const _TodoEditAction.move() : this._(_TodoEditType.move);

  const _TodoEditAction.scheduleToday() : this._(_TodoEditType.scheduleToday);

  const _TodoEditAction.delete() : this._(_TodoEditType.delete);

  final _TodoEditType type;
  final String? title;
  final String? location;
  final String? notes;
  final int? colorArgb;
}

class _TodoEditSheet extends StatefulWidget {
  const _TodoEditSheet({required this.todo});

  final ShelfTodo todo;

  @override
  State<_TodoEditSheet> createState() => _TodoEditSheetState();
}

class _TodoEditSheetState extends State<_TodoEditSheet> {
  late final TextEditingController _titleController = TextEditingController(
    text: widget.todo.title,
  );
  late final TextEditingController _locationController = TextEditingController(
    text: widget.todo.location ?? '',
  );
  late final TextEditingController _notesController = TextEditingController(
    text: widget.todo.notes ?? '',
  );
  late int _colorArgb = widget.todo.colorArgb;

  @override
  void dispose() {
    _titleController.dispose();
    _locationController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.lg,
          AppConstants.sm,
          AppConstants.lg,
          AppConstants.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AppSheetHeader(
              title: '编辑待办',
              onClose: () => Navigator.of(context).pop(),
            ),
            const SizedBox(height: AppConstants.sm),
            TextField(
              key: const Key('shelfTodoSheetTitleInput'),
              controller: _titleController,
              decoration: const InputDecoration(labelText: '标题'),
            ),
            const SizedBox(height: AppConstants.sm),
            TextField(
              key: const Key('shelfTodoSheetLocationInput'),
              controller: _locationController,
              decoration: const InputDecoration(labelText: '地点（可选）'),
            ),
            const SizedBox(height: AppConstants.sm),
            TextField(
              key: const Key('shelfTodoSheetNotesInput'),
              controller: _notesController,
              maxLines: 2,
              decoration: const InputDecoration(labelText: '备注（可选）'),
            ),
            const SizedBox(height: AppConstants.md),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: <Widget>[
                for (final argb in AppColors.eventPaletteArgb)
                  GestureDetector(
                    onTap: () => setState(() => _colorArgb = argb),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(argb),
                        border: Border.all(
                          color: _colorArgb == argb
                              ? scheme.onSurface
                              : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppConstants.md),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size(target, target),
                  ),
                  onPressed: () =>
                      Navigator.of(context).pop(const _TodoEditAction.move()),
                  icon: const Icon(Icons.drive_file_move_outline, size: 18),
                  label: const Text('移动到…'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size(target, target),
                  ),
                  onPressed: () => Navigator.of(
                    context,
                  ).pop(const _TodoEditAction.scheduleToday()),
                  icon: const Icon(Icons.event_available_rounded, size: 18),
                  label: const Text('排入时间轴'),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: Size(target, target),
                    foregroundColor: scheme.error,
                  ),
                  onPressed: () =>
                      Navigator.of(context).pop(const _TodoEditAction.delete()),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('删除'),
                ),
                FilledButton(
                  key: const Key('shelfTodoSheetSaveBtn'),
                  style: FilledButton.styleFrom(
                    minimumSize: Size(target, target),
                  ),
                  onPressed: () {
                    final title = _titleController.text.trim();
                    if (title.isEmpty) return;
                    final loc = _locationController.text.trim();
                    final notes = _notesController.text.trim();
                    Navigator.of(context).pop(
                      _TodoEditAction.save(
                        title: title,
                        location: loc.isEmpty ? null : loc,
                        notes: notes.isEmpty ? null : notes,
                        colorArgb: _colorArgb,
                      ),
                    );
                  },
                  child: const Text('保存'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
