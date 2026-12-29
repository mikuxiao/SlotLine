import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/horizontal_slide_switcher.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/file_shelf_models.dart';
import '../../../data/models/item_meta_model.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/file_shelf_provider.dart';
import '../../../providers/item_meta_provider.dart';
import '../../../providers/settings_provider.dart';
import '../pages/item_editor_page.dart';
import 'batch_bottom_bar.dart';
import 'file_shelf_challenge_card.dart';
import 'inline_input_card.dart';
import 'item_meta_badges.dart';

/// 底部导航右侧「文件栏」独立跨天视图（文件夹骨架 + 待办执行项）：
/// - 文件夹仅作为结构容器展示全局与子级递归进度（如 2/5），由子级待办全部完成后自动标为完成；
/// - 列表末尾与直到底部导航栏以上的整片空白区域均设为透明点击热区，点空白立即原地出光标建待办或文件夹；
/// - 支持行内轻切换「待办 / 文件夹」，或开头敲空格自动识别为文件夹；空内容失焦自动销毁。
class FileShelfView extends ConsumerStatefulWidget {
  const FileShelfView({
    super.key,
    this.onSwipeRight,
    this.onHeaderSwipeLeft,
    this.onHeaderSwipeRight,
    this.activeTabListenable,
  });

  final VoidCallback? onSwipeRight;
  final VoidCallback? onHeaderSwipeLeft;
  final VoidCallback? onHeaderSwipeRight;

  /// 保活容器传入的标签页激活状态广播：切去后台时停用 `PopScope` 并自动收起行内编辑/批量/拖拽态。
  final ValueListenable<bool>? activeTabListenable;

  @override
  ConsumerState<FileShelfView> createState() => _FileShelfViewState();
}

