import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/attachment_store.dart';
import '../../providers/stash_provider.dart';
import '../models/event_axis_models.dart';
import '../models/event_json.dart';
import '../models/event_model.dart';
import '../models/file_shelf_models.dart';
import '../models/item_meta_model.dart';
import '../models/settings_model.dart';
import '../repositories/event_repository.dart';
import 'backup_contributor.dart';
import 'backup_models.dart';
import 'entity_extension_slot.dart';

/// 注册全部内置核心域贡献者（8 大核心域与插件市场走完全相同的 `BackupContributor` 协议）：
/// `core.events` / `core.axis` / `core.shelf` / `core.meta` / `core.stash` /
/// `core.settings` / `core.widget` / `core.extensions`。
void registerCoreBackupContributors({
  required BackupContributorRegistry registry,
  required EventRepository eventRepository,
  required SharedPreferences prefs,
}) {
  registry
    ..registerCore(CoreEventsContributor(eventRepository))
    ..registerCore(CoreAxisContributor(prefs))
    ..registerCore(CoreShelfContributor(prefs))
    ..registerCore(CoreMetaContributor(prefs))
    ..registerCore(CoreStashContributor(prefs))
    ..registerCore(CoreSettingsContributor(prefs))
    ..registerCore(CoreWidgetContributor(prefs))
    ..registerCore(CoreExtensionsContributor(prefs));
}

/// 1. `core.events` — SQLite `Events` 表全量逻辑导出与事务恢复。
class CoreEventsContributor extends BackupContributor {
  CoreEventsContributor(this._repository);

  final EventRepository _repository;

  @override
  String get namespace => 'core.events';

  @override
  String get displayName => '日程事件';

  @override
  bool get isCore => true;

  @override
  Future<BackupContributorExport> exportData(
    BackupOperationContext context,
  ) async {
    final events = await _repository.getAllEvents();
    return BackupContributorExport(
      payload: <String, Object?>{
        'events': events
            .map(
              (e) => <String, Object?>{
                ...EventJsonCodec.eventToJson(e),
                if (e.calendarId != null) 'calendarId': e.calendarId,
              },
            )
            .toList(growable: false),
      },
      itemCount: events.length,
    );
  }

  @override
  Future<BackupContributorImportResult> importData(
    Map<String, Object?> raw,
    RestoreMode mode,
    BackupOperationContext context,
  ) async {
    final rawList = raw['events'];
    final events = <Event>[];
    if (rawList is List) {
      for (final item in rawList) {
        if (item is! Map) continue;
        try {
          final map = item.cast<String, Object?>();
          final base = EventJsonCodec.eventFromJson(map);
          final calId = map['calendarId'] as String?;
          events.add(
            calId != null ? base.copyWith(calendarId: calId) : base,
          );
        } catch (_) {
          // 跳过格式损坏的单条脏记录
        }
      }
    }
    if (mode == RestoreMode.replace) {
      final count = await _repository.replaceAllEvents(events);
      return BackupContributorImportResult(
        importedCount: count,
        skippedCount: events.length - count,
      );
    }
    final merged = await _repository.mergeEvents(events);
    return BackupContributorImportResult(
      importedCount: merged.imported,
      skippedCount: merged.skipped,
    );
  }
}

/// 2. `core.axis` — 完成态、完成时间戳、显式时刻/时长、时段、触发点骨架、统一节点顺序、模板与历史。
class CoreAxisContributor extends BackupContributor {
  CoreAxisContributor(this._prefs);

  static const String axisKey = '${AppSettings.keyPrefix}event_axis_v1';
  static const String historyKey =
      '${AppSettings.keyPrefix}event_axis_template_history_v1';

  final SharedPreferences _prefs;

  @override
  String get namespace => 'core.axis';

  @override
  String get displayName => '节点、完成态与模板库';

  @override
  bool get isCore => true;

  @override
  Future<BackupContributorExport> exportData(
    BackupOperationContext context,
  ) async {
    final state = EventAxisState.fromJsonString(
      _prefs.getString(axisKey),
      templateHistoryRaw: _prefs.getString(historyKey),
    );
    final decoded =
        jsonDecode(state.toJsonString(includeTemplateHistory: true))
            as Map<String, Object?>;
    return BackupContributorExport(
      payload: decoded,
      itemCount:
          state.periodSlots.length +
          state.templates.length +
          state.chainDays.length,
    );
  }

