import 'dart:convert';

import '../../core/constants/colors.dart';

/// 文件栏中的结构容器（文件夹）：只作结构骨架与自下而上递归进度展示，不支持手动勾选。
class ShelfFolder {
  const ShelfFolder({
    required this.id,
    this.parentId,
    required this.name,
    this.colorArgb = 0xFF4A90D9,
    this.notes,
    this.sortOrder = 0,
    required this.createdAt,
  });

  final String id;
  final String? parentId;
  final String name;
  final int colorArgb;
  /// 文件夹专属备注/说明。
  final String? notes;
  final int sortOrder;
  final DateTime createdAt;

  ShelfFolder copyWith({
    String? id,
    String? parentId,
    bool clearParentId = false,
    String? name,
    int? colorArgb,
    String? notes,
    bool clearNotes = false,
    int? sortOrder,
    DateTime? createdAt,
  }) => ShelfFolder(
    id: id ?? this.id,
    parentId: clearParentId ? null : (parentId ?? this.parentId),
    name: name ?? this.name,
    colorArgb: colorArgb ?? this.colorArgb,
    notes: clearNotes ? null : (notes ?? this.notes),
    sortOrder: sortOrder ?? this.sortOrder,
    createdAt: createdAt ?? this.createdAt,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'parentId': parentId,
    'name': name,
    'colorArgb': colorArgb,
    if (notes != null && notes!.trim().isNotEmpty) 'notes': notes,
    'sortOrder': sortOrder,
    'createdAt': createdAt.toIso8601String(),
  };

  factory ShelfFolder.fromJson(Map<String, Object?> json) => ShelfFolder(
    id: (json['id'] as String?) ?? '',
    parentId: json['parentId'] as String?,
    name: (json['name'] as String?) ?? '',
    colorArgb:
        (json['colorArgb'] as num?)?.toInt() ?? AppColors.eventPaletteArgb[0],
    notes: json['notes'] as String?,
    sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
    createdAt:
        DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
  );
}

/// 文件栏中的执行待办项：可处于根目录或任意文件夹下，支持属性、颜色、排序与完成勾选。
class ShelfTodo {
  const ShelfTodo({
    required this.id,
    this.folderId,
    required this.title,
    this.done = false,
    this.completedAt,
    this.colorArgb = 0xFF4A90D9,
    this.notes,
    this.location,
    this.linkedEventId,
    this.challengeDate,
    this.challengeOrder = 0,
    this.sortOrder = 0,
    required this.createdAt,
  });

  final String id;
  final String? folderId;
  final String title;
  final bool done;
  final DateTime? completedAt;
  final int colorArgb;
  final String? notes;
  final String? location;
  final String? linkedEventId;
  /// 加入「今日挑战」的本地日期键（`YYYY-MM-DD`）；`null` 表示未加入任何日期的挑战。
  final String? challengeDate;
  /// 在「今日挑战」面板中的展示顺序。
  final int challengeOrder;
  final int sortOrder;
  final DateTime createdAt;

  ShelfTodo copyWith({
    String? id,
    String? folderId,
    bool clearFolderId = false,
    String? title,
    bool? done,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    int? colorArgb,
    String? notes,
    bool clearNotes = false,
    String? location,
    bool clearLocation = false,
    String? linkedEventId,
    bool clearLinkedEventId = false,
    String? challengeDate,
    bool clearChallengeDate = false,
    int? challengeOrder,
    int? sortOrder,
    DateTime? createdAt,
  }) => ShelfTodo(
    id: id ?? this.id,
    folderId: clearFolderId ? null : (folderId ?? this.folderId),
    title: title ?? this.title,
    done: done ?? this.done,
    completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
    colorArgb: colorArgb ?? this.colorArgb,
    notes: clearNotes ? null : (notes ?? this.notes),
    location: clearLocation ? null : (location ?? this.location),
    linkedEventId: clearLinkedEventId
        ? null
        : (linkedEventId ?? this.linkedEventId),
    challengeDate: clearChallengeDate
        ? null
        : (challengeDate ?? this.challengeDate),
    challengeOrder: challengeOrder ?? this.challengeOrder,
    sortOrder: sortOrder ?? this.sortOrder,
    createdAt: createdAt ?? this.createdAt,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'folderId': folderId,
    'title': title,
    'done': done,
    if (completedAt != null) 'completedAt': completedAt!.toIso8601String(),
    'colorArgb': colorArgb,
    if (notes != null) 'notes': notes,
    if (location != null) 'location': location,
    if (linkedEventId != null) 'linkedEventId': linkedEventId,
    if (challengeDate != null) 'challengeDate': challengeDate,
    if (challengeOrder != 0) 'challengeOrder': challengeOrder,
    'sortOrder': sortOrder,
    'createdAt': createdAt.toIso8601String(),
  };

