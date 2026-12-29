import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 事项优先级（三档：不重要 / 重要 / 非常重要）。
enum ItemPriority {
  none('none', '不重要', null),
  medium('medium', '重要', Color(0xFFF59E0B)),
  high('high', '非常重要', Color(0xFFEF4444));

  const ItemPriority(this.storageKey, this.label, this.accentColor);

  final String storageKey;
  final String label;
  final Color? accentColor;

  bool get isImportant => this != ItemPriority.none;

  IconData get flagIcon =>
      this == ItemPriority.none ? Icons.flag_outlined : Icons.flag_rounded;

  static ItemPriority fromStorageKey(String? raw) => switch (raw) {
    'high' => ItemPriority.high,
    'medium' => ItemPriority.medium,
    _ => ItemPriority.none,
  };
}

/// 重复周期规则。
enum RepeatRule {
  none('none', '不重复'),
  daily('daily', '每天'),
  weekdays('weekdays', '工作日'),
  weekly('weekly', '每周'),
  monthly('monthly', '每月'),
  yearly('yearly', '每年');

  const RepeatRule(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static RepeatRule fromStorageKey(String? raw) => values.firstWhere(
    (e) => e.storageKey == raw,
    orElse: () => RepeatRule.none,
  );
}

/// 提醒选项。
enum ReminderOption {
  none('none', '无'),
  atTime('atTime', '准时'),
  before5m('before5m', '提前5分'),
  before15m('before15m', '提前15分'),
  before30m('before30m', '提前30分'),
  before1h('before1h', '提前1小时'),
  before1d('before1d', '提前1天');

  const ReminderOption(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static ReminderOption fromStorageKey(String? raw) => values.firstWhere(
    (e) => e.storageKey == raw,
    orElse: () => ReminderOption.none,
  );
}

/// 链接附件条目。
class ItemLink {
  const ItemLink({required this.url, this.title});

  final String url;
  final String? title;

  String get displayLabel {
    final trimmedTitle = title?.trim() ?? '';
    return trimmedTitle.isNotEmpty ? trimmedTitle : url;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'url': url,
    if (title != null && title!.trim().isNotEmpty) 'title': title!.trim(),
  };

  factory ItemLink.fromJson(Map<String, Object?> json) => ItemLink(
    url: (json['url'] as String? ?? '').trim(),
    title: json['title'] as String?,
  );

  @override
  bool operator ==(Object other) =>
      other is ItemLink && other.url == url && other.title == title;

  @override
  int get hashCode => Object.hash(url, title);
}

/// 跨日程与文件栏待办的统一引用标识：`event:<id>` 或 `todo:<id>`。
class ItemRef {
  const ItemRef._();

  static const eventPrefix = 'event:';
  static const todoPrefix = 'todo:';

  static String forEvent(String id) => '$eventPrefix$id';
  static String forTodo(String id) => '$todoPrefix$id';

  static bool isEvent(String refKey) => refKey.startsWith(eventPrefix);
  static bool isTodo(String refKey) => refKey.startsWith(todoPrefix);

  static String rawIdOf(String refKey) {
    if (isEvent(refKey)) return refKey.substring(eventPrefix.length);
    if (isTodo(refKey)) return refKey.substring(todoPrefix.length);
    return refKey;
  }
}

/// 事项扩展元数据（对应 16 项编辑字段中除基础实体列外的部分）。
/// 通过独立 Store 持久化，保持 Drift `Events` 表 11 列结构零破坏。
class ItemMeta {
  const ItemMeta({
    this.priority = ItemPriority.none,
    this.repeatRule = RepeatRule.none,
    this.reminder = ReminderOption.none,
    this.plannedStart,
    this.dueDate,
    this.tags = const <String>[],
    this.predecessorRefs = const <String>[],
    this.successorRefs = const <String>[],
    this.links = const <ItemLink>[],
    this.imagePaths = const <String>[],
  });

  static const empty = ItemMeta();