  @override
  Future<BackupContributorImportResult> importData(
    Map<String, Object?> raw,
    RestoreMode mode,
    BackupOperationContext context,
  ) async {
    final incoming = EventAxisState.fromJsonString(jsonEncode(raw));
    final EventAxisState next;
    if (mode == RestoreMode.replace) {
      next = incoming;
    } else {
      final existing = EventAxisState.fromJsonString(
        _prefs.getString(axisKey),
        templateHistoryRaw: _prefs.getString(historyKey),
      );
      next = _mergeAxis(existing, incoming);
    }
    await Future.wait<bool>(<Future<bool>>[
      _prefs.setString(
        axisKey,
        next.toJsonString(includeTemplateHistory: false),
      ),
      _prefs.setString(
        historyKey,
        EventAxisState.encodeTemplateHistory(next.templateHistory),
      ),
    ]);
    return BackupContributorImportResult(
      importedCount:
          incoming.periodSlots.length +
          incoming.templates.length +
          incoming.chainDays.length,
    );
  }

  EventAxisState _mergeAxis(EventAxisState current, EventAxisState incoming) {
    final mergedDone = <String>{...current.doneEventIds, ...incoming.doneEventIds};
    final mergedDoneTs = <String, int>{
      ...incoming.doneEventTimestampsMs,
      ...current.doneEventTimestampsMs,
    };
    final mergedTimed = <String>{
      ...current.explicitTimedEventIds,
      ...incoming.explicitTimedEventIds,
    };
    final mergedDur = <String, int>{
      ...incoming.explicitDurationMinutes,
      ...current.explicitDurationMinutes,
    };

    final periodById = <String, PeriodSlot>{
      for (final p in current.periodSlots) p.id: p,
    };
    for (final p in incoming.periodSlots) {
      periodById.putIfAbsent(p.id, () => p);
    }

    final catById = <String, NodeCategory>{
      for (final c in current.nodeCategories) c.id: c,
    };
    for (final c in incoming.nodeCategories) {
      catById.putIfAbsent(c.id, () => c);
    }

    final eventCats = <String, String>{
      ...incoming.eventCategoryIds,
      ...current.eventCategoryIds,
    };

    final mergedDays = Map<String, ChainDayData>.from(current.chainDays);
    for (final entry in incoming.chainDays.entries) {
      final curDay = mergedDays[entry.key];
      if (curDay == null) {
        mergedDays[entry.key] = entry.value;
      } else {
        final nodeById = <String, TriggerNode>{
          for (final n in curDay.nodes) n.id: n,
        };
        for (final n in entry.value.nodes) {
          final existingNode = nodeById[n.id];
          if (existingNode == null) {
            nodeById[n.id] = n;
          } else {
            final ids = <String>{...existingNode.eventIds, ...n.eventIds};
            nodeById[n.id] = existingNode.copyWith(
              eventIds: ids.toList(growable: false),
            );
          }
        }
        mergedDays[entry.key] = curDay.copyWith(
          nodes: nodeById.values.toList(growable: false),
        );
      }
    }

    final tplById = <String, ChainTemplate>{
      for (final t in current.templates) t.id: t,
    };
    for (final t in incoming.templates) {
      tplById.putIfAbsent(t.id, () => t);
    }

    final histById = <String, TemplateHistoryEntry>{
      for (final h in current.templateHistory) h.id: h,
    };
    for (final h in incoming.templateHistory) {
      histById.putIfAbsent(h.id, () => h);
    }

    final mergedOrder = <String>[...current.unifiedNodeOrder];
    for (final k in incoming.unifiedNodeOrder) {
      if (!mergedOrder.contains(k)) mergedOrder.add(k);
    }

    return current.copyWith(
      doneEventIds: mergedDone,
      doneEventTimestampsMs: mergedDoneTs,
      explicitTimedEventIds: mergedTimed,
      explicitDurationMinutes: mergedDur,
      periodSlots: periodById.values.toList(growable: false),
      nodeCategories: catById.values.toList(growable: false),
      eventCategoryIds: eventCats,
      chainDays: mergedDays,
      templates: tplById.values.toList(growable: false),
      templateHistory: histById.values
          .take(EventAxisState.maxTemplateHistory)
          .toList(growable: false),
      unifiedNodeOrder: mergedOrder,
      collapsedPeriodSlotIds: <String>{
        ...current.collapsedPeriodSlotIds,
        ...incoming.collapsedPeriodSlotIds,
      },
      usedNodeTitles: EventAxisState.normalizeUsedNodeTitles(<String>[
        ...current.usedNodeTitles,
        ...incoming.usedNodeTitles,
      ]),
    );
  }
}