  factory ShelfTodo.fromJson(Map<String, Object?> json) => ShelfTodo(
    id: (json['id'] as String?) ?? '',
    folderId: json['folderId'] as String?,
    title: (json['title'] as String?) ?? '',
    done: (json['done'] as bool?) ?? false,
    completedAt: DateTime.tryParse((json['completedAt'] as String?) ?? ''),
    colorArgb:
        (json['colorArgb'] as num?)?.toInt() ?? AppColors.eventPaletteArgb[0],
    notes: json['notes'] as String?,
    location: json['location'] as String?,
    linkedEventId: json['linkedEventId'] as String?,
    challengeDate: json['challengeDate'] as String?,
    challengeOrder: (json['challengeOrder'] as num?)?.toInt() ?? 0,
    sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
    createdAt:
        DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
  );
}

/// 「今日挑战」按所属文件夹路径归组后的目录树分组。
class ChallengePathGroup {
  ChallengePathGroup({
    required this.folderId,
    required this.breadcrumbs,
    required this.pathLabel,
    required this.todos,
    int? doneCount,
  }) : doneCount = doneCount ?? _countDone(todos);

  static int _countDone(List<ShelfTodo> items) {
    var count = 0;
    for (final t in items) {
      if (t.done) count++;
    }
    return count;
  }

  /// 归属文件夹 ID；`null` 表示文件栏根目录。
  final String? folderId;

  /// 自顶向下的完整祖先目录链（根目录为空列表）。
  final List<ShelfFolder> breadcrumbs;

  /// 完整路径展示文本（如 `高数 / 第三章` 或 `文件栏（根目录）`）。
  final String pathLabel;

  /// 该路径下加入今日挑战的待办列表（保持加入顺序）。
  final List<ShelfTodo> todos;

  ShelfFolder? get leafFolder => breadcrumbs.isEmpty ? null : breadcrumbs.last;

  final int doneCount;

  int get totalCount => todos.length;

  bool get allDone => todos.isNotEmpty && doneCount == todos.length;
}