  final ItemPriority priority;
  final RepeatRule repeatRule;
  final ReminderOption reminder;
  final DateTime? plannedStart;
  final DateTime? dueDate;
  final List<String> tags;
  final List<String> predecessorRefs;
  final List<String> successorRefs;
  final List<ItemLink> links;
  final List<String> imagePaths;

  bool get isEmpty =>
      priority == ItemPriority.none &&
      repeatRule == RepeatRule.none &&
      reminder == ReminderOption.none &&
      plannedStart == null &&
      dueDate == null &&
      tags.isEmpty &&
      predecessorRefs.isEmpty &&
      successorRefs.isEmpty &&
      links.isEmpty &&
      imagePaths.isEmpty;

  ItemMeta copyWith({
    ItemPriority? priority,
    RepeatRule? repeatRule,
    ReminderOption? reminder,
    DateTime? plannedStart,
    bool clearPlannedStart = false,
    DateTime? dueDate,
    bool clearDueDate = false,
    List<String>? tags,
    List<String>? predecessorRefs,
    List<String>? successorRefs,
    List<ItemLink>? links,
    List<String>? imagePaths,
  }) => ItemMeta(
    priority: priority ?? this.priority,
    repeatRule: repeatRule ?? this.repeatRule,
    reminder: reminder ?? this.reminder,
    plannedStart: clearPlannedStart ? null : (plannedStart ?? this.plannedStart),
    dueDate: clearDueDate ? null : (dueDate ?? this.dueDate),
    tags: tags ?? this.tags,
    predecessorRefs: predecessorRefs ?? this.predecessorRefs,
    successorRefs: successorRefs ?? this.successorRefs,
    links: links ?? this.links,
    imagePaths: imagePaths ?? this.imagePaths,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    if (priority != ItemPriority.none) 'priority': priority.storageKey,
    if (repeatRule != RepeatRule.none) 'repeatRule': repeatRule.storageKey,
    if (reminder != ReminderOption.none) 'reminder': reminder.storageKey,
    if (plannedStart != null) 'plannedStart': plannedStart!.toIso8601String(),
    if (dueDate != null) 'dueDate': dueDate!.toIso8601String(),
    if (tags.isNotEmpty) 'tags': tags,
    if (predecessorRefs.isNotEmpty) 'predecessorRefs': predecessorRefs,
    if (successorRefs.isNotEmpty) 'successorRefs': successorRefs,
    if (links.isNotEmpty)
      'links': links.map((l) => l.toJson()).toList(growable: false),
    if (imagePaths.isNotEmpty) 'imagePaths': imagePaths,
  };