/// 3. `core.shelf` — 文件栏多层级文件夹与待办（含今日挑战归属与关联事件）。
class CoreShelfContributor extends BackupContributor {
  CoreShelfContributor(this._prefs);

  static const String shelfKey = '${AppSettings.keyPrefix}file_shelf_v1';

  final SharedPreferences _prefs;

  @override
  String get namespace => 'core.shelf';

  @override
  String get displayName => '文件栏与待办';

  @override
  bool get isCore => true;

  @override
  Future<BackupContributorExport> exportData(
    BackupOperationContext context,
  ) async {
    final state = FileShelfState.fromJsonString(_prefs.getString(shelfKey));
    return BackupContributorExport(
      payload: <String, Object?>{
        'folders': state.folders.map((f) => f.toJson()).toList(growable: false),
        'todos': state.todos.map((t) => t.toJson()).toList(growable: false),
        if (state.rootNotes != null && state.rootNotes!.trim().isNotEmpty)
          'rootNotes': state.rootNotes,
      },
      itemCount: state.todos.length,
    );
  }

  @override
  Future<BackupContributorImportResult> importData(
    Map<String, Object?> raw,
    RestoreMode mode,
    BackupOperationContext context,
  ) async {
    final incoming = FileShelfState.fromJsonString(jsonEncode(raw));
    if (mode == RestoreMode.replace) {
      final sanitized = _sanitizeParentReferences(incoming);
      await _prefs.setString(shelfKey, sanitized.toJsonString());
      return BackupContributorImportResult(
        importedCount: sanitized.folders.length + sanitized.todos.length,
      );
    }

    final current = FileShelfState.fromJsonString(_prefs.getString(shelfKey));
    final folderMap = <String, ShelfFolder>{
      for (final f in current.folders) f.id: f,
    };
    var imported = 0;
    var skipped = 0;
    for (final f in incoming.folders) {
      if (folderMap.containsKey(f.id)) {
        skipped++;
      } else {
        folderMap[f.id] = f;
        imported++;
      }
    }
    final todoMap = <String, ShelfTodo>{
      for (final t in current.todos) t.id: t,
    };
    for (final t in incoming.todos) {
      if (todoMap.containsKey(t.id)) {
        skipped++;
      } else {
        todoMap[t.id] = t;
        imported++;
      }
    }
    final sanitized = _sanitizeParentReferences(
      FileShelfState(
        folders: folderMap.values.toList(growable: false),
        todos: todoMap.values.toList(growable: false),
        rootNotes: (current.rootNotes?.trim().isNotEmpty ?? false)
            ? current.rootNotes
            : incoming.rootNotes,
      ),
    );
    await _prefs.setString(shelfKey, sanitized.toJsonString());
    return BackupContributorImportResult(
      importedCount: imported,
      skippedCount: skipped,
    );
  }

  /// 校验文件夹父子引用完整性，防止悬空 parentId 或循环父子关系。
  FileShelfState _sanitizeParentReferences(FileShelfState state) {
    final validFolderIds = state.folders.map((f) => f.id).toSet();
    final safeFolders = state.folders
        .map((f) {
          if (f.parentId == null) return f;
          if (f.parentId == f.id || !validFolderIds.contains(f.parentId)) {
            return f.copyWith(clearParentId: true);
          }
          return f;
        })
        .toList(growable: false);
    final safeTodos = state.todos
        .map((t) {
          if (t.folderId != null && !validFolderIds.contains(t.folderId)) {
            return t.copyWith(clearFolderId: true);
          }
          return t;
        })
        .toList(growable: false);
    return FileShelfState(
      folders: safeFolders,
      todos: safeTodos,
      rootNotes: state.rootNotes,
    );
  }
}