/// [FileShelfState] 内部惰性 O(F + T) 预计算索引：
/// 借助 `Expando` 在完全保持 `const FileShelfState()` 兼容性的前提下，
/// 将 `folderById` / `childFoldersOf` / `directTodosOf` / `recursiveProgressOf` /
/// `challengeTodosForDate` 从 O(F²) ~ O(F³ + F·T) 彻底降为 O(1) 零分配查询。
class _FileShelfIndex {
  _FileShelfIndex(FileShelfState state) {
    final folderMap = <String, ShelfFolder>{};
    final childBuckets = <String?, List<ShelfFolder>>{};
    for (final f in state.folders) {
      folderMap[f.id] = f;
      childBuckets.putIfAbsent(f.parentId, () => <ShelfFolder>[]).add(f);
    }
    for (final entry in childBuckets.entries) {
      entry.value.sort((a, b) {
        final cmp = a.sortOrder.compareTo(b.sortOrder);
        return cmp != 0 ? cmp : a.createdAt.compareTo(b.createdAt);
      });
    }
    folderById = folderMap;
    childrenByParent = <String?, List<ShelfFolder>>{
      for (final e in childBuckets.entries)
        e.key: List<ShelfFolder>.unmodifiable(e.value),
    };

    final todoBuckets = <String?, List<ShelfTodo>>{};
    final challengeBuckets = <String, List<ShelfTodo>>{};
    final directDoneCount = <String, int>{};
    final directTotalCount = <String, int>{};
    final todoByIdMap = <String, ShelfTodo>{};
    var totalDone = 0;

    for (final t in state.todos) {
      todoByIdMap[t.id] = t;
      todoBuckets.putIfAbsent(t.folderId, () => <ShelfTodo>[]).add(t);
      if (t.done) totalDone++;
      final fid = t.folderId;
      if (fid != null) {
        directTotalCount[fid] = (directTotalCount[fid] ?? 0) + 1;
        if (t.done) {
          directDoneCount[fid] = (directDoneCount[fid] ?? 0) + 1;
        }
      }
      final cDate = t.challengeDate;
      if (cDate != null && cDate.isNotEmpty) {
        challengeBuckets.putIfAbsent(cDate, () => <ShelfTodo>[]).add(t);
      }
    }
    for (final entry in todoBuckets.entries) {
      entry.value.sort((a, b) {
        final cmp = a.sortOrder.compareTo(b.sortOrder);
        return cmp != 0 ? cmp : a.createdAt.compareTo(b.createdAt);
      });
    }
    for (final entry in challengeBuckets.entries) {
      entry.value.sort((a, b) {
        final cmp = a.challengeOrder.compareTo(b.challengeOrder);
        return cmp != 0 ? cmp : a.createdAt.compareTo(b.createdAt);
      });
    }
    todoById = todoByIdMap;
    todosByFolder = <String?, List<ShelfTodo>>{
      for (final e in todoBuckets.entries)
        e.key: List<ShelfTodo>.unmodifiable(e.value),
    };
    challengeByDateKey = <String, List<ShelfTodo>>{
      for (final e in challengeBuckets.entries)
        e.key: List<ShelfTodo>.unmodifiable(e.value),
    };
    overallProgress = (done: totalDone, total: state.todos.length);

    // 记忆化后序 DFS（带防环保护）：O(F) 一次性算出全部文件夹的递归进度
    final progressMap = <String, ({int done, int total})>{};
    final visiting = <String>{};
    ({int done, int total}) computeProgress(String folderId) {
      final cached = progressMap[folderId];
      if (cached != null) return cached;
      if (!visiting.add(folderId)) return (done: 0, total: 0);
      var done = directDoneCount[folderId] ?? 0;
      var total = directTotalCount[folderId] ?? 0;
      final children = childrenByParent[folderId];
      if (children != null) {
        for (final child in children) {
          final sub = computeProgress(child.id);
          done += sub.done;
          total += sub.total;
        }
      }
      visiting.remove(folderId);
      final res = (done: done, total: total);
      progressMap[folderId] = res;
      return res;
    }

    for (final f in state.folders) {
      computeProgress(f.id);
    }
    recursiveProgressById = progressMap;
  }

  late final Map<String, ShelfFolder> folderById;
  late final Map<String, ShelfTodo> todoById;
  late final Map<String?, List<ShelfFolder>> childrenByParent;
  late final Map<String?, List<ShelfTodo>> todosByFolder;
  late final Map<String, List<ShelfTodo>> challengeByDateKey;
  late final Map<String, ({int done, int total})> recursiveProgressById;
  late final ({int done, int total}) overallProgress;
  final Map<String, List<ShelfFolder>> _breadcrumbCache =
      <String, List<ShelfFolder>>{};
  final Map<String, String> _pathLabelCache = <String, String>{};
  final Map<String, List<ChallengePathGroup>> _challengeGroupsCache =
      <String, List<ChallengePathGroup>>{};

  List<ShelfFolder> breadcrumbPath(String? folderId) {
    if (folderId == null) return const <ShelfFolder>[];
    final cached = _breadcrumbCache[folderId];
    if (cached != null) return cached;
    final path = <ShelfFolder>[];
    final visited = <String>{};
    String? cursor = folderId;
    while (cursor != null && visited.add(cursor)) {
      final f = folderById[cursor];
      if (f == null) break;
      path.add(f);
      cursor = f.parentId;
    }
    final result = List<ShelfFolder>.unmodifiable(path.reversed);
    _breadcrumbCache[folderId] = result;
    return result;
  }

  String folderPathLabel(String? folderId) {
    if (folderId == null) return '文件栏（根目录）';
    final cached = _pathLabelCache[folderId];
    if (cached != null) return cached;
    final path = breadcrumbPath(folderId);
    final label = path.isEmpty
        ? '文件栏（根目录）'
        : path.map((f) => f.name).join(' / ');
    _pathLabelCache[folderId] = label;
    return label;
  }