  factory ItemMeta.fromJson(Map<String, Object?> json) {
    final rawTags = json['tags'];
    final rawPreds = json['predecessorRefs'];
    final rawSuccs = json['successorRefs'];
    final rawLinks = json['links'];
    final rawImages = json['imagePaths'];
    return ItemMeta(
      priority: ItemPriority.fromStorageKey(json['priority'] as String?),
      repeatRule: RepeatRule.fromStorageKey(json['repeatRule'] as String?),
      reminder: ReminderOption.fromStorageKey(json['reminder'] as String?),
      plannedStart: DateTime.tryParse((json['plannedStart'] as String?) ?? ''),
      dueDate: DateTime.tryParse((json['dueDate'] as String?) ?? ''),
      tags: rawTags is List
          ? rawTags
                .whereType<String>()
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList(growable: false)
          : const <String>[],
      predecessorRefs: rawPreds is List
          ? rawPreds.whereType<String>().toList(growable: false)
          : const <String>[],
      successorRefs: rawSuccs is List
          ? rawSuccs.whereType<String>().toList(growable: false)
          : const <String>[],
      links: rawLinks is List
          ? rawLinks
                .whereType<Map>()
                .map((m) => ItemLink.fromJson(Map<String, Object?>.from(m)))
                .where((l) => l.url.isNotEmpty)
                .toList(growable: false)
          : const <ItemLink>[],
      imagePaths: rawImages is List
          ? rawImages
                .whereType<String>()
                .where((p) => p.trim().isNotEmpty)
                .toList(growable: false)
          : const <String>[],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ItemMeta &&
      other.priority == priority &&
      other.repeatRule == repeatRule &&
      other.reminder == reminder &&
      other.plannedStart == plannedStart &&
      other.dueDate == dueDate &&
      listEquals(other.tags, tags) &&
      listEquals(other.predecessorRefs, predecessorRefs) &&
      listEquals(other.successorRefs, successorRefs) &&
      listEquals(other.links, links) &&
      listEquals(other.imagePaths, imagePaths);

  @override
  int get hashCode => Object.hash(
    priority,
    repeatRule,
    reminder,
    plannedStart,
    dueDate,
    Object.hashAll(tags),
    Object.hashAll(predecessorRefs),
    Object.hashAll(successorRefs),
    Object.hashAll(links),
    Object.hashAll(imagePaths),
  );
}

/// 全部日程与文件栏待办的扩展元数据聚合状态。
class ItemMetaState {
  const ItemMetaState({
    this.byRef = const <String, ItemMeta>{},
    this.tagHistory = const <String>[],
  });

  static const empty = ItemMetaState();
  static final Expando<List<String>> _allTagsCache = Expando<List<String>>(
    'itemMetaAllTags',
  );

  /// 持久化历史标签上限，避免无限制膨胀。
  static const int maxTagHistory = 50;

  final Map<String, ItemMeta> byRef;

  /// 按最近使用倒序记录的历史标签列表（最近使用排在最前）。
  final List<String> tagHistory;

  ItemMeta metaFor(String refKey) => byRef[refKey] ?? ItemMeta.empty;

  /// 汇总全局已出现过的标签集合（惰性缓存，避免每次 build 全库遍历 `byRef.values`）。
  List<String> get allTags {
    final cached = _allTagsCache[this];
    if (cached != null) return cached;
    final ordered = <String>{...tagHistory};
    for (final meta in byRef.values) {
      ordered.addAll(meta.tags);
    }
    final result = List<String>.unmodifiable(ordered);
    _allTagsCache[this] = result;
    return result;
  }

  ItemMetaState copyWith({
    Map<String, ItemMeta>? byRef,
    List<String>? tagHistory,
  }) => ItemMetaState(
    byRef: byRef ?? this.byRef,
    tagHistory: tagHistory ?? this.tagHistory,
  );

  String toJsonString() => jsonEncode(<String, Object?>{
    'byRef': <String, Object?>{
      for (final entry in byRef.entries)
        if (!entry.value.isEmpty) entry.key: entry.value.toJson(),
    },
    if (tagHistory.isNotEmpty) 'tagHistory': tagHistory,
  });

  static ItemMetaState fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return empty;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return empty;
      final rawByRef = decoded['byRef'];
      final parsed = <String, ItemMeta>{};
      if (rawByRef is Map) {
        for (final entry in rawByRef.entries) {
          final key = entry.key;
          final val = entry.value;
          if (key is String && val is Map) {
            final meta = ItemMeta.fromJson(Map<String, Object?>.from(val));
            if (!meta.isEmpty) parsed[key] = meta;
          }
        }
      }
      final rawHistory = decoded['tagHistory'];
      final historySeen = <String>{};
      final parsedHistory = <String>[];
      if (rawHistory is List) {
        for (final item in rawHistory) {
          if (item is! String) continue;
          final trimmed = item.trim();
          if (trimmed.isNotEmpty && historySeen.add(trimmed)) {
            parsedHistory.add(trimmed);
            if (parsedHistory.length >= maxTagHistory) break;
          }
        }
      }
      return ItemMetaState(
        byRef: Map<String, ItemMeta>.unmodifiable(parsed),
        tagHistory: List<String>.unmodifiable(parsedHistory),
      );
    } catch (_) {
      return empty;
    }
  }
}