/// 4. `core.meta` — 事项 16 项扩展元数据，导出时自动将本地图片收编并重写为 `asset://<sha256>.<ext>`。
class CoreMetaContributor extends BackupContributor {
  CoreMetaContributor(this._prefs);

  static const String metaKey = '${AppSettings.keyPrefix}item_meta_v1';

  final SharedPreferences _prefs;

  @override
  String get namespace => 'core.meta';

  @override
  String get displayName => '扩展属性、标签与图片引用';

  @override
  bool get isCore => true;

  @override
  Future<BackupContributorExport> exportData(
    BackupOperationContext context,
  ) async {
    final state = ItemMetaState.fromJsonString(_prefs.getString(metaKey));
    final exportedByRef = <String, Object?>{};
    final referencedAssets = <String>{};
    var migratedAnyLocalPath = false;
    final migratedByRef = <String, ItemMeta>{};

    for (final entry in state.byRef.entries) {
      final meta = entry.value;
      if (meta.isEmpty) continue;
      if (meta.imagePaths.isEmpty) {
        exportedByRef[entry.key] = meta.toJson();
        migratedByRef[entry.key] = meta;
        continue;
      }

      final portablePaths = <String>[];
      final localPersistentPaths = <String>[];
      for (final rawPath in meta.imagePaths) {
        final ingested = await context.attachmentStore.ingestLocalFile(rawPath);
        if (ingested != null) {
          referencedAssets.add(ingested.assetId);
          portablePaths.add('${AttachmentStore.assetScheme}${ingested.assetId}');
          localPersistentPaths.add(ingested.file.path);
          if (ingested.file.path != rawPath) {
            migratedAnyLocalPath = true;
          }
        } else {
          // 文件已不存在时仍保留引用文字，避免静默丢失用户记录
          portablePaths.add(rawPath);
          localPersistentPaths.add(rawPath);
        }
      }

      final portableMeta = meta.copyWith(imagePaths: portablePaths);
      exportedByRef[entry.key] = portableMeta.toJson();
      migratedByRef[entry.key] = meta.copyWith(
        imagePaths: localPersistentPaths,
      );
    }

    // 顺带将旧 cacheDir/picked_images 路径静默回写升级至持久目录路径
    if (migratedAnyLocalPath) {
      final upgraded = state.copyWith(
        byRef: Map<String, ItemMeta>.unmodifiable(migratedByRef),
      );
      await _prefs.setString(metaKey, upgraded.toJsonString());
    }

    return BackupContributorExport(
      payload: <String, Object?>{
        'byRef': exportedByRef,
        if (state.tagHistory.isNotEmpty) 'tagHistory': state.tagHistory,
      },
      referencedAssetIds: referencedAssets.toList(growable: false),
      itemCount: exportedByRef.length,
    );
  }