class _FileShelfViewState extends ConsumerState<FileShelfView>
    with SingleTickerProviderStateMixin {
  static const double _cardRadius = AppConstants.cardRadius;
  static const String _batchBarOwnerId = 'file_shelf';
  static const int _maxCachedDirs = 8;

  final _textController = TextEditingController();
  final _focusNode = FocusNode();
  final _activeEditorKey = GlobalKey();
  final _dragRootKey = GlobalKey();
  final _stickyDropZoneKey = GlobalKey();
  final _deleteZoneKey = GlobalKey();
  final LinkedHashMap<String, ScrollController> _scrollControllers =
      LinkedHashMap<String, ScrollController>();
  final Map<String, GlobalKey> _scrollViewKeys = <String, GlobalKey>{};
  final Map<String, GlobalKey> _challengePanelKeys = <String, GlobalKey>{};
  final Map<String, GlobalKey> _folderKeys = <String, GlobalKey>{};
  final Map<String, GlobalKey> _todoKeys = <String, GlobalKey>{};

  static String _dirKeyOf(String? folderId) => folderId ?? '__root__';

  ScrollController _scrollControllerFor(String dirKey) {
    final existing = _scrollControllers.remove(dirKey);
    if (existing != null) {
      _scrollControllers[dirKey] = existing;
      return existing;
    }
    final created = ScrollController();
    _scrollControllers[dirKey] = created;
    if (_scrollControllers.length > _maxCachedDirs) {
      String? evictKey;
      for (final entry in _scrollControllers.entries) {
        if (entry.key != dirKey && !entry.value.hasClients) {
          evictKey = entry.key;
          break;
        }
      }
      if (evictKey != null) {
        _scrollControllers.remove(evictKey)?.dispose();
        _scrollViewKeys.remove(evictKey);
        _challengePanelKeys.remove(evictKey);
      }
    }
    return created;
  }

  GlobalKey _scrollViewKeyFor(String dirKey) =>
      _scrollViewKeys.putIfAbsent(dirKey, GlobalKey.new);

  GlobalKey _challengePanelKeyFor(String dirKey) =>
      _challengePanelKeys.putIfAbsent(dirKey, GlobalKey.new);
  final ValueNotifier<Offset> _dragLocalPos = ValueNotifier<Offset>(
    Offset.zero,
  );
  final ValueNotifier<bool> _isMainChallengeVisibleNotifier =
      ValueNotifier<bool>(true);
  final ValueNotifier<bool> _hoverChallengePanelNotifier = ValueNotifier<bool>(
    false,
  );
  final ValueNotifier<bool> _hoverDeleteZoneNotifier = ValueNotifier<bool>(
    false,
  );
  final ValueNotifier<String?> _hoverFolderIdNotifier = ValueNotifier<String?>(
    null,
  );
  final ValueNotifier<({String id, bool after})?> _hoverTodoTargetNotifier =
      ValueNotifier<({String id, bool after})?>(null);
  late final Listenable _challengeDropListenable = Listenable.merge(
    <Listenable>[
      _isMainChallengeVisibleNotifier,
      _hoverChallengePanelNotifier,
    ],
  );
  late final StateController<BatchBarPayload?> _batchBarController;
  late final StateController<bool> _inlineEditingController;
  bool _isBlockingFlagActive = false;

  bool _isCreating = false;
  bool _createAsFolder = false;
  String? _editingTodoId;

  bool _isBatchMode = false;
  final Set<String> _selectedTodoIds = <String>{};
  bool _challengeCollapsed = false;

  // ── 长按拖拽状态（加入今日挑战 / 拖入文件夹 / 同级排序） ──
  ShelfTodo? _draggingTodo;
  Widget? _dragCardWidget;
  Size _dragCardSize = Size.zero;
  Offset _dragGrabOffset = Offset.zero;
  Offset? _dragPointer;
  Ticker? _autoScrollTicker;
  Duration _lastAutoScrollElapsed = Duration.zero;
  ScrollPosition? _dragScrollPosition;
  double _dragViewTop = 0;
  double _dragViewBottom = 0;

  bool _hasEverFocused = false;
  bool _suppressBlurCommit = false;
  bool _isCommitting = false;
  double? _bodySwipeStartX;
  double _bodySwipeDx = 0;
  double? _headerSwipeStartX;
  double _headerSwipeDx = 0;

  bool get _isEditing => _isCreating || _editingTodoId != null;
  bool get _isDraggingTodo => _draggingTodo != null;

  void _onActiveTabChanged() {
    if (!mounted) return;
    if (widget.activeTabListenable?.value == false) {
      if (_isDraggingTodo) {
        _finishTodoDrag(cancelled: true);
      }
      if (_isEditing) {
        unawaited(_commitEditor(continueFlow: false));
      }
      if (_isBatchMode) {
        setState(_exitBatchMode);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _batchBarController = ref.read(activeBatchBarProvider.notifier);
    _inlineEditingController = ref.read(axisInlineEditingProvider.notifier);
    widget.activeTabListenable?.addListener(_onActiveTabChanged);
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant FileShelfView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeTabListenable != widget.activeTabListenable) {
      oldWidget.activeTabListenable?.removeListener(_onActiveTabChanged);
      widget.activeTabListenable?.addListener(_onActiveTabChanged);
    }
  }

  @override
  void dispose() {
    widget.activeTabListenable?.removeListener(_onActiveTabChanged);
    _stopAutoScrollTicker();
    _focusNode.removeListener(_onFocusChanged);
    if (_isBlockingFlagActive) {
      _isBlockingFlagActive = false;
      final ctrl = _inlineEditingController;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (ctrl.mounted && ctrl.state) ctrl.state = false;
      });
    }
    if (_batchBarController.mounted &&
        _batchBarController.state?.ownerId == _batchBarOwnerId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_batchBarController.mounted &&
            _batchBarController.state?.ownerId == _batchBarOwnerId) {
          _batchBarController.state = null;
        }
      });
    }
    for (final ctrl in _scrollControllers.values) {
      ctrl.dispose();
    }
    _scrollControllers.clear();
    _scrollViewKeys.clear();
    _challengePanelKeys.clear();
    _folderKeys.clear();
    _todoKeys.clear();
    _dragLocalPos.dispose();
    _isMainChallengeVisibleNotifier.dispose();
    _hoverChallengePanelNotifier.dispose();
    _hoverDeleteZoneNotifier.dispose();
    _hoverFolderIdNotifier.dispose();
    _hoverTodoTargetNotifier.dispose();
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _syncBlockingFlag(bool active) {
    if (_isBlockingFlagActive == active) return;
    _isBlockingFlagActive = active;
    if (!mounted) return;
    final ctrl = _inlineEditingController;
    Future<void>.microtask(() {
      if (mounted && _isBlockingFlagActive == active && ctrl.state != active) {
        ctrl.state = active;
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
    _clearBatchBar();
    _syncBlockingFlag(_isEditing);
  }

  void _clearBatchBar() {
    if (_batchBarController.state?.ownerId == _batchBarOwnerId) {
      _batchBarController.state = null;
    }
  }

  void _syncBatchBar({
    required String? currentFolderId,
    required List<ShelfTodo> directTodos,
  }) {
    if (!_isBatchMode) {
      _clearBatchBar();
      return;
    }
    final selectedTodos = directTodos
        .where((t) => _selectedTodoIds.contains(t.id))
        .toList(growable: false);
    final allSelectedDone =
        selectedTodos.isNotEmpty && selectedTodos.every((t) => t.done);
    _batchBarController.state = BatchBarPayload(
      ownerId: _batchBarOwnerId,
      selectedCount: selectedTodos.length,
      allSelectedDone: allSelectedDone,
      onToggleDone: () => unawaited(
        _batchToggleDone(
          selectedTodos.map((t) => t.id).toSet(),
          directTodos,
        ),
      ),
      onMove: () => unawaited(_batchMove(currentFolderId)),
      onPriority: () => unawaited(_batchSetPriority(selectedTodos)),
      onDelete: _batchDelete,
    );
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
    if (_isEditing || _isBatchMode) {
      setState(() {
        _clearEditorState();
        _exitBatchMode();
      });
    }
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

  Future<void> _openTodoEditor(ShelfTodo todo) async {
    if (_isEditing) {
      await _commitEditor(continueFlow: false);
      if (!mounted) return;
    }
    if (_isBatchMode) {
      setState(_exitBatchMode);
    }
    await showTodoEditorPage(context, todo);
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

    return showAppFloatingPanel<String?>(
      context: context,
      barrierLabel: '关闭$title',
      maxWidth: 380,
      aboveBottomNav: true,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AppFloatingPanelHeader(
            icon: Icons.drive_file_move_outline,
            title: title,
            onClose: () => Navigator.of(sheetContext).pop('__cancel__'),
          ),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
              child: AppFloatingPanelCard(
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
                        key: ValueKey<String>(
                          'shelfTreeTarget-${entry.folder.id}',
                        ),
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
                        onTap: () =>
                            Navigator.of(sheetContext).pop(entry.folder.id),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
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

    final chosen = await showAppFloatingPanel<String?>(
      context: context,
      barrierLabel: '关闭全局目录大纲',
      maxWidth: 380,
      aboveBottomNav: true,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AppFloatingPanelHeader(
            icon: Icons.account_tree_outlined,
            title: '全局目录大纲',
            onClose: () => Navigator.of(sheetContext).pop('__cancel__'),
          ),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
              child: AppFloatingPanelCard(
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
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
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
            ),
          ),
        ],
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
    final result = await showAppFloatingPanel<_FolderEditAction>(
      context: context,
      barrierLabel: '关闭文件夹编辑面板',
      maxWidth: 380,
      aboveBottomNav: true,
      beforeSwipePop: () => FocusManager.instance.primaryFocus?.unfocus(),
      builder: (_) => _FolderEditSheet(folder: folder),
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

  Future<void> _batchSetPriority(List<ShelfTodo> selectedTodos) async {
    if (selectedTodos.isEmpty) return;
    final picked = await showBatchPrioritySheet(
      context,
      selectedCount: selectedTodos.length,
    );
    if (!mounted || picked == null) return;
    final refKeys = selectedTodos
        .map((t) => ItemRef.forTodo(t.id))
        .toList(growable: false);
    final metaNotifier = ref.read(itemMetaProvider.notifier);
    final metaSnapshot = metaNotifier.batchSetPriority(refKeys, picked);
    setState(_exitBatchMode);
    _showShelfSnack(
      message: '已将 ${selectedTodos.length} 项设为「${picked.label}」',
      actionLabel: '撤销',
      onAction: () => metaNotifier.restoreSnapshot(metaSnapshot),
    );
  }

  void _batchDelete() {
    if (_selectedTodoIds.isEmpty) return;
    final snapshot = ref.read(fileShelfProvider);
    final doomedIds = _selectedTodoIds.toList(growable: false);
    final count = doomedIds.length;
    final metaNotifier = ref.read(itemMetaProvider.notifier);
    final metaSnapshot = metaNotifier.deleteMetas(
      doomedIds.map(ItemRef.forTodo),
    );
    ref.read(fileShelfProvider.notifier).deleteTodos(doomedIds);
    setState(_exitBatchMode);
    _showShelfSnack(
      message: '已删除 $count 项待办',
      actionLabel: '撤销',
      onAction: () {
        ref.read(fileShelfProvider.notifier).restoreSnapshot(snapshot);
        metaNotifier.restoreSnapshot(metaSnapshot);
      },
    );
  }

  Future<void> _toggleBatchModeFromHeader({
    required String? currentFolderId,
    required List<ShelfTodo> directTodos,
  }) async {
    unawaited(HapticFeedback.selectionClick());
    if (_isEditing) {
      await _commitEditor(continueFlow: false);
      if (!mounted) return;
    }
    if (_isBatchMode) {
      setState(_exitBatchMode);
      return;
    }
    if (directTodos.isEmpty) {
      _showShelfSnack(message: '当前目录暂无可多选的待办');
      return;
    }
    setState(() {
      _isBatchMode = true;
      _selectedTodoIds.clear();
      _syncBatchBar(
        currentFolderId: currentFolderId,
        directTodos: directTodos,
      );
    });
    _syncBlockingFlag(true);
  }

  void _removeChallengeTodo(ShelfTodo todo) {
    unawaited(HapticFeedback.selectionClick());
    final notifier = ref.read(fileShelfProvider.notifier);
    final snapshot = ref.read(fileShelfProvider);
    if (!notifier.removeTodoFromChallenge(todo.id)) return;
    _showShelfSnack(
      message: '已移出今日挑战「${todo.title}」',
      actionLabel: '撤销',
      onAction: () => notifier.restoreSnapshot(snapshot),
    );
  }

  // ───────────── 待办长按拖拽（加入今日挑战 / 拖入文件夹 / 同级排序） ─────────────

  GlobalKey _keyForFolder(String folderId) =>
      _folderKeys.putIfAbsent(folderId, GlobalKey.new);

  GlobalKey _keyForTodo(String todoId) =>
      _todoKeys.putIfAbsent(todoId, GlobalKey.new);

  void _captureScrollViewport() {
    final dirKey = _dirKeyOf(ref.read(activeShelfFolderIdProvider));
    final scrollController = _scrollControllers[dirKey];
    _dragScrollPosition =
        (scrollController != null && scrollController.hasClients)
        ? scrollController.position
        : null;
    final scrollBox =
        _scrollViewKeys[dirKey]?.currentContext?.findRenderObject()
            as RenderBox?;
    if (scrollBox != null && scrollBox.hasSize) {
      _dragViewTop = scrollBox.localToGlobal(Offset.zero).dy;
      _dragViewBottom = _dragViewTop + scrollBox.size.height;
    }
  }

  bool _checkMainChallengePanelVisible() {
    final dirKey = _dirKeyOf(ref.read(activeShelfFolderIdProvider));
    final panelBox =
        _challengePanelKeys[dirKey]?.currentContext?.findRenderObject()
            as RenderBox?;
    final scrollBox =
        _scrollViewKeys[dirKey]?.currentContext?.findRenderObject()
            as RenderBox?;
    if (panelBox == null ||
        !panelBox.hasSize ||
        !panelBox.attached ||
        scrollBox == null ||
        !scrollBox.hasSize) {
      return false;
    }
    final panelBottom =
        panelBox.localToGlobal(Offset.zero).dy + panelBox.size.height;
    final viewTop = scrollBox.localToGlobal(Offset.zero).dy;
    return panelBottom > viewTop + 56.0;
  }

  bool _isPointerInsideKey(
    GlobalKey key,
    Offset globalPosition, {
    double pad = 8.0,
  }) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return false;
    final topLeft = box.localToGlobal(Offset.zero);
    return globalPosition.dx >= topLeft.dx - pad &&
        globalPosition.dx <= topLeft.dx + box.size.width + pad &&
        globalPosition.dy >= topLeft.dy - pad &&
        globalPosition.dy <= topLeft.dy + box.size.height + pad;
  }

  void _startAutoScrollTicker() {
    _stopAutoScrollTicker();
    _autoScrollTicker = createTicker(_onAutoScrollTick)..start();
  }

  void _stopAutoScrollTicker() {
    _autoScrollTicker?.stop();
    _autoScrollTicker?.dispose();
    _autoScrollTicker = null;
    _lastAutoScrollElapsed = Duration.zero;
  }

  void _onAutoScrollTick(Duration elapsed) {
    final dt = _lastAutoScrollElapsed == Duration.zero
        ? (1.0 / 60.0)
        : ((elapsed - _lastAutoScrollElapsed).inMicroseconds / 1000000.0)
              .clamp(0.0, 0.05);
    _lastAutoScrollElapsed = elapsed;
    if (_hoverChallengePanelNotifier.value || _hoverDeleteZoneNotifier.value) {
      return;
    }
    final pointer = _dragPointer;
    final pos = _dragScrollPosition;
    if (pointer == null || pos == null || !pos.hasPixels) return;
    const edge = 84.0;
    const maxPxPerSec = 840.0;
    double v = 0;
    if (pointer.dy < _dragViewTop + edge) {
      v =
          -((_dragViewTop + edge - pointer.dy) / edge).clamp(0.0, 1.0) *
          maxPxPerSec *
          dt;
    } else if (pointer.dy > _dragViewBottom - edge) {
      v =
          ((pointer.dy - (_dragViewBottom - edge)) / edge).clamp(0.0, 1.0) *
          maxPxPerSec *
          dt;
    }
    if (v == 0) return;
    final target = (pos.pixels + v).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if (target != pos.pixels) {
      pos.jumpTo(target);
      final nextVisible = _checkMainChallengePanelVisible();
      if (nextVisible != _isMainChallengeVisibleNotifier.value) {
        _isMainChallengeVisibleNotifier.value = nextVisible;
      }
    }
  }

  void _startTodoDrag(
    ShelfTodo todo,
    Widget card,
    BuildContext rowContext,
    LongPressStartDetails details,
  ) {
    if (_isBatchMode || _isEditing || _isDraggingTodo) return;
    final rowBox = rowContext.findRenderObject() as RenderBox?;
    final rootBox =
        _dragRootKey.currentContext?.findRenderObject() as RenderBox?;
    if (rowBox == null ||
        !rowBox.hasSize ||
        rootBox == null ||
        !rootBox.hasSize) {
      return;
    }

    final cardOrigin = rowBox.localToGlobal(Offset.zero);
    final localPos = rootBox.globalToLocal(details.globalPosition);
    _captureScrollViewport();

    _draggingTodo = todo;
    _dragCardWidget = card;
    _dragCardSize = rowBox.size;
    _dragGrabOffset = details.globalPosition - cardOrigin;
    _dragPointer = details.globalPosition;
    _isMainChallengeVisibleNotifier.value = _checkMainChallengePanelVisible();
    _hoverChallengePanelNotifier.value = false;
    _hoverDeleteZoneNotifier.value = false;
    _hoverFolderIdNotifier.value = null;
    _hoverTodoTargetNotifier.value = null;
    _dragLocalPos.value = localPos;

    unawaited(HapticFeedback.mediumImpact());
    _syncBlockingFlag(true);
    setState(() {});
    _startAutoScrollTicker();
  }

  void _onDragPointerMove(PointerMoveEvent e) {
    if (!_isDraggingTodo) return;
    _dragPointer = e.position;

    final rootBox =
        _dragRootKey.currentContext?.findRenderObject() as RenderBox?;
    if (rootBox == null || !rootBox.hasSize) return;
    _dragLocalPos.value = rootBox.globalToLocal(e.position);

    final mainVisible =
        (_hoverChallengePanelNotifier.value &&
            !_isMainChallengeVisibleNotifier.value)
        ? false
        : _checkMainChallengePanelVisible();
    if (_isMainChallengeVisibleNotifier.value != mainVisible) {
      _isMainChallengeVisibleNotifier.value = mainVisible;
    }

    final dirKey = _dirKeyOf(ref.read(activeShelfFolderIdProvider));
    final activeChallengeKey = mainVisible
        ? _challengePanelKeyFor(dirKey)
        : _stickyDropZoneKey;

    if (_isPointerInsideKey(_deleteZoneKey, e.position, pad: 10.0)) {
      if (!_hoverDeleteZoneNotifier.value) {
        unawaited(HapticFeedback.selectionClick());
        _hoverDeleteZoneNotifier.value = true;
      }
      _hoverChallengePanelNotifier.value = false;
      _hoverFolderIdNotifier.value = null;
      _hoverTodoTargetNotifier.value = null;
      return;
    }

    if (_isPointerInsideKey(activeChallengeKey, e.position, pad: 8.0)) {
      if (!_hoverChallengePanelNotifier.value) {
        unawaited(HapticFeedback.selectionClick());
        _hoverChallengePanelNotifier.value = true;
      }
      _hoverDeleteZoneNotifier.value = false;
      _hoverFolderIdNotifier.value = null;
      _hoverTodoTargetNotifier.value = null;
      return;
    }

    String? hitFolderId;
    for (final entry in _folderKeys.entries) {
      if (_isPointerInsideKey(entry.value, e.position, pad: 2.0)) {
        hitFolderId = entry.key;
        break;
      }
    }
    if (hitFolderId != null) {
      if (_hoverFolderIdNotifier.value != hitFolderId) {
        unawaited(HapticFeedback.selectionClick());
        _hoverFolderIdNotifier.value = hitFolderId;
      }
      _hoverChallengePanelNotifier.value = false;
      _hoverDeleteZoneNotifier.value = false;
      _hoverTodoTargetNotifier.value = null;
      return;
    }

    ({String id, bool after})? hitTodo;
    final draggingId = _draggingTodo?.id;
    for (final entry in _todoKeys.entries) {
      if (entry.key == draggingId) continue;
      final box = entry.value.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) continue;
      final topLeft = box.localToGlobal(Offset.zero);
      final top = topLeft.dy;
      final bottom = top + box.size.height;
      if (e.position.dy >= top - 4 && e.position.dy <= bottom + 4) {
        hitTodo = (
          id: entry.key,
          after: e.position.dy >= top + box.size.height / 2,
        );
        break;
      }
    }

    _hoverChallengePanelNotifier.value = false;
    _hoverDeleteZoneNotifier.value = false;
    _hoverFolderIdNotifier.value = null;
    if (_hoverTodoTargetNotifier.value != hitTodo) {
      _hoverTodoTargetNotifier.value = hitTodo;
    }
  }

  void _finishTodoDrag({required bool cancelled}) {
    final moved = _draggingTodo;
    if (moved == null) return;

    final hoverChallenge = _hoverChallengePanelNotifier.value;
    final hoverDelete = _hoverDeleteZoneNotifier.value;
    final hoverFolderId = _hoverFolderIdNotifier.value;
    final hoverTodo = _hoverTodoTargetNotifier.value;

    _stopAutoScrollTicker();
    _dragScrollPosition = null;
    _dragPointer = null;
    _draggingTodo = null;
    _dragCardWidget = null;
    _folderKeys.clear();
    _todoKeys.clear();
    _hoverChallengePanelNotifier.value = false;
    _hoverDeleteZoneNotifier.value = false;
    _hoverFolderIdNotifier.value = null;
    _hoverTodoTargetNotifier.value = null;
    _isMainChallengeVisibleNotifier.value = true;

    _syncBlockingFlag(_isEditing || _isBatchMode);
    if (mounted) setState(() {});

    if (cancelled) return;

    final notifier = ref.read(fileShelfProvider.notifier);

    if (hoverDelete) {
      final snapshot = ref.read(fileShelfProvider);
      final metaNotifier = ref.read(itemMetaProvider.notifier);
      final metaSnapshot = metaNotifier.deleteMetas(<String>[
        ItemRef.forTodo(moved.id),
      ]);
      notifier.deleteTodos(<String>[moved.id]);
      unawaited(HapticFeedback.mediumImpact());
      _showShelfSnack(
        message: '已删除「${moved.title}」',
        actionLabel: '撤销',
        onAction: () {
          notifier.restoreSnapshot(snapshot);
          metaNotifier.restoreSnapshot(metaSnapshot);
        },
      );
      return;
    }

    if (hoverChallenge) {
      final before = ref.read(fileShelfProvider);
      final added = notifier.addTodoToChallenge(moved.id, DateTime.now());
      if (added) {
        unawaited(HapticFeedback.mediumImpact());
        if (mounted && _challengeCollapsed) {
          setState(() => _challengeCollapsed = false);
        }
        _showShelfSnack(
          message: '已加入今日挑战「${moved.title}」',
          actionLabel: '撤销',
          onAction: () => notifier.restoreSnapshot(before),
        );
      } else {
        unawaited(HapticFeedback.selectionClick());
        _showShelfSnack(message: '「${moved.title}」已在今日挑战中');
      }
      return;
    }

    if (hoverFolderId != null) {
      final before = ref.read(fileShelfProvider);
      final targetFolder = before.folderById(hoverFolderId);
      if (targetFolder != null) {
        notifier.moveTodosToFolder(<String>[moved.id], hoverFolderId);
        unawaited(HapticFeedback.mediumImpact());
        _showShelfSnack(
          message: '已移入「${targetFolder.name}」',
          actionLabel: '撤销',
          onAction: () => notifier.restoreSnapshot(before),
        );
      }
      return;
    }

    if (hoverTodo != null) {
      final currentFolderId = ref.read(activeShelfFolderIdProvider);
      final directTodos = ref
          .read(fileShelfProvider)
          .directTodosOf(currentFolderId);
      final oldIndex = directTodos.indexWhere((t) => t.id == moved.id);
      final anchorIndex = directTodos.indexWhere((t) => t.id == hoverTodo.id);
      if (oldIndex >= 0 && anchorIndex >= 0 && oldIndex != anchorIndex) {
        final newIndex = hoverTodo.after ? anchorIndex + 1 : anchorIndex;
        notifier.reorderTodos(currentFolderId, oldIndex, newIndex);
        unawaited(HapticFeedback.selectionClick());
      }
    }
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
    final today = DateTime.now();
    final todayKey = FileShelfState.dateKeyOf(today);
    final challengeTodos = shelfState.challengeTodosForDate(today);
    var challengeDoneCount = 0;
    for (final t in challengeTodos) {
      if (t.done) challengeDoneCount++;
    }
    final draggingAlreadyInChallenge =
        _draggingTodo != null && _draggingTodo!.challengeDate == todayKey;

    final dirKey = _dirKeyOf(currentFolderId);
    final dirScrollController = _scrollControllerFor(dirKey);
    final dirScrollViewKey = _scrollViewKeyFor(dirKey);
    final dirChallengePanelKey = _challengePanelKeyFor(dirKey);

    final minTarget = UiScale.minTouchTargetOf(context);
    final cardHeight = math.max(AppConstants.cardMinHeight, minTarget);
    final scheme = Theme.of(context).colorScheme;
    final tokens = context.timelineTokens;
    final dark = context.isDark;
    final theme = Theme.of(context);
    final headerBg = dark ? theme.scaffoldBackgroundColor : AppColors.listCanvas;
    final canvasBg = dark ? theme.scaffoldBackgroundColor : AppColors.listCanvas;

    final headerSwipeEnabled =
        !_isDraggingTodo &&
        (widget.onHeaderSwipeLeft != null || widget.onHeaderSwipeRight != null);
    final bodySwipeEnabled =
        !_isEditing &&
        !_isBatchMode &&
        !_isDraggingTodo &&
        (currentFolderId != null || widget.onSwipeRight != null);
    final availableCardWidth = math.max(
      0.0,
      MediaQuery.sizeOf(context).width - AppConstants.lg * 2,
    );

    final shelfBody = Column(
      children: <Widget>[
          GestureDetector(
            key: const Key('fileShelfHeaderSwipeArea'),
            behavior: HitTestBehavior.translucent,
            dragStartBehavior: DragStartBehavior.down,
            onHorizontalDragDown: headerSwipeEnabled
                ? (d) {
                    _headerSwipeStartX = d.localPosition.dx;
                    _headerSwipeDx = 0;
                  }
                : null,
            onHorizontalDragUpdate: headerSwipeEnabled
                ? (d) {
                    _headerSwipeDx = _headerSwipeStartX != null
                        ? (d.localPosition.dx - _headerSwipeStartX!)
                        : (_headerSwipeDx + d.delta.dx);
                  }
                : null,
            onHorizontalDragEnd: headerSwipeEnabled
                ? (d) {
                    final vx = d.primaryVelocity ?? 0;
                    final dx = _headerSwipeDx;
                    _headerSwipeStartX = null;
                    _headerSwipeDx = 0;
                    if (vx < -120 || dx <= -28) {
                      widget.onHeaderSwipeLeft?.call();
                    } else if (vx > 120 || dx >= 28) {
                      widget.onHeaderSwipeRight?.call();
                    }
                  }
                : null,
            onHorizontalDragCancel: headerSwipeEnabled
                ? () {
                    _headerSwipeStartX = null;
                    _headerSwipeDx = 0;
                  }
                : null,
            child: ColoredBox(
              color: headerBg,
              child: _buildTopBreadcrumbHeader(
                context: context,
                shelfState: shelfState,
                currentFolder: activeFolder,
                directTodos: directTodos,
                breadcrumbs: breadcrumbs,
                minTarget: minTarget,
                scheme: scheme,
                tokens: tokens,
                dark: dark,
              ),
            ),
          ),
          Divider(
            height: dark ? 1 : AppConstants.hairlineDivider,
            thickness: dark ? 1 : AppConstants.hairlineDivider,
            color: dark
                ? scheme.outlineVariant.withValues(alpha: 0.45)
                : AppColors.divider.withValues(alpha: 0.7),
          ),
          Expanded(
            child: ColoredBox(
              color: canvasBg,
              child: Listener(
                key: _dragRootKey,
                behavior: HitTestBehavior.translucent,
                onPointerMove: _onDragPointerMove,
                onPointerUp: (_) => _finishTodoDrag(cancelled: false),
                onPointerCancel: (_) => _finishTodoDrag(cancelled: true),
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      dragStartBehavior: DragStartBehavior.down,
                      onTap: () {
                        if (_isEditing) {
                          unawaited(_commitEditor(continueFlow: false));
                        }
                      },
                      onHorizontalDragDown: bodySwipeEnabled
                          ? (d) {
                              _bodySwipeStartX = d.localPosition.dx;
                              _bodySwipeDx = 0;
                            }
                          : null,
                      onHorizontalDragUpdate: bodySwipeEnabled
                          ? (d) {
                              _bodySwipeDx = _bodySwipeStartX != null
                                  ? (d.localPosition.dx - _bodySwipeStartX!)
                                  : (_bodySwipeDx + d.delta.dx);
                            }
                          : null,
                      onHorizontalDragEnd: bodySwipeEnabled
                          ? (d) {
                              final vx = d.primaryVelocity ?? 0;
                              final dx = _bodySwipeDx;
                              _bodySwipeStartX = null;
                              _bodySwipeDx = 0;
                              if (vx > 260 || dx >= 48) {
                                if (currentFolderId != null) {
                                  unawaited(HapticFeedback.selectionClick());
                                  unawaited(
                                    _navigateToFolder(activeFolder?.parentId),
                                  );
                                } else {
                                  widget.onSwipeRight?.call();
                                }
                              }
                            }
                          : null,
                      onHorizontalDragCancel: bodySwipeEnabled
                          ? () {
                              _bodySwipeStartX = null;
                              _bodySwipeDx = 0;
                            }
                          : null,
                      child: HorizontalSlideSwitcher(
                        pageKey: dirKey,
                        orderIndex: breadcrumbs.length,
                        style: HorizontalSlideStyle.drill,
                        duration: AppMotion.subPageSlide,
                        child: ColoredBox(
                          color: canvasBg,
                          child: KeyedSubtree(
                            key: dirScrollViewKey,
                            child: CustomScrollView(
                              key: const Key('fileShelfScroll'),
                              controller: dirScrollController,
                              physics: _isDraggingTodo
                                  ? const NeverScrollableScrollPhysics()
                                  : null,
                              slivers: <Widget>[
                                if (!_isBatchMode)
                                  SliverToBoxAdapter(
                                    child: KeyedSubtree(
                                      key: dirChallengePanelKey,
                                      child: _isDraggingTodo
                                          ? ListenableBuilder(
                                              listenable:
                                                  _challengeDropListenable,
                                              builder: (_, _) =>
                                                  FileShelfChallengeCard(
                                                    shelfState: shelfState,
                                                    challengeTodos:
                                                        challengeTodos,
                                                    date: today,
                                                    currentFolderId:
                                                        currentFolderId,
                                                    collapsed:
                                                        _challengeCollapsed,
                                                    isDraggingTodo: true,
                                                    isHoveringDrop:
                                                        _hoverChallengePanelNotifier
                                                            .value &&
                                                        _isMainChallengeVisibleNotifier
                                                            .value,
                                                    draggingAlreadyInChallenge:
                                                        draggingAlreadyInChallenge,
                                                    draggingTitle:
                                                        _draggingTodo?.title,
                                                    onToggleCollapsed: () =>
                                                        setState(
                                                          () =>
                                                              _challengeCollapsed =
                                                                  !_challengeCollapsed,
                                                        ),
                                                    onToggleTodoDone:
                                                        _toggleTodoDone,
                                                    onTapTodo: (t) => unawaited(
                                                      _openTodoEditor(t),
                                                    ),
                                                    onRemoveChallenge:
                                                        _removeChallengeTodo,
                                                    onTapFolderPath: (folderId) {
                                                      if (folderId ==
                                                          currentFolderId) {
                                                        return;
                                                      }
                                                      unawaited(
                                                        _navigateToFolder(
                                                          folderId,
                                                        ),
                                                      );
                                                    },
                                                  ),
                                            )
                                          : FileShelfChallengeCard(
                                              shelfState: shelfState,
                                              challengeTodos: challengeTodos,
                                              date: today,
                                              currentFolderId: currentFolderId,
                                              collapsed: _challengeCollapsed,
                                              isDraggingTodo: false,
                                              isHoveringDrop: false,
                                              draggingAlreadyInChallenge: false,
                                              draggingTitle: null,
                                              onToggleCollapsed: () => setState(
                                                () => _challengeCollapsed =
                                                    !_challengeCollapsed,
                                              ),
                                              onToggleTodoDone: _toggleTodoDone,
                                              onTapTodo: (t) =>
                                                  unawaited(_openTodoEditor(t)),
                                              onRemoveChallenge:
                                                  _removeChallengeTodo,
                                              onTapFolderPath: (folderId) {
                                                if (folderId ==
                                                    currentFolderId) {
                                                  return;
                                                }
                                                unawaited(
                                                  _navigateToFolder(folderId),
                                                );
                                              },
                                            ),
                                    ),
                                  ),
                                if (_isBatchMode) ...<Widget>[
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        AppConstants.lg,
                                        AppConstants.md + 4,
                                        AppConstants.lg,
                                        4,
                                      ),
                                      child: _buildBatchTopBar(
                                        currentFolderId: currentFolderId,
                                        directTodos: directTodos,
                                        minTarget: minTarget,
                                        scheme: scheme,
                                      ),
                                    ),
                                  ),
                                  SliverPadding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: AppConstants.lg,
                                    ),
                                    sliver: SliverReorderableList(
                                      key: const Key('fileShelfBatchList'),
                                      itemCount: directTodos.length,
                                      proxyDecorator: (child, index, anim) =>
                                          Material(
                                            color: Colors.transparent,
                                            elevation: 6,
                                            borderRadius: BorderRadius.circular(
                                              _cardRadius,
                                            ),
                                            child: child,
                                          ),
                                      onReorderItem: (oldIndex, newIndex) {
                                        final legacyNewIndex =
                                            oldIndex < newIndex
                                            ? newIndex + 1
                                            : newIndex;
                                        ref
                                            .read(fileShelfProvider.notifier)
                                            .reorderTodos(
                                              currentFolderId,
                                              oldIndex,
                                              legacyNewIndex,
                                            );
                                      },
                                      itemBuilder: (context, index) {
                                        final todo = directTodos[index];
                                        return Padding(
                                          key: ValueKey<String>(
                                            'shelfBatchItem-${todo.id}',
                                          ),
                                          padding: const EdgeInsets.only(
                                            bottom: AppConstants.cardGap,
                                          ),
                                          child: _buildBatchTodoRow(
                                            todo: todo,
                                            index: index,
                                            currentFolderId: currentFolderId,
                                            directTodos: directTodos,
                                            selected: _selectedTodoIds.contains(
                                              todo.id,
                                            ),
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
                                  const SliverToBoxAdapter(
                                    child: SizedBox(height: AppConstants.xs),
                                  ),
                                  if (childFolders.isNotEmpty)
                                    SliverList.builder(
                                      itemCount: childFolders.length,
                                      addAutomaticKeepAlives: false,
                                      itemBuilder: (context, index) {
                                        final folder = childFolders[index];
                                        return _buildFolderCard(
                                          context: context,
                                          folder: folder,
                                          progress: shelfState
                                              .recursiveProgressOf(folder.id),
                                          cardHeight: cardHeight,
                                          availableWidth: availableCardWidth,
                                          scheme: scheme,
                                          tokens: tokens,
                                          dark: dark,
                                        );
                                      },
                                    ),
                                  if (childFolders.isNotEmpty &&
                                      directTodos.isNotEmpty)
                                    const SliverToBoxAdapter(
                                      child: SizedBox(
                                        height: AppConstants.cardGap,
                                      ),
                                    ),
                                  if (directTodos.isNotEmpty)
                                    SliverList.builder(
                                      itemCount: directTodos.length,
                                      addAutomaticKeepAlives: false,
                                      itemBuilder: (context, index) {
                                        final todo = directTodos[index];
                                        return _buildTodoCard(
                                          context: context,
                                          todo: todo,
                                          inTodayChallenge:
                                              todo.challengeDate == todayKey,
                                          cardHeight: cardHeight,
                                          minTarget: minTarget,
                                          scheme: scheme,
                                          dark: dark,
                                        );
                                      },
                                    ),
                                  SliverToBoxAdapter(
                                    child: _buildQuickCreateRow(
                                      context: context,
                                      cardHeight: cardHeight,
                                      minTarget: minTarget,
                                      scheme: scheme,
                                      tokens: tokens,
                                      dark: dark,
                                    ),
                                  ),
                                ],
                                if (!_isBatchMode)
                                  SliverFillRemaining(
                                    hasScrollBody: false,
                                    fillOverscroll: true,
                                    child: GestureDetector(
                                      key: const Key('fileShelfBlankHotzone'),
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () {
                                        if (_isEditing) {
                                          unawaited(
                                            _commitEditor(continueFlow: false),
                                          );
                                        } else {
                                          unawaited(
                                            _startCreate(asFolder: false),
                                          );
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
                      ),
                    ),
                    if (_isDraggingTodo)
                      Positioned(
                        left: AppConstants.lg,
                        right: AppConstants.lg,
                        top: AppConstants.sm,
                        child: ListenableBuilder(
                          listenable: _challengeDropListenable,
                          builder: (_, _) {
                            if (_isMainChallengeVisibleNotifier.value) {
                              return const SizedBox.shrink();
                            }
                            return KeyedSubtree(
                              key: _stickyDropZoneKey,
                              child: StickyChallengeDropBar(
                                doneCount: challengeDoneCount,
                                totalCount: challengeTodos.length,
                                isHoveringDrop:
                                    _hoverChallengePanelNotifier.value,
                                alreadyInChallenge: draggingAlreadyInChallenge,
                              ),
                            );
                          },
                        ),
                      ),
                    if (_isDraggingTodo)
                      Positioned(
                        left: AppConstants.lg,
                        right: AppConstants.lg,
                        bottom: AppConstants.inlineBarGap,
                        child: IgnorePointer(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: KeyedSubtree(
                              key: _deleteZoneKey,
                              child: ValueListenableBuilder<bool>(
                                valueListenable: _hoverDeleteZoneNotifier,
                                builder: (_, hovered, _) => DragDeleteDropZone(
                                  key: const Key('fileShelfDragDeleteZone'),
                                  hovered: hovered,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (_isDraggingTodo && _dragCardWidget != null)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ValueListenableBuilder<Offset>(
                            valueListenable: _dragLocalPos,
                            builder: (ctx, pos, floatingChild) {
                              return Align(
                                alignment: Alignment.topLeft,
                                child: Transform.translate(
                                  offset: Offset(
                                    pos.dx - _dragGrabOffset.dx,
                                    pos.dy - _dragGrabOffset.dy,
                                  ),
                                  child: SizedBox(
                                    width: _dragCardSize.width,
                                    child: floatingChild,
                                  ),
                                ),
                              );
                            },
                            child: RepaintBoundary(
                              child: ValueListenableBuilder<bool>(
                                valueListenable: _hoverDeleteZoneNotifier,
                                builder: (ctx, hoveredDelete, cardChild) {
                                  final fast = AppMotion.resolve(
                                    ctx,
                                    AppMotion.fast,
                                  );
                                  return AnimatedScale(
                                    scale: hoveredDelete
                                        ? 0.92
                                        : AppConstants.dragCopyScale,
                                    duration: fast,
                                    curve: AppMotion.emphasized,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(
                                          _cardRadius,
                                        ),
                                        boxShadow: ctx.dragShadows.drag,
                                      ),
                                      child: hoveredDelete
                                          ? Opacity(
                                              opacity: 0.72,
                                              child: cardChild,
                                            )
                                          : cardChild,
                                    ),
                                  );
                                },
                                child: _dragCardWidget,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );

    final activeTab = widget.activeTabListenable;
    if (activeTab != null) {
      return ValueListenableBuilder<bool>(
        valueListenable: activeTab,
        builder: (context, isActiveTab, child) => PopScope(
          canPop: !isActiveTab || (!_isBatchMode && currentFolderId == null),
          onPopInvokedWithResult: (didPop, _) {
            if (didPop || !isActiveTab) return;
            if (_isBatchMode) {
              setState(_exitBatchMode);
              return;
            }
            if (currentFolderId != null) {
              unawaited(_navigateToFolder(activeFolder?.parentId));
            }
          },
          child: child!,
        ),
        child: shelfBody,
      );
    }

    return PopScope(
      canPop: !_isBatchMode && currentFolderId == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isBatchMode) {
          setState(_exitBatchMode);
          return;
        }
        if (currentFolderId != null) {
          unawaited(_navigateToFolder(activeFolder?.parentId));
        }
      },
      child: shelfBody,
    );
  }

  Widget _buildTopBreadcrumbHeader({
    required BuildContext context,
    required FileShelfState shelfState,
    required ShelfFolder? currentFolder,
    required List<ShelfTodo> directTodos,
    required List<ShelfFolder> breadcrumbs,
    required double minTarget,
    required ColorScheme scheme,
    required TimelineTokens tokens,
    required bool dark,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final leftPadding = breadcrumbs.isEmpty
        ? AppConstants.lg
        : AppConstants.lg - 6.0;
    final ({int done, int total}) progress = currentFolder == null
        ? shelfState.overallProgress
        : shelfState.recursiveProgressOf(currentFolder.id);
    final allDone = progress.total > 0 && progress.done == progress.total;

    return Padding(
      padding: EdgeInsets.fromLTRB(leftPadding, 4, AppConstants.xs, 4),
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
                      style: AppTextStyles.topBarTitle.copyWith(
                        color: dark ? scheme.onSurface : AppColors.titleDark,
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
                                  ? () => unawaited(
                                      _openFolderEditSheet(breadcrumbs[i]),
                                    )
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
                                        ? (dark
                                              ? scheme.onSurface
                                              : AppColors.titleDark)
                                        : scheme.primary,
                                    fontWeight: i == breadcrumbs.length - 1
                                        ? FontWeight.w600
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
              const SizedBox(width: 4),
              Text(
                '${progress.done}/${progress.total}',
                key: const Key('fileShelfHeaderProgress'),
                style: AppTextStyles.metaText.copyWith(
                  color: allDone
                      ? const Color(0xFF10B981)
                      : (dark ? tokens.axisLabel : AppColors.textSecondary),
                ),
              ),
            ],
            IconButton(
              key: const Key('fileShelfBatchBtn'),
              tooltip: _isBatchMode ? '退出批量选择' : '批量选择',
              style: IconButton.styleFrom(
                minimumSize: Size(40, minTarget),
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              onPressed: () => unawaited(
                _toggleBatchModeFromHeader(
                  currentFolderId: currentFolder?.id,
                  directTodos: directTodos,
                ),
              ),
              icon: Icon(
                Icons.checklist_rounded,
                size: 20,
                color: _isBatchMode
                    ? scheme.primary
                    : (dark ? scheme.onSurfaceVariant : AppColors.textSecondary),
              ),
            ),
            IconButton(
              key: const Key('fileShelfOutlineBtn'),
              tooltip: '全局大纲树',
              style: IconButton.styleFrom(
                minimumSize: Size(40, minTarget),
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              onPressed: () => unawaited(_openOutlineSheet()),
              icon: Icon(
                Icons.account_tree_outlined,
                size: 20,
                color: dark ? scheme.onSurfaceVariant : AppColors.textSecondary,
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
    required double availableWidth,
    required ColorScheme scheme,
    required TimelineTokens tokens,
    required bool dark,
  }) {
    final completed = progress.total > 0 && progress.done == progress.total;
    final rawColor = Color(folder.colorArgb);
    final isDefaultBlue =
        folder.colorArgb == 0xFF4A90D9 || folder.colorArgb == 0xFF1A73E8;
    final iconColor = completed
        ? const Color(0xFF10B981)
        : (isDefaultBlue && !dark ? AppColors.primary : rawColor);
    final iconBg = completed
        ? const Color(0xFF10B981).withValues(alpha: dark ? 0.22 : 0.12)
        : (isDefaultBlue && !dark
              ? AppColors.primaryContainer
              : (dark
                    ? rawColor.withValues(alpha: 0.22)
                    : Color.lerp(Colors.white, rawColor, 0.14)!));
    final baseFill = dark ? scheme.surfaceContainerLow : AppColors.cardSurface;
    final counterColor = completed
        ? const Color(0xFF10B981)
        : (dark ? tokens.axisLabel : AppColors.textMuted);

    final compact = availableWidth < 140;
    final hPad = compact ? 8.0 : AppConstants.lg;
    final badgeSize = compact ? 24.0 : 36.0;
    final iconSize = compact ? 15.0 : 20.0;
    final gap = compact ? 6.0 : 12.0;

    Widget buildBody(bool isHoverTarget) {
      final cardFill = isHoverTarget
          ? (dark
                ? Color.alphaBlend(
                    scheme.primary.withValues(alpha: 0.18),
                    baseFill,
                  )
                : AppColors.primaryContainer.withValues(alpha: 0.65))
          : baseFill;
      return DecoratedBox(
        decoration: BoxDecoration(
          color: cardFill,
          borderRadius: BorderRadius.circular(_cardRadius),
          border: Border.all(
            color: isHoverTarget
                ? scheme.primary
                : (dark
                      ? scheme.outlineVariant.withValues(alpha: 0.35)
                      : const Color(0xFFE6EAF0)),
            width: isHoverTarget ? 1.8 : 1.0,
          ),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: cardHeight),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 10),
            child: Row(
              children: <Widget>[
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SizedBox(
                    width: badgeSize,
                    height: badgeSize,
                    child: Icon(
                      completed
                          ? Icons.folder_copy_rounded
                          : Icons.folder_rounded,
                      size: iconSize,
                      color: iconColor,
                    ),
                  ),
                ),
                SizedBox(width: gap),
                Expanded(
                  child: Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.folderTitle.copyWith(
                      color: completed
                          ? (dark
                                ? scheme.onSurface.withValues(alpha: 0.55)
                                : AppColors.textMuted)
                          : (dark ? scheme.onSurface : AppColors.textPrimary),
                      decoration: completed ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
                SizedBox(width: compact ? 4.0 : 8.0),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (isHoverTarget)
                      Text(
                        '松手移入',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      )
                    else ...<Widget>[
                      if (progress.total > 0) ...<Widget>[
                        Text(
                          '${progress.done}/${progress.total}',
                          key: ValueKey<String>(
                            'shelfFolderProgress-${folder.id}',
                          ),
                          style: AppTextStyles.metaText.copyWith(
                            color: counterColor,
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: dark ? tokens.axisLabel : AppColors.textMuted,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      key: _isDraggingTodo ? _keyForFolder(folder.id) : null,
      padding: const EdgeInsets.fromLTRB(
        AppConstants.lg,
        0,
        AppConstants.lg,
        AppConstants.cardGap,
      ),
      child: Semantics(
        button: true,
        child: GestureDetector(
          key: ValueKey<String>('shelfFolder-${folder.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => unawaited(_navigateToFolder(folder.id)),
          onLongPress: () {
            unawaited(HapticFeedback.mediumImpact());
            unawaited(_openFolderEditSheet(folder));
          },
          child: _isDraggingTodo
              ? ValueListenableBuilder<String?>(
                  valueListenable: _hoverFolderIdNotifier,
                  builder: (_, hoverId, _) => buildBody(hoverId == folder.id),
                )
              : buildBody(false),
        ),
      ),
    );
  }

  Widget _buildTodoCard({
    required BuildContext context,
    required ShelfTodo todo,
    required bool inTodayChallenge,
    required double cardHeight,
    required double minTarget,
    required ColorScheme scheme,
    required bool dark,
  }) {
    final base = Color(todo.colorArgb);
    final isEditingThis = _editingTodoId == todo.id;
    const circleSize = AppConstants.checkCircleSize;
    final btnInset = math.max(
      0.0,
      AppConstants.lg - (minTarget - circleSize) / 2,
    );
    final primaryAccent = dark ? scheme.primary : AppColors.primary;

    if (isEditingThis) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.lg,
          0,
          AppConstants.lg,
          AppConstants.cardGap,
        ),
        child: KeyedSubtree(
          key: _activeEditorKey,
          child: TextFieldTapRegion(
            child: InlineEventCardFrame(
              key: ValueKey<String>('shelfEditTodo-${todo.id}'),
              fieldKey: const Key('shelfTodoEditInput'),
              baseColor: base,
              fillColor: dark
                  ? scheme.surfaceContainerLow
                  : AppColors.cardSurface,
              focusRingColor: primaryAccent,
              borderWidth: 1.5,
              showStripe: false,
              controller: _textController,
              focusNode: _focusNode,
              hintText: '写下要做的事…',
              borderRadius: _cardRadius,
              expand: false,
              minHeight: cardHeight,
              contentPadding: EdgeInsets.fromLTRB(
                btnInset,
                0,
                AppConstants.lg,
                0,
              ),
              leading: SizedBox(
                width: minTarget,
                height: cardHeight,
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
              onSubmitted: (_) => unawaited(_commitEditor(continueFlow: false)),
            ),
          ),
        ),
      );
    }

    final locationText = todo.location?.trim() ?? '';
    final notesText = todo.notes?.trim() ?? '';
    final cardFill = dark ? scheme.surfaceContainerLow : AppColors.cardSurface;
    final titleColor = todo.done
        ? (dark
              ? scheme.onSurfaceVariant.withValues(alpha: 0.55)
              : AppColors.textMuted)
        : (dark ? scheme.onSurface : AppColors.textPrimary);
    final metaColor = todo.done
        ? titleColor
        : (dark ? scheme.onSurfaceVariant : AppColors.textSecondary);
    final circleBorderColor = dark
        ? scheme.onSurfaceVariant
        : AppColors.textMuted;
    final doneCircleFill = dark
        ? Colors.white.withValues(alpha: 0.28)
        : AppColors.textMuted;

    final isDragSource = _draggingTodo?.id == todo.id;

    final cardVisual = DecoratedBox(
      decoration: BoxDecoration(
        color: cardFill,
        borderRadius: BorderRadius.circular(_cardRadius),
        border: Border.all(
          color: dark
              ? scheme.outlineVariant.withValues(alpha: 0.35)
              : const Color(0xFFE6EAF0),
          width: 1.0,
        ),
      ),
      child: GestureDetector(
        key: ValueKey<String>('shelfTodoTap-${todo.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(_openTodoEditor(todo)),
        child: ConstrainedBox(
          key: ValueKey<String>('shelfTodoCard-${todo.id}'),
          constraints: BoxConstraints(minHeight: cardHeight),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              btnInset,
              6,
              AppConstants.lg,
              6,
            ),
            child: Row(
              children: <Widget>[
                Semantics(
                  button: true,
                  label: todo.done ? '标记未完成' : '标记完成',
                  child: GestureDetector(
                    key: ValueKey<String>('shelfTodoCheck-${todo.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _toggleTodoDone(todo),
                    child: SizedBox(
                      width: minTarget,
                      height: minTarget,
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: todo.done
                                ? doneCircleFill
                                : Colors.transparent,
                            border: todo.done
                                ? null
                                : Border.all(
                                    color: circleBorderColor,
                                    width: 1.5,
                                  ),
                          ),
                          child: SizedBox(
                            width: circleSize,
                            height: circleSize,
                            child: todo.done
                                ? const Icon(
                                    Icons.check_rounded,
                                    size: 13,
                                    color: Colors.white,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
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
                      style: AppTextStyles.todoBody.copyWith(
                        color: titleColor,
                        decoration: todo.done
                            ? TextDecoration.lineThrough
                            : null,
                        decorationColor: titleColor,
                      ),
                    ),
                    if (inTodayChallenge ||
                        locationText.isNotEmpty ||
                        notesText.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          if (inTodayChallenge)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: dark
                                    ? primaryAccent.withValues(alpha: 0.20)
                                    : AppColors.primaryContainer,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(
                                    Icons.flag_rounded,
                                    size: 10.5,
                                    color: dark
                                        ? primaryAccent
                                        : AppColors.onPrimaryContainer,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    '今日挑战',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          fontSize: 10.5,
                                          height: 1.15,
                                          fontWeight: FontWeight.w600,
                                          color: dark
                                              ? primaryAccent
                                              : AppColors.onPrimaryContainer,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          if (locationText.isNotEmpty)
                            Text(
                              locationText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.metaText.copyWith(
                                fontSize: 12,
                                color: metaColor,
                              ),
                            ),
                          if (notesText.isNotEmpty)
                            Text(
                              notesText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.metaText.copyWith(
                                fontSize: 12,
                                color: metaColor,
                              ),
                            ),
                        ],
                      ),
                    ],
                    _ShelfTodoMetaBadges(
                      todoId: todo.id,
                      color: metaColor,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

    final displayCard = isDragSource
        ? Opacity(opacity: AppConstants.dragSourceOpacity, child: cardVisual)
        : cardVisual;

    final dragEnabled = !_isBatchMode && !_isEditing;
    final interactiveCard = dragEnabled
        ? Builder(
            builder: (rowCtx) => RawGestureDetector(
              behavior: HitTestBehavior.translucent,
              gestures: <Type, GestureRecognizerFactory>{
                LongPressGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      LongPressGestureRecognizer
                    >(
                      () => LongPressGestureRecognizer(
                        duration: AppConstants.longPressDragDuration,
                      ),
                      (LongPressGestureRecognizer instance) {
                        instance.onLongPressStart = (details) =>
                            _startTodoDrag(todo, cardVisual, rowCtx, details);
                      },
                    ),
              },
              child: displayCard,
            ),
          )
        : displayCard;

    return Padding(
      key: _isDraggingTodo ? _keyForTodo(todo.id) : null,
      padding: const EdgeInsets.fromLTRB(
        AppConstants.lg,
        0,
        AppConstants.lg,
        AppConstants.cardGap,
      ),
      child: _isDraggingTodo
          ? Stack(
              fit: StackFit.passthrough,
              clipBehavior: Clip.none,
              children: <Widget>[
                interactiveCard,
                Positioned(
                  left: 0,
                  right: 0,
                  top: -4,
                  bottom: -4,
                  child: IgnorePointer(
                    child: ValueListenableBuilder<({String id, bool after})?>(
                      valueListenable: _hoverTodoTargetNotifier,
                      builder: (_, target, _) {
                        if (target == null || target.id != todo.id) {
                          return const SizedBox.shrink();
                        }
                        return Align(
                          alignment: target.after
                              ? Alignment.bottomCenter
                              : Alignment.topCenter,
                          child: SizedBox(
                            width: double.infinity,
                            height: 3,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            )
          : interactiveCard,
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
    const circleSize = AppConstants.checkCircleSize;
    final btnInset = math.max(
      0.0,
      AppConstants.lg - (minTarget - circleSize) / 2,
    );
    final primaryAccent = dark ? scheme.primary : AppColors.primary;

    if (_isCreating) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.lg,
          0,
          AppConstants.lg,
          AppConstants.cardGap,
        ),
        child: KeyedSubtree(
          key: _activeEditorKey,
          child: TextFieldTapRegion(
            child: Container(
              height: cardHeight,
              decoration: BoxDecoration(
                color: dark ? scheme.surfaceContainerLow : AppColors.cardSurface,
                borderRadius: BorderRadius.circular(_cardRadius),
                border: Border.all(
                  color: primaryAccent,
                  width: 1.5,
                ),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 150;
                  final sidePad = compact ? 6.0 : AppConstants.lg;
                  final iconBox = compact ? 18.0 : circleSize;
                  final gap = compact
                      ? 4.0
                      : math.max(12.0, btnInset + minTarget - AppConstants.lg - circleSize);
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
                                    size: compact ? 16 : 20,
                                    color: primaryAccent,
                                  )
                                : Container(
                                    width: compact ? 15 : circleSize,
                                    height: compact ? 15 : circleSize,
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
                            cursorColor: primaryAccent,
                            style: AppTextStyles.todoBody.copyWith(
                              color: dark
                                  ? scheme.onSurface
                                  : AppColors.textPrimary,
                            ),
                            decoration: InputDecoration(
                              hintText: _createAsFolder
                                  ? '文件夹名称…'
                                  : '新建待办（敲空格建文件夹）…',
                              hintStyle: AppTextStyles.todoBody.copyWith(
                                color: dark
                                    ? tokens.axisLabel
                                    : AppColors.textSecondary,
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
                                    ? (dark
                                          ? primaryAccent.withValues(alpha: 0.24)
                                          : AppColors.primaryContainer)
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
                                              ? primaryAccent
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
                                                    ? primaryAccent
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

    final promptColor = dark ? tokens.axisLabel : AppColors.textSecondary;
    final alignedTextGap = math.max(
      12.0,
      btnInset + minTarget - AppConstants.lg - circleSize,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppConstants.lg,
        0,
        AppConstants.lg,
        AppConstants.cardGap,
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
              padding: const EdgeInsets.symmetric(horizontal: AppConstants.lg),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: circleSize,
                    height: 24,
                    child: Center(
                      child: Icon(
                        Icons.add_rounded,
                        size: 20,
                        color: promptColor,
                      ),
                    ),
                  ),
                  SizedBox(width: alignedTextGap),
                  Expanded(
                    child: Text(
                      '新建待办或文件夹…',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.todoBody.copyWith(
                        color: promptColor,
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
    required String? currentFolderId,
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
                _syncBatchBar(
                  currentFolderId: currentFolderId,
                  directTodos: directTodos,
                );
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
    required String? currentFolderId,
    required List<ShelfTodo> directTodos,
    required bool selected,
    required double cardHeight,
    required double minTarget,
    required ColorScheme scheme,
    required bool dark,
  }) {
    final primaryAccent = dark ? scheme.primary : AppColors.primary;
    final fill = selected
        ? scheme.primaryContainer.withValues(alpha: dark ? 0.28 : 0.35)
        : (dark ? scheme.surfaceContainerLow : AppColors.cardSurface);
    final titleColor = todo.done
        ? (dark
              ? scheme.onSurfaceVariant.withValues(alpha: 0.55)
              : AppColors.textMuted)
        : (dark ? scheme.onSurface : AppColors.textPrimary);
    final duration = AppMotion.resolve(context, AppMotion.fast);

    void toggleSelection() {
      setState(() {
        if (!_selectedTodoIds.add(todo.id)) {
          _selectedTodoIds.remove(todo.id);
        }
        _syncBatchBar(
          currentFolderId: currentFolderId,
          directTodos: directTodos,
        );
      });
    }

    return Material(
      color: fill,
      borderRadius: BorderRadius.circular(_cardRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: toggleSelection,
        child: Container(
          constraints: BoxConstraints(minHeight: cardHeight),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_cardRadius),
            border: selected
                ? Border.all(color: primaryAccent, width: 1.5)
                : null,
          ),
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: minTarget,
                height: minTarget,
                child: Center(
                  child: AnimatedContainer(
                    duration: duration,
                    curve: AppMotion.emphasized,
                    width: AppConstants.checkCircleSize,
                    height: AppConstants.checkCircleSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selected ? primaryAccent : Colors.transparent,
                      border: Border.all(
                        color: selected
                            ? Colors.transparent
                            : (dark
                                  ? scheme.onSurfaceVariant
                                  : AppColors.textMuted),
                        width: 1.5,
                      ),
                    ),
                    child: selected
                        ? Icon(
                            Icons.check_rounded,
                            size: 13,
                            color: scheme.onPrimary,
                          )
                        : null,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  todo.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.todoBody.copyWith(
                    color: titleColor,
                    decoration: todo.done ? TextDecoration.lineThrough : null,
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
                    color: dark
                        ? scheme.onSurfaceVariant
                        : AppColors.textMuted,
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

class _ShelfTodoMetaBadges extends ConsumerWidget {
  const _ShelfTodoMetaBadges({
    required this.todoId,
    required this.color,
  });

  final String todoId;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meta = ref.watch(
      itemMetaProvider.select((s) => s.metaFor(ItemRef.forTodo(todoId))),
    );
    return ItemMetaBadges(
      meta: meta,
      color: color,
      showSchedule: true,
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

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppFloatingPanelHeader(
          icon: Icons.folder_outlined,
          title: '编辑文件夹',
          onClose: () => Navigator.of(context).pop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppFloatingPanelCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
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
                    ],
                  ),
                ),
                const SizedBox(height: AppConstants.md),
                Row(
                  children: <Widget>[
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size(target, target),
                      ),
                      onPressed: () => Navigator.of(
                        context,
                      ).pop(const _FolderEditAction.move()),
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
        ),
      ],
    );
  }
}