  List<ChallengePathGroup> challengePathGroupsForDateKey(String dateKey) {
    final cached = _challengeGroupsCache[dateKey];
    if (cached != null) return cached;
    final items = challengeByDateKey[dateKey];
    if (items == null || items.isEmpty) return const <ChallengePathGroup>[];
    final result = groupItems(items);
    _challengeGroupsCache[dateKey] = result;
    return result;
  }

  List<ChallengePathGroup> groupItems(List<ShelfTodo> items) {
    if (items.isEmpty) return const <ChallengePathGroup>[];
    final grouped = <String?, List<ShelfTodo>>{};
    for (final todo in items) {
      final normalizedFolderId =
          todo.folderId != null && folderById.containsKey(todo.folderId)
          ? todo.folderId
          : null;
      grouped.putIfAbsent(normalizedFolderId, () => <ShelfTodo>[]).add(todo);
    }
    return List<ChallengePathGroup>.unmodifiable(<ChallengePathGroup>[
      for (final entry in grouped.entries)
        ChallengePathGroup(
          folderId: entry.key,
          breadcrumbs: breadcrumbPath(entry.key),
          pathLabel: folderPathLabel(entry.key),
          todos: List<ShelfTodo>.unmodifiable(entry.value),
        ),
    ]);
  }
}

/// 跨天独立的「文件栏」聚合状态与树形结构查询工具。
class FileShelfState {
  const FileShelfState({
    this.folders = const <ShelfFolder>[],
    this.todos = const <ShelfTodo>[],
    this.rootNotes,
  });

  static const empty = FileShelfState();
  static final Expando<_FileShelfIndex> _indexCache =
      Expando<_FileShelfIndex>('fileShelfIndex');

  final List<ShelfFolder> folders;
  final List<ShelfTodo> todos;
  /// 文件栏根目录专属备注/说明。
  final String? rootNotes;

  _FileShelfIndex get _index =>
      _indexCache[this] ?? (_indexCache[this] = _FileShelfIndex(this));

  FileShelfState copyWith({
    List<ShelfFolder>? folders,
    List<ShelfTodo>? todos,
    String? rootNotes,
    bool clearRootNotes = false,
  }) => FileShelfState(
    folders: folders ?? this.folders,
    todos: todos ?? this.todos,
    rootNotes: clearRootNotes ? null : (rootNotes ?? this.rootNotes),
  );

  /// 读取指定目录（`null` 表示根目录）的专属备注。
  String? notesOfFolder(String? folderId) =>
      folderId == null ? rootNotes : folderById(folderId)?.notes;

  /// 收集指定文件夹（含全部嵌套子文件夹）下的所有待办项。
  List<ShelfTodo> subtreeTodosOf(String folderId) {
    final ids = subtreeFolderIds(folderId);
    if (ids.isEmpty) return const <ShelfTodo>[];
    final result = <ShelfTodo>[];
    for (final fid in ids) {
      result.addAll(directTodosOf(fid));
    }
    return result;
  }

  ShelfFolder? folderById(String? id) =>
      id == null ? null : _index.folderById[id];

  ShelfTodo? todoById(String? id) => id == null ? null : _index.todoById[id];

  List<ShelfFolder> childFoldersOf(String? parentId) =>
      _index.childrenByParent[parentId] ?? const <ShelfFolder>[];

  List<ShelfTodo> directTodosOf(String? folderId) =>
      _index.todosByFolder[folderId] ?? const <ShelfTodo>[];

  List<ShelfFolder> breadcrumbPath(String? folderId) =>
      _index.breadcrumbPath(folderId);

