import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/constants/colors.dart';
import '../core/utils/coalesced_prefs_writer.dart';
import '../data/models/file_shelf_models.dart';
import '../data/models/settings_model.dart';
import 'providers.dart';

/// 底部导航栏顶层主工作区：左侧「时间轴」（含刻度轴 / 时段 / 行为链），右侧「文件栏」。
enum MainNavTab { timeline, files }

final mainNavTabProvider = StateProvider<MainNavTab>((ref) => MainNavTab.timeline);

/// 当前在「文件栏」视图中进入的文件夹 ID：`null` 表示根目录。
final activeShelfFolderIdProvider = StateProvider<String?>((ref) => null);

/// 独立跨天「文件栏」状态管理器：持久化至 SharedPreferences（合批防抖落盘，内存 0 延迟）。
class FileShelfNotifier extends Notifier<FileShelfState> {
  static const _prefKey = '${AppSettings.keyPrefix}file_shelf_v1';
  static const _uuid = Uuid();

  CoalescedPrefsWriter? _writer;

  @override
  FileShelfState build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final writer = CoalescedPrefsWriter();
    _writer = writer;
    ref.onDispose(() {
      writer.dispose();
      if (identical(_writer, writer)) _writer = null;
    });
    return FileShelfState.fromJsonString(prefs.getString(_prefKey));
  }

  void _save(FileShelfState next) {
    state = next;
    final prefs = ref.read(sharedPreferencesProvider);
    final writer = _writer;
    if (writer != null) {
      writer.schedule(prefs, _prefKey, () => next.toJsonString());
    } else {
      prefs.setString(_prefKey, next.toJsonString());
    }
  }

  ShelfFolder? addFolder({
    String? parentId,
    required String name,
    int? colorArgb,
  }) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final siblings = state.childFoldersOf(parentId);
    final nextOrder = siblings.isEmpty
        ? 0
        : siblings.map((f) => f.sortOrder).reduce((a, b) => a > b ? a : b) + 1;
    final created = ShelfFolder(
      id: _uuid.v4(),
      parentId: parentId,
      name: trimmed,
      colorArgb: colorArgb ?? AppColors.eventPaletteArgb[0],
      sortOrder: nextOrder,
      createdAt: DateTime.now(),
    );
    _save(state.copyWith(folders: <ShelfFolder>[...state.folders, created]));
    return created;
  }

  ShelfTodo? addTodo({
    String? folderId,
    required String title,
    int? colorArgb,
    String? notes,
    String? location,
    String? linkedEventId,
  }) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return null;
    final siblings = state.directTodosOf(folderId);
    final nextOrder = siblings.isEmpty
        ? 0
        : siblings.map((t) => t.sortOrder).reduce((a, b) => a > b ? a : b) + 1;
    final created = ShelfTodo(
      id: _uuid.v4(),
      folderId: folderId,
      title: trimmed,
      colorArgb: colorArgb ?? AppColors.eventPaletteArgb[0],
      notes: notes,
      location: location,
      linkedEventId: linkedEventId,
      sortOrder: nextOrder,
      createdAt: DateTime.now(),
    );
    _save(state.copyWith(todos: <ShelfTodo>[...state.todos, created]));
    return created;
  }

  void renameFolder(String folderId, String nextName, {int? colorArgb}) {
    final trimmed = nextName.trim();
    if (trimmed.isEmpty) return;
    final nextFolders = state.folders
        .map(
          (f) => f.id == folderId
              ? f.copyWith(name: trimmed, colorArgb: colorArgb ?? f.colorArgb)
              : f,
        )
        .toList(growable: false);
    _save(state.copyWith(folders: nextFolders));
  }

  /// 更新指定目录（`null` 表示根目录）的专属备注；空白内容自动清空。
  void updateFolderNotes(String? folderId, String? notes) {
    final trimmed = notes?.trim() ?? '';
    if (folderId == null) {
      if ((state.rootNotes ?? '') == trimmed) return;
      _save(
        state.copyWith(
          rootNotes: trimmed.isEmpty ? null : trimmed,
          clearRootNotes: trimmed.isEmpty,
        ),
      );
      return;
    }
    var changed = false;
    final nextFolders = state.folders
        .map((f) {
          if (f.id != folderId) return f;
          if ((f.notes ?? '') == trimmed) return f;
          changed = true;
          return f.copyWith(
            notes: trimmed.isEmpty ? null : trimmed,
            clearNotes: trimmed.isEmpty,
          );
        })
        .toList(growable: false);
    if (changed) {
      _save(state.copyWith(folders: nextFolders));
    }
  }

  void updateTodo(ShelfTodo updated) {
    final nextTodos = state.todos
        .map((t) => t.id == updated.id ? updated : t)
        .toList(growable: false);
    _save(state.copyWith(todos: nextTodos));
  }

  void toggleTodoDone(String todoId) {
    final now = DateTime.now();
    final nextTodos = state.todos
        .map((t) {
          if (t.id != todoId) return t;
          final nextDone = !t.done;
          return t.copyWith(
            done: nextDone,
            completedAt: nextDone ? now : null,
            clearCompletedAt: !nextDone,
          );
        })
        .toList(growable: false);
    _save(state.copyWith(todos: nextTodos));
  }

  void setTodosDone(Iterable<String> todoIds, bool done) {
    final idSet = todoIds.toSet();
    if (idSet.isEmpty) return;
    final now = DateTime.now();
    final nextTodos = state.todos
        .map(
          (t) => idSet.contains(t.id)
              ? t.copyWith(
                  done: done,
                  completedAt: done ? now : null,
                  clearCompletedAt: !done,
                )
              : t,
        )
        .toList(growable: false);
    _save(state.copyWith(todos: nextTodos));
  }

  /// 递归删除文件夹及其全部子级目录与子级待办。
  void deleteFolder(String folderId) {
    final doomedIds = state.subtreeFolderIds(folderId);
    if (doomedIds.isEmpty) return;
    final nextFolders = state.folders
        .where((f) => !doomedIds.contains(f.id))
        .toList(growable: false);
    final nextTodos = state.todos
        .where((t) => t.folderId == null || !doomedIds.contains(t.folderId))
        .toList(growable: false);
    _save(state.copyWith(folders: nextFolders, todos: nextTodos));
  }

  /// 原子批量删除选中的文件夹（含子孙目录与下属待办）及选中的直属待办，返回被删除的全部待办 ID 集合。
  Set<String> batchDeleteItems({
    Set<String> folderIds = const <String>{},
    Set<String> todoIds = const <String>{},
  }) {
    if (folderIds.isEmpty && todoIds.isEmpty) return const <String>{};
    final doomedFolderIds = <String>{};
    for (final fid in folderIds) {
      doomedFolderIds.addAll(state.subtreeFolderIds(fid));
    }
    final doomedTodoIds = <String>{...todoIds};
    for (final t in state.todos) {
      if (t.folderId != null && doomedFolderIds.contains(t.folderId)) {
        doomedTodoIds.add(t.id);
      }
    }
    final nextFolders = state.folders
        .where((f) => !doomedFolderIds.contains(f.id))
        .toList(growable: false);
    final nextTodos = state.todos
        .where((t) => !doomedTodoIds.contains(t.id))
        .toList(growable: false);
    _save(state.copyWith(folders: nextFolders, todos: nextTodos));
    return doomedTodoIds;
  }

  /// 原子批量移动选中的文件夹与待办到目标父目录（自动跳过循环父子关系）。
  void batchMoveItems({
    Set<String> folderIds = const <String>{},
    Set<String> todoIds = const <String>{},
    required String? targetFolderId,
  }) {
    if (folderIds.isEmpty && todoIds.isEmpty) return;
    final movableFolderIds = <String>{};
    for (final fid in folderIds) {
      if (targetFolderId == fid) continue;
      if (targetFolderId != null && state.isDescendantOf(targetFolderId, fid)) {
        continue;
      }
      movableFolderIds.add(fid);
    }

    final existingFolders = state.childFoldersOf(targetFolderId);
    var nextFolderOrder = existingFolders.isEmpty
        ? 0
        : existingFolders
                  .map((f) => f.sortOrder)
                  .reduce((a, b) => a > b ? a : b) +
              1;
    final nextFolders = movableFolderIds.isEmpty
        ? state.folders
        : state.folders
              .map(
                (f) => movableFolderIds.contains(f.id)
                    ? f.copyWith(
                        parentId: targetFolderId,
                        clearParentId: targetFolderId == null,
                        sortOrder: nextFolderOrder++,
                      )
                    : f,
              )
              .toList(growable: false);

    final existingTodos = state.directTodosOf(targetFolderId);
    var nextTodoOrder = existingTodos.isEmpty
        ? 0
        : existingTodos
                  .map((t) => t.sortOrder)
                  .reduce((a, b) => a > b ? a : b) +
              1;
    final nextTodos = todoIds.isEmpty
        ? state.todos
        : state.todos
              .map(
                (t) => todoIds.contains(t.id)
                    ? t.copyWith(
                        folderId: targetFolderId,
                        clearFolderId: targetFolderId == null,
                        sortOrder: nextTodoOrder++,
                      )
                    : t,
              )
              .toList(growable: false);

    _save(state.copyWith(folders: nextFolders, todos: nextTodos));
  }

  void deleteTodos(Iterable<String> todoIds) {
    final idSet = todoIds.toSet();
    if (idSet.isEmpty) return;
    final nextTodos = state.todos
        .where((t) => !idSet.contains(t.id))
        .toList(growable: false);
    _save(state.copyWith(todos: nextTodos));
  }

  void moveTodosToFolder(Iterable<String> todoIds, String? targetFolderId) {
    final idSet = todoIds.toSet();
    if (idSet.isEmpty) return;
    final existing = state.directTodosOf(targetFolderId);
    var nextOrder = existing.isEmpty
        ? 0
        : existing.map((t) => t.sortOrder).reduce((a, b) => a > b ? a : b) + 1;
    final nextTodos = state.todos
        .map((t) {
          if (!idSet.contains(t.id)) return t;
          return t.copyWith(
            folderId: targetFolderId,
            clearFolderId: targetFolderId == null,
            sortOrder: nextOrder++,
          );
        })
        .toList(growable: false);
    _save(state.copyWith(todos: nextTodos));
  }

  /// 移动文件夹到目标父目录（自动拦截移入自身或子孙目录）。
  bool moveFolderToParent(String folderId, String? targetParentId) {
    if (targetParentId == folderId) return false;
    if (targetParentId != null &&
        state.isDescendantOf(targetParentId, folderId)) {
      return false;
    }
    final targetSiblings = state.childFoldersOf(targetParentId);
    final nextOrder = targetSiblings.isEmpty
        ? 0
        : targetSiblings
                  .map((f) => f.sortOrder)
                  .reduce((a, b) => a > b ? a : b) +
              1;
    final nextFolders = state.folders
        .map(
          (f) => f.id == folderId
              ? f.copyWith(
                  parentId: targetParentId,
                  clearParentId: targetParentId == null,
                  sortOrder: nextOrder,
                )
              : f,
        )
        .toList(growable: false);
    _save(state.copyWith(folders: nextFolders));
    return true;
  }

  void reorderFolders(String? parentId, int oldIndex, int newIndex) {
    final siblings = List<ShelfFolder>.from(state.childFoldersOf(parentId));
    if (oldIndex < 0 ||
        oldIndex >= siblings.length ||
        newIndex < 0 ||
        newIndex > siblings.length) {
      return;
    }
    var targetIndex = newIndex;
    if (oldIndex < targetIndex) targetIndex -= 1;
    if (oldIndex == targetIndex) return;
    final moved = siblings.removeAt(oldIndex);
    siblings.insert(targetIndex, moved);
    final orderById = <String, int>{
      for (int i = 0; i < siblings.length; i++) siblings[i].id: i,
    };
    final nextFolders = state.folders
        .map(
          (f) => orderById.containsKey(f.id)
              ? f.copyWith(sortOrder: orderById[f.id])
              : f,
        )
        .toList(growable: false);
    _save(state.copyWith(folders: nextFolders));
  }

  void reorderTodos(String? folderId, int oldIndex, int newIndex) {
    final siblings = List<ShelfTodo>.from(state.directTodosOf(folderId));
    if (oldIndex < 0 ||
        oldIndex >= siblings.length ||
        newIndex < 0 ||
        newIndex > siblings.length) {
      return;
    }
    var targetIndex = newIndex;
    if (oldIndex < targetIndex) targetIndex -= 1;
    if (oldIndex == targetIndex) return;
    final moved = siblings.removeAt(oldIndex);
    siblings.insert(targetIndex, moved);
    final orderById = <String, int>{
      for (int i = 0; i < siblings.length; i++) siblings[i].id: i,
    };
    final nextTodos = state.todos
        .map(
          (t) => orderById.containsKey(t.id)
              ? t.copyWith(sortOrder: orderById[t.id])
              : t,
        )
        .toList(growable: false);
    _save(state.copyWith(todos: nextTodos));
  }

  /// 将待办加入指定日期的「今日挑战」；若已在当天挑战中返回 `false`。
  bool addTodoToChallenge(String todoId, DateTime date) {
    final dateKey = FileShelfState.dateKeyOf(date);
    final existing = state.todoById(todoId);
    if (existing == null || existing.challengeDate == dateKey) {
      return false;
    }
    final currentList = state.challengeTodosForDate(date);
    final nextOrder = currentList.isEmpty
        ? 0
        : currentList
                  .map((t) => t.challengeOrder)
                  .reduce((a, b) => a > b ? a : b) +
              1;
    final nextTodos = state.todos
        .map(
          (t) => t.id == todoId
              ? t.copyWith(challengeDate: dateKey, challengeOrder: nextOrder)
              : t,
        )
        .toList(growable: false);
    _save(state.copyWith(todos: nextTodos));
    return true;
  }

  /// 将待办移出「今日挑战」（不删除原待办）。
  bool removeTodoFromChallenge(String todoId) {
    final existing = state.todoById(todoId);
    if (existing == null || existing.challengeDate == null) {
      return false;
    }
    final nextTodos = state.todos
        .map(
          (t) => t.id == todoId
              ? t.copyWith(clearChallengeDate: true, challengeOrder: 0)
              : t,
        )
        .toList(growable: false);
    _save(state.copyWith(todos: nextTodos));
    return true;
  }

  /// 从暂存面板放回一条待办到指定目录与精确位置（`anchorTodoId` 为空时追加到该目录末尾）。
  void restoreTodoToFolder(
    ShelfTodo todo, {
    required String? folderId,
    String? anchorTodoId,
    bool after = true,
  }) {
    final placed = todo.copyWith(
      folderId: folderId,
      clearFolderId: folderId == null,
    );
    final siblings = state
        .directTodosOf(folderId)
        .where((t) => t.id != placed.id)
        .toList();
    var insertIndex = siblings.length;
    if (anchorTodoId != null) {
      final anchorIdx = siblings.indexWhere((t) => t.id == anchorTodoId);
      if (anchorIdx >= 0) {
        insertIndex = after ? anchorIdx + 1 : anchorIdx;
      }
    }
    siblings.insert(insertIndex, placed);
    final orderById = <String, int>{
      for (int i = 0; i < siblings.length; i++) siblings[i].id: i,
    };
    final nextTodos = <ShelfTodo>[
      for (final t in state.todos)
        if (t.id != placed.id)
          orderById.containsKey(t.id)
              ? t.copyWith(sortOrder: orderById[t.id])
              : t,
      placed.copyWith(sortOrder: orderById[placed.id] ?? insertIndex),
    ];
    _save(state.copyWith(todos: nextTodos));
  }

  void restoreSnapshot(FileShelfState snapshot) {
    _save(snapshot);
  }
}

final fileShelfProvider = NotifierProvider<FileShelfNotifier, FileShelfState>(
  FileShelfNotifier.new,
);