  @override
  Future<BackupContributorImportResult> importData(
    Map<String, Object?> raw,
    RestoreMode mode,
    BackupOperationContext context,
  ) async {
    final incomingRaw = ItemMetaState.fromJsonString(jsonEncode(raw));
    final resolvedByRef = <String, ItemMeta>{};
    for (final entry in incomingRaw.byRef.entries) {
      final meta = entry.value;
      if (meta.imagePaths.isEmpty) {
        resolvedByRef[entry.key] = meta;
        continue;
      }
      final localPaths = <String>[];
      for (final p in meta.imagePaths) {
        localPaths.add(await context.attachmentStore.toLocalDisplayPath(p));
      }
      resolvedByRef[entry.key] = meta.copyWith(
        imagePaths: List<String>.unmodifiable(localPaths),
      );
    }

    if (mode == RestoreMode.replace) {
      final next = ItemMetaState(
        byRef: Map<String, ItemMeta>.unmodifiable(resolvedByRef),
        tagHistory: incomingRaw.tagHistory,
      );
      await _prefs.setString(metaKey, next.toJsonString());
      return BackupContributorImportResult(
        importedCount: resolvedByRef.length,
      );
    }

    final current = ItemMetaState.fromJsonString(_prefs.getString(metaKey));
    final mergedByRef = Map<String, ItemMeta>.from(current.byRef);
    var imported = 0;
    var skipped = 0;
    for (final entry in resolvedByRef.entries) {
      if (mergedByRef.containsKey(entry.key)) {
        skipped++;
      } else {
        mergedByRef[entry.key] = entry.value;
        imported++;
      }
    }
    final mergedHistory = <String>[
      ...current.tagHistory,
      ...incomingRaw.tagHistory.where((t) => !current.tagHistory.contains(t)),
    ].take(ItemMetaState.maxTagHistory).toList(growable: false);
    final next = ItemMetaState(
      byRef: Map<String, ItemMeta>.unmodifiable(mergedByRef),
      tagHistory: mergedHistory,
    );
    await _prefs.setString(metaKey, next.toJsonString());
    return BackupContributorImportResult(
      importedCount: imported,
      skippedCount: skipped,
    );
  }

  @override
  Future<Set<String>> listReferencedAttachments(
    BackupOperationContext context,
  ) async {
    final state = ItemMetaState.fromJsonString(_prefs.getString(metaKey));
    final ids = <String>{};
    for (final meta in state.byRef.values) {
      for (final p in meta.imagePaths) {
        final id = context.attachmentStore.tryExtractAssetId(p);
        if (id != null) ids.add(id);
      }
    }
    return ids;
  }
}

/// 5. `core.stash` — 悬浮暂存面板条目（含清单日程暂存与文件栏待办暂存）。
class CoreStashContributor extends BackupContributor {
  CoreStashContributor(this._prefs);

  static const String stashKey = '${AppSettings.keyPrefix}stashed_events_v1';
  static const String shelfStashKey = ShelfStashNotifier.prefKey;

  final SharedPreferences _prefs;

  @override
  String get namespace => 'core.stash';

  @override
  String get displayName => '悬浮暂存面板';

  @override
  bool get isCore => true;

  List<StashedEvent> _load() {
    final raw = _prefs.getString(stashKey);
    if (raw == null || raw.isEmpty) return const <StashedEvent>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <StashedEvent>[];
      return decoded
          .map(StashedEvent.fromJson)
          .whereType<StashedEvent>()
          .toList(growable: false);
    } catch (_) {
      return const <StashedEvent>[];
    }
  }

  List<StashedShelfTodo> _loadShelf() {
    final raw = _prefs.getString(shelfStashKey);
    if (raw == null || raw.isEmpty) return const <StashedShelfTodo>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <StashedShelfTodo>[];
      return decoded
          .map(StashedShelfTodo.fromJson)
          .whereType<StashedShelfTodo>()
          .toList(growable: false);
    } catch (_) {
      return const <StashedShelfTodo>[];
    }
  }

  @override
  Future<BackupContributorExport> exportData(
    BackupOperationContext context,
  ) async {
    final items = _load();
    final shelfItems = _loadShelf();
    return BackupContributorExport(
      payload: <String, Object?>{
        'items': items.map((e) => e.toJson()).toList(growable: false),
        if (shelfItems.isNotEmpty)
          'shelfItems': shelfItems
              .map((e) => e.toJson())
              .toList(growable: false),
      },
      itemCount: items.length + shelfItems.length,
    );
  }

  @override
  Future<BackupContributorImportResult> importData(
    Map<String, Object?> raw,
    RestoreMode mode,
    BackupOperationContext context,
  ) async {
    final rawItems = raw['items'];
    final incoming = rawItems is List
        ? rawItems
              .map(StashedEvent.fromJson)
              .whereType<StashedEvent>()
              .toList(growable: false)
        : const <StashedEvent>[];
    final rawShelfItems = raw['shelfItems'];
    final incomingShelf = rawShelfItems is List
        ? rawShelfItems
              .map(StashedShelfTodo.fromJson)
              .whereType<StashedShelfTodo>()
              .toList(growable: false)
        : const <StashedShelfTodo>[];
    if (mode == RestoreMode.replace) {
      await _prefs.setString(
        stashKey,
        jsonEncode(incoming.map((e) => e.toJson()).toList(growable: false)),
      );
      await _prefs.setString(
        shelfStashKey,
        jsonEncode(
          incomingShelf.map((e) => e.toJson()).toList(growable: false),
        ),
      );
      return BackupContributorImportResult(
        importedCount: incoming.length + incomingShelf.length,
      );
    }
    final current = _load();
    final existingIds = current.map((e) => e.event.id).toSet();
    final merged = List<StashedEvent>.from(current);
    var imported = 0;
    var skipped = 0;
    for (final item in incoming) {
      if (existingIds.add(item.event.id)) {
        merged.add(item);
        imported++;
      } else {
        skipped++;
      }
    }
    await _prefs.setString(
      stashKey,
      jsonEncode(merged.map((e) => e.toJson()).toList(growable: false)),
    );

    final currentShelf = _loadShelf();
    final existingShelfIds = currentShelf.map((e) => e.todo.id).toSet();
    final mergedShelf = List<StashedShelfTodo>.from(currentShelf);
    for (final item in incomingShelf) {
      if (existingShelfIds.add(item.todo.id)) {
        mergedShelf.add(item);
        imported++;
      } else {
        skipped++;
      }
    }
    await _prefs.setString(
      shelfStashKey,
      jsonEncode(mergedShelf.map((e) => e.toJson()).toList(growable: false)),
    );
    return BackupContributorImportResult(
      importedCount: imported,
      skippedCount: skipped,
    );
  }
}

