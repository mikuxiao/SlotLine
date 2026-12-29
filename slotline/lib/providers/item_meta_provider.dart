import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/coalesced_prefs_writer.dart';
import '../data/models/item_meta_model.dart';
import '../data/models/settings_model.dart';
import 'providers.dart';

/// 事项 16 项扩展元数据管理器：持久化至 SharedPreferences（合批防抖落盘），并维护前置/后续双向关联。
class ItemMetaNotifier extends Notifier<ItemMetaState> {
  static const _prefKey = '${AppSettings.keyPrefix}item_meta_v1';

  CoalescedPrefsWriter? _writer;

  @override
  ItemMetaState build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final writer = CoalescedPrefsWriter();
    _writer = writer;
    ref.onDispose(() {
      writer.dispose();
      if (identical(_writer, writer)) _writer = null;
    });
    return ItemMetaState.fromJsonString(prefs.getString(_prefKey));
  }

  void _save(ItemMetaState next) {
    state = next;
    final prefs = ref.read(sharedPreferencesProvider);
    final writer = _writer;
    if (writer != null) {
      writer.schedule(prefs, _prefKey, () => next.toJsonString());
    } else {
      prefs.setString(_prefKey, next.toJsonString());
    }
  }

  ItemMeta metaFor(String refKey) => state.metaFor(refKey);

  /// 保存指定条目的元数据，并自动双向同步「前置 / 后续」引用关系。
  void saveMeta(String refKey, ItemMeta meta) {
    final cleanTags = _dedupeStrings(meta.tags);
    final cleanPreds = _dedupeRefs(meta.predecessorRefs, exclude: refKey);
    final cleanSuccs = _dedupeRefs(
      meta.successorRefs,
      exclude: refKey,
    ).where((r) => !cleanPreds.contains(r)).toList(growable: false);

    final normalized = meta.copyWith(
      tags: cleanTags,
      predecessorRefs: cleanPreds,
      successorRefs: cleanSuccs,
    );

    final previous = state.metaFor(refKey);
    final nextMap = Map<String, ItemMeta>.from(state.byRef);
    _putOrRemove(nextMap, refKey, normalized);

    // 1. 同步前置变更：A 的前置包含 B => B 的后续必须包含 A；移出则反向移出
    for (final removedPred in previous.predecessorRefs) {
      if (!cleanPreds.contains(removedPred)) {
        final targetMeta = nextMap[removedPred] ?? ItemMeta.empty;
        final nextSucc = targetMeta.successorRefs
            .where((r) => r != refKey)
            .toList(growable: false);
        _putOrRemove(
          nextMap,
          removedPred,
          targetMeta.copyWith(successorRefs: nextSucc),
        );
      }
    }
    for (final addedPred in cleanPreds) {
      final targetMeta = nextMap[addedPred] ?? ItemMeta.empty;
      if (!targetMeta.successorRefs.contains(refKey)) {
        _putOrRemove(
          nextMap,
          addedPred,
          targetMeta.copyWith(
            successorRefs: <String>[...targetMeta.successorRefs, refKey],
          ),
        );
      }
    }

    // 2. 同步后续变更：A 的后续包含 B => B 的前置必须包含 A；移出则反向移出
    for (final removedSucc in previous.successorRefs) {
      if (!cleanSuccs.contains(removedSucc)) {
        final targetMeta = nextMap[removedSucc] ?? ItemMeta.empty;
        final nextPred = targetMeta.predecessorRefs
            .where((r) => r != refKey)
            .toList(growable: false);
        _putOrRemove(
          nextMap,
          removedSucc,
          targetMeta.copyWith(predecessorRefs: nextPred),
        );
      }
    }
    for (final addedSucc in cleanSuccs) {
      final targetMeta = nextMap[addedSucc] ?? ItemMeta.empty;
      if (!targetMeta.predecessorRefs.contains(refKey)) {
        _putOrRemove(
          nextMap,
          addedSucc,
          targetMeta.copyWith(
            predecessorRefs: <String>[...targetMeta.predecessorRefs, refKey],
          ),
        );
      }
    }

    final newlyAddedTags = cleanTags
        .where((t) => !previous.tags.contains(t))
        .toList(growable: false);
    final nextHistory = _mergeTagHistory(
      existing: state.tagHistory,
      prioritized: newlyAddedTags,
      fallback: cleanTags,
    );

    _save(
      ItemMetaState(
        byRef: Map<String, ItemMeta>.unmodifiable(nextMap),
        tagHistory: nextHistory,
      ),
    );
  }

  /// 复制属性至新创建的副本（克隆优先级/重复/提醒/起止/标签/链接/图片，不克隆前后置以免造成意外环依赖）。
  void duplicateMeta(String fromRefKey, String toRefKey) {
    final source = state.metaFor(fromRefKey);
    final cloned = source.copyWith(
      predecessorRefs: const <String>[],
      successorRefs: const <String>[],
    );
    if (cloned.isEmpty) return;
    final nextMap = Map<String, ItemMeta>.from(state.byRef);
    _putOrRemove(nextMap, toRefKey, cloned);
    _save(
      state.copyWith(byRef: Map<String, ItemMeta>.unmodifiable(nextMap)),
    );
  }

  /// 批量设置优先级（合并为单次持久化），返回修改前快照供撤销使用。
  ItemMetaState batchSetPriority(
    Iterable<String> refKeys,
    ItemPriority priority,
  ) {
    final snapshot = state;
    final targets = refKeys
        .map((k) => k.trim())
        .where((k) => k.isNotEmpty)
        .toSet();
    if (targets.isEmpty) return snapshot;

    final nextMap = Map<String, ItemMeta>.from(state.byRef);
    var changed = false;
    for (final refKey in targets) {
      final prev = nextMap[refKey] ?? ItemMeta.empty;
      if (prev.priority == priority) continue;
      _putOrRemove(nextMap, refKey, prev.copyWith(priority: priority));
      changed = true;
    }
    if (!changed) return snapshot;
    _save(
      state.copyWith(byRef: Map<String, ItemMeta>.unmodifiable(nextMap)),
    );
    return snapshot;
  }

  /// 批量删除多个条目元数据并清理双向引用（合并为单次持久化），返回删除前快照。
  ItemMetaState deleteMetas(Iterable<String> refKeys) {
    final snapshot = state;
    final doomed = refKeys
        .map((k) => k.trim())
        .where((k) => k.isNotEmpty)
        .toSet();
    if (doomed.isEmpty) return snapshot;

    final nextMap = <String, ItemMeta>{};
    for (final entry in state.byRef.entries) {
      if (doomed.contains(entry.key)) continue;
      final cleaned = entry.value.copyWith(
        predecessorRefs: entry.value.predecessorRefs
            .where((r) => !doomed.contains(r))
            .toList(growable: false),
        successorRefs: entry.value.successorRefs
            .where((r) => !doomed.contains(r))
            .toList(growable: false),
      );
      if (!cleaned.isEmpty) {
        nextMap[entry.key] = cleaned;
      }
    }
    _save(
      state.copyWith(byRef: Map<String, ItemMeta>.unmodifiable(nextMap)),
    );
    return snapshot;
  }

  /// 删除指定条目元数据并清理全部双向引用，返回删除前快照供撤销使用。
  ItemMetaState deleteMeta(String refKey) {
    final snapshot = state;
    final nextMap = <String, ItemMeta>{};
    for (final entry in state.byRef.entries) {
      if (entry.key == refKey) continue;
      final cleaned = entry.value.copyWith(
        predecessorRefs: entry.value.predecessorRefs
            .where((r) => r != refKey)
            .toList(growable: false),
        successorRefs: entry.value.successorRefs
            .where((r) => r != refKey)
            .toList(growable: false),
      );
      if (!cleaned.isEmpty) {
        nextMap[entry.key] = cleaned;
      }
    }
    _save(
      state.copyWith(byRef: Map<String, ItemMeta>.unmodifiable(nextMap)),
    );
    return snapshot;
  }

  void restoreSnapshot(ItemMetaState snapshot) {
    _save(snapshot);
  }

  static void _putOrRemove(
    Map<String, ItemMeta> map,
    String key,
    ItemMeta value,
  ) {
    if (value.isEmpty) {
      map.remove(key);
    } else {
      map[key] = value;
    }
  }

  static List<String> _mergeTagHistory({
    required List<String> existing,
    required List<String> prioritized,
    required List<String> fallback,
  }) {
    final seen = <String>{};
    final out = <String>[];
    void appendAll(Iterable<String> source) {
      for (final raw in source) {
        final trimmed = raw.trim();
        if (trimmed.isNotEmpty && seen.add(trimmed)) {
          out.add(trimmed);
          if (out.length >= ItemMetaState.maxTagHistory) return;
        }
      }
    }

    appendAll(prioritized);
    if (out.length < ItemMetaState.maxTagHistory) appendAll(existing);
    if (out.length < ItemMetaState.maxTagHistory) appendAll(fallback);
    return List<String>.unmodifiable(out);
  }

  static List<String> _dedupeStrings(List<String> input) {
    final seen = <String>{};
    final out = <String>[];
    for (final item in input) {
      final trimmed = item.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        out.add(trimmed);
      }
    }
    return List<String>.unmodifiable(out);
  }

  static List<String> _dedupeRefs(List<String> input, {required String exclude}) {
    final seen = <String>{};
    final out = <String>[];
    for (final item in input) {
      final trimmed = item.trim();
      if (trimmed.isNotEmpty && trimmed != exclude && seen.add(trimmed)) {
        out.add(trimmed);
      }
    }
    return List<String>.unmodifiable(out);
  }
}

final itemMetaProvider = NotifierProvider<ItemMetaNotifier, ItemMetaState>(
  ItemMetaNotifier.new,
);
