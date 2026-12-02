import 'dart:convert';

import '../../core/constants/colors.dart';

/// 文件栏中的结构容器（文件夹）：只作结构骨架与自下而上递归进度展示，不支持手动勾选。
class ShelfFolder {
  const ShelfFolder({
    required this.id,
    this.parentId,
    required this.name,
    this.colorArgb = 0xFF4A90D9,
    this.sortOrder = 0,
    required this.createdAt,
  });

  final String id;
  final String? parentId;
  final String name;
  final int colorArgb;
  final int sortOrder;
  final DateTime createdAt;

  ShelfFolder copyWith({
    String? id,
    String? parentId,
    bool clearParentId = false,
    String? name,
    int? colorArgb,
    int? sortOrder,
    DateTime? createdAt,
  }) => ShelfFolder(
    id: id ?? this.id,
    parentId: clearParentId ? null : (parentId ?? this.parentId),
    name: name ?? this.name,
    colorArgb: colorArgb ?? this.colorArgb,
    sortOrder: sortOrder ?? this.sortOrder,
    createdAt: createdAt ?? this.createdAt,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'parentId': parentId,
    'name': name,
    'colorArgb': colorArgb,
    'sortOrder': sortOrder,
    'createdAt': createdAt.toIso8601String(),
  };

  factory ShelfFolder.fromJson(Map<String, Object?> json) => ShelfFolder(
    id: (json['id'] as String?) ?? '',
    parentId: json['parentId'] as String?,
    name: (json['name'] as String?) ?? '',
    colorArgb:
        (json['colorArgb'] as num?)?.toInt() ?? AppColors.eventPaletteArgb[0],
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
    sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
    createdAt:
        DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
  );
}

/// 跨天独立的「文件栏」聚合状态与树形结构查询工具。
class FileShelfState {
  const FileShelfState({
    this.folders = const <ShelfFolder>[],
    this.todos = const <ShelfTodo>[],
  });

  static const empty = FileShelfState();

  final List<ShelfFolder> folders;
  final List<ShelfTodo> todos;

  FileShelfState copyWith({
    List<ShelfFolder>? folders,
    List<ShelfTodo>? todos,
  }) => FileShelfState(
    folders: folders ?? this.folders,
    todos: todos ?? this.todos,
  );

  ShelfFolder? folderById(String? id) {
    if (id == null) return null;
    for (final f in folders) {
      if (f.id == id) return f;
    }
    return null;
  }

  List<ShelfFolder> childFoldersOf(String? parentId) {
    final list = folders.where((f) => f.parentId == parentId).toList()
      ..sort((a, b) {
        final cmp = a.sortOrder.compareTo(b.sortOrder);
        return cmp != 0 ? cmp : a.createdAt.compareTo(b.createdAt);
      });
    return List<ShelfFolder>.unmodifiable(list);
  }

  List<ShelfTodo> directTodosOf(String? folderId) {
    final list = todos.where((t) => t.folderId == folderId).toList()
      ..sort((a, b) {
        final cmp = a.sortOrder.compareTo(b.sortOrder);
        return cmp != 0 ? cmp : a.createdAt.compareTo(b.createdAt);
      });
    return List<ShelfTodo>.unmodifiable(list);
  }

  List<ShelfFolder> breadcrumbPath(String? folderId) {
    if (folderId == null) return const <ShelfFolder>[];
    final path = <ShelfFolder>[];
    final visited = <String>{};
    String? cursor = folderId;
    while (cursor != null && visited.add(cursor)) {
      final f = folderById(cursor);
      if (f == null) break;
      path.add(f);
      cursor = f.parentId;
    }
    return List<ShelfFolder>.unmodifiable(path.reversed);
  }

  /// 收集以 [rootFolderId] 为根的子树全部文件夹 ID（带防环保护）。
  Set<String> subtreeFolderIds(String rootFolderId) {
    final result = <String>{};
    final queue = <String>[rootFolderId];
    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      if (!result.add(current)) continue;
      for (final f in folders) {
        if (f.parentId == current && !result.contains(f.id)) {
          queue.add(f.id);
        }
      }
    }
    return result;
  }

  /// 判断 [candidateId] 是否为 [ancestorId] 的后代（包含自身返回 false，仅后代返回 true）。
  bool isDescendantOf(String candidateId, String ancestorId) {
    if (candidateId == ancestorId) return false;
    final visited = <String>{};
    String? cursor = candidateId;
    while (cursor != null && visited.add(cursor)) {
      final f = folderById(cursor);
      if (f == null) break;
      if (f.parentId == ancestorId) return true;
      cursor = f.parentId;
    }
    return false;
  }

  /// 自下而上递归统计 [folderId] 及其所有嵌套子文件夹内的待办完成进度。
  ({int done, int total}) recursiveProgressOf(String folderId) {
    final ids = subtreeFolderIds(folderId);
    var done = 0;
    var total = 0;
    for (final t in todos) {
      if (t.folderId != null && ids.contains(t.folderId)) {
        total++;
        if (t.done) done++;
      }
    }
    return (done: done, total: total);
  }

  /// 仅当文件夹（含子级）存在待办且全部完成时，母级文件夹才自动标为完成。
  bool isFolderCompleted(String folderId) {
    final p = recursiveProgressOf(folderId);
    return p.total > 0 && p.done == p.total;
  }

  ({int done, int total}) get overallProgress {
    var done = 0;
    for (final t in todos) {
      if (t.done) done++;
    }
    return (done: done, total: todos.length);
  }

  String toJsonString() => jsonEncode(<String, Object?>{
    'folders': folders.map((f) => f.toJson()).toList(growable: false),
    'todos': todos.map((t) => t.toJson()).toList(growable: false),
  });

  static FileShelfState fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return empty;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return empty;
      final rawFolders = decoded['folders'];
      final rawTodos = decoded['todos'];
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
      );
    } catch (_) {
      return empty;
    }
  }
}