/// 6. `core.settings` — 全部 15 项 `AppSettings` + 4 项视图持久态（绝不含网盘密码/Token）。
class CoreSettingsContributor extends BackupContributor {
  CoreSettingsContributor(this._prefs);

  static const String timelineViewModeKey =
      '${AppSettings.keyPrefix}timelineViewMode';
  static const String lastChecklistModeKey =
      '${AppSettings.keyPrefix}lastChecklistMode';
  static const String weekStripVisibleKey =
      '${AppSettings.keyPrefix}weekStripVisible';
  static const String moreCalendarExpandedKey =
      '${AppSettings.keyPrefix}moreCalendarExpanded';

  final SharedPreferences _prefs;

  @override
  String get namespace => 'core.settings';

  @override
  String get displayName => '应用设置与视图偏好';

  @override
  bool get isCore => true;

  @override
  Future<BackupContributorExport> exportData(
    BackupOperationContext context,
  ) async {
    final settings = AppSettings.load(_prefs);
    return BackupContributorExport(
      payload: <String, Object?>{
        'appSettings': settings.toJsonMap(),
        'viewPrefs': <String, Object?>{
          'timelineViewMode': _prefs.getString(timelineViewModeKey) ?? 'timeline',
          'lastChecklistMode':
              _prefs.getString(lastChecklistModeKey) ?? 'period',
          'weekStripVisible': _prefs.getBool(weekStripVisibleKey) ?? true,
          'moreCalendarExpanded':
              _prefs.getBool(moreCalendarExpandedKey) ?? true,
        },
      },
      itemCount: 19,
    );
  }