  /// 收集以 [rootFolderId] 为根的子树全部文件夹 ID（带防环保护，O(Subtree)）。
  Set<String> subtreeFolderIds(String rootFolderId) {
    final idx = _index;
    final result = <String>{};
    final queue = <String>[rootFolderId];
    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      if (!result.add(current)) continue;
      final children = idx.childrenByParent[current];
      if (children != null) {
        for (final f in children) {
          if (!result.contains(f.id)) {
            queue.add(f.id);
          }
        }
      }
    }
    return result;
  }

  /// 判断 [candidateId] 是否为 [ancestorId] 的后代（包含自身返回 false，仅后代返回 true）。
  bool isDescendantOf(String candidateId, String ancestorId) {
    if (candidateId == ancestorId) return false;
    final map = _index.folderById;
    final visited = <String>{};
    String? cursor = candidateId;
    while (cursor != null && visited.add(cursor)) {
      final f = map[cursor];
      if (f == null) break;
      if (f.parentId == ancestorId) return true;
      cursor = f.parentId;
    }
    return false;
  }

  /// 自下而上递归统计 [folderId] 及其所有嵌套子文件夹内的待办完成进度（O(1) 命中索引）。
  ({int done, int total}) recursiveProgressOf(String folderId) =>
      _index.recursiveProgressById[folderId] ?? (done: 0, total: 0);

  /// 仅当文件夹（含子级）存在待办且全部完成时，母级文件夹才自动标为完成。
  bool isFolderCompleted(String folderId) {
    final p = recursiveProgressOf(folderId);
    return p.total > 0 && p.done == p.total;
  }

  ({int done, int total}) get overallProgress => _index.overallProgress;

  /// 生成用于匹配「今日挑战」的本地日期键（`YYYY-MM-DD`）。
  static String dateKeyOf(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month < 10 ? '0${date.month}' : '${date.month}';
    final d = date.day < 10 ? '0${date.day}' : '${date.day}';
    return '$y-$m-$d';
  }

  /// 查询指定日期的「今日挑战」待办列表（按加入顺序排列，O(1) 命中索引）。
  List<ShelfTodo> challengeTodosForDate(DateTime date) =>
      _index.challengeByDateKey[dateKeyOf(date)] ?? const <ShelfTodo>[];

  /// 判断待办是否已加入指定日期的「今日挑战」（O(1)）。
  bool isTodoInChallenge(String todoId, DateTime date) =>
      _index.todoById[todoId]?.challengeDate == dateKeyOf(date);

  /// 统计指定日期「今日挑战」的完成进度。
  ({int done, int total}) challengeProgressForDate(DateTime date) {
    final list = challengeTodosForDate(date);
    var done = 0;
    for (final t in list) {
      if (t.done) done++;
    }
    return (done: done, total: list.length);
  }

  /// 格式化待办所属文件夹路径，供「今日挑战」路径头部展示（O(1) 缓存）。
  String folderPathLabel(String? folderId) => _index.folderPathLabel(folderId);

  /// 查询指定日期已归组的「今日挑战」路径树（O(1) 记忆化）。
  List<ChallengePathGroup> challengePathGroupsForDate(DateTime date) =>
      _index.challengePathGroupsForDateKey(dateKeyOf(date));

  /// 将挑战待办按所属文件夹路径归组（保留首次出现顺序，孤立目录自动回退根目录）。
  List<ChallengePathGroup> groupChallengeTodosByPath(List<ShelfTodo> items) =>
      _index.groupItems(items);

  String toJsonString() => jsonEncode(<String, Object?>{
    'folders': folders.map((f) => f.toJson()).toList(growable: false),
    'todos': todos.map((t) => t.toJson()).toList(growable: false),
    if (rootNotes != null && rootNotes!.trim().isNotEmpty)
      'rootNotes': rootNotes,
  });

  static FileShelfState fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return empty;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return empty;
      final rawFolders = decoded['folders'];
      final rawTodos = decoded['todos'];
      final rawRootNotes = decoded['rootNotes'] as String?;
      return FileShelfState(
        folders: rawFolders is List
            ? rawFolders
                  .whereType<Map>()
                  .map(
                    (e) => ShelfFolder.fromJson(Map<String, Object?>.from(e)),
                  )
                  .where((f) => f.id.isNotEmpty)
                  .toList(growable: false)
            : const <ShelfFolder>[],
        todos: rawTodos is List
            ? rawTodos
                  .whereType<Map>()
                  .map((e) => ShelfTodo.fromJson(Map<String, Object?>.from(e)))
                  .where((t) => t.id.isNotEmpty)
                  .toList(growable: false)
            : const <ShelfTodo>[],
        rootNotes: rawRootNotes != null && rawRootNotes.trim().isNotEmpty
            ? rawRootNotes
            : null,
      );
    } catch (_) {
      return empty;
    }
  }
}