  @override
  Future<BackupContributorImportResult> importData(
    Map<String, Object?> raw,
    RestoreMode mode,
    BackupOperationContext context,
  ) async {
    // 合并模式下同样保留用户当前设备偏好以免突变；覆盖模式完整还原全部 15 项设置与视图态。
    if (mode == RestoreMode.merge) {
      return const BackupContributorImportResult(
        importedCount: 0,
        skippedCount: 1,
        message: '合并导入保留当前设备偏好设置',
      );
    }
    final settingsRaw = raw['appSettings'];
    if (settingsRaw is Map) {
      final parsed = AppSettings.fromJsonMap(
        settingsRaw.cast<String, Object?>(),
      );
      await parsed.save(_prefs);
    }
    final viewRaw = raw['viewPrefs'];
    if (viewRaw is Map) {
      final map = viewRaw.cast<String, Object?>();
      final ops = <Future<Object?>>[];
      if (map['timelineViewMode'] is String) {
        ops.add(
          _prefs.setString(
            timelineViewModeKey,
            map['timelineViewMode']! as String,
          ),
        );
      }
      if (map['lastChecklistMode'] is String) {
        ops.add(
          _prefs.setString(
            lastChecklistModeKey,
            map['lastChecklistMode']! as String,
          ),
        );
      }
      if (map['weekStripVisible'] is bool) {
        ops.add(
          _prefs.setBool(
            weekStripVisibleKey,
            map['weekStripVisible']! as bool,
          ),
        );
      }
      if (map['moreCalendarExpanded'] is bool) {
        ops.add(
          _prefs.setBool(
            moreCalendarExpandedKey,
            map['moreCalendarExpanded']! as bool,
          ),
        );
      }
      if (ops.isNotEmpty) {
        await Future.wait<Object?>(ops);
      }
    }
    return const BackupContributorImportResult(importedCount: 19);
  }
}

/// 7. `core.widget` — 桌面小组件偏好（`widget.dark` / `widget.titles` / `widget.node`）。
class CoreWidgetContributor extends BackupContributor {
  CoreWidgetContributor(this._prefs);

  static const String darkKey = 'widget.dark';
  static const String titlesKey = 'widget.titles';
  static const String nodeKey = 'widget.node';

  final SharedPreferences _prefs;

  @override
  String get namespace => 'core.widget';

  @override
  String get displayName => '桌面小组件偏好';

  @override
  bool get isCore => true;

  @override
  Future<BackupContributorExport> exportData(
    BackupOperationContext context,
  ) async {
    return BackupContributorExport(
      payload: <String, Object?>{
        'dark': _prefs.getBool(darkKey) ?? false,
        'titles': _prefs.getBool(titlesKey) ?? true,
        if (_prefs.getString(nodeKey) != null) 'node': _prefs.getString(nodeKey),
      },
      itemCount: 3,
    );
  }

  @override
  Future<BackupContributorImportResult> importData(
    Map<String, Object?> raw,
    RestoreMode mode,
    BackupOperationContext context,
  ) async {
    if (mode == RestoreMode.merge) {
      return const BackupContributorImportResult(skippedCount: 1);
    }
    final ops = <Future<Object?>>[];
    if (raw['dark'] is bool) {
      ops.add(_prefs.setBool(darkKey, raw['dark']! as bool));
    }
    if (raw['titles'] is bool) {
      ops.add(_prefs.setBool(titlesKey, raw['titles']! as bool));
    }
    if (raw['node'] is String && (raw['node']! as String).isNotEmpty) {
      ops.add(_prefs.setString(nodeKey, raw['node']! as String));
    } else {
      ops.add(_prefs.remove(nodeKey));
    }
    await Future.wait<Object?>(ops);
    return const BackupContributorImportResult(importedCount: 3);
  }
}

/// 8. `core.extensions` — 核心实体插件扩展槽位（EntityExtensionSlot，未知插件键原样 round-trip 保留）。
class CoreExtensionsContributor extends BackupContributor {
  CoreExtensionsContributor(SharedPreferences prefs)
    : _store = EntityExtensionStore(prefs);

  final EntityExtensionStore _store;

  @override
  String get namespace => 'core.extensions';

  @override
  String get displayName => '实体扩展槽位';

  @override
  bool get isCore => true;

  @override
  Future<BackupContributorExport> exportData(
    BackupOperationContext context,
  ) async {
    final all = _store.loadAll();
    return BackupContributorExport(
      payload: <String, Object?>{'entities': all},
      itemCount: all.length,
    );
  }

  @override
  Future<BackupContributorImportResult> importData(
    Map<String, Object?> raw,
    RestoreMode mode,
    BackupOperationContext context,
  ) async {
    final parsed = EntityExtensionStore.parseExtensionsMap(raw['entities']);
    if (mode == RestoreMode.replace) {
      await _store.saveAll(parsed);
    } else {
      await _store.mergeAll(parsed);
    }
    return BackupContributorImportResult(importedCount: parsed.length);
  }
}
