import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/constants/app_constants.dart';
import '../core/constants/colors.dart';
import '../core/utils/coalesced_prefs_writer.dart';
import '../data/models/event_axis_models.dart';
import '../data/models/event_model.dart';
import '../data/models/settings_model.dart';
import 'providers.dart';
import 'settings_provider.dart';

/// 当前主视图模式（刻度轴 / 统一清单），持久化至 SharedPreferences。
class TimelineViewModeNotifier extends Notifier<TimelineViewMode> {
  static const _prefKey = '${AppSettings.keyPrefix}timelineViewMode';

  static TimelineViewMode _normalize(TimelineViewMode mode) =>
      mode.isChecklist ? TimelineViewMode.period : TimelineViewMode.timeline;

  @override
  TimelineViewMode build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return _normalize(
      TimelineViewMode.fromStorageKey(prefs.getString(_prefKey)),
    );
  }

  Future<void> setMode(TimelineViewMode mode) async {
    final normalized = _normalize(mode);
    if (normalized.isChecklist) {
      await ref.read(lastChecklistModeProvider.notifier).setMode(normalized);
    }
    if (state == normalized) return;
    state = normalized;
    await ref
        .read(sharedPreferencesProvider)
        .setString(_prefKey, normalized.storageKey);
  }
}

final timelineViewModeProvider =
    NotifierProvider<TimelineViewModeNotifier, TimelineViewMode>(
      TimelineViewModeNotifier.new,
    );

/// 记住「日程清单」模式，统一收敛为 [TimelineViewMode.period]。
class LastChecklistModeNotifier extends Notifier<TimelineViewMode> {
  static const _prefKey = '${AppSettings.keyPrefix}lastChecklistMode';

  @override
  TimelineViewMode build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final parsed = TimelineViewMode.fromStorageKey(prefs.getString(_prefKey));
    return parsed.isChecklist
        ? TimelineViewMode.period
        : TimelineViewMode.period;
  }

  Future<void> setMode(TimelineViewMode mode) async {
    const normalized = TimelineViewMode.period;
    if (state == normalized) return;
    state = normalized;
    await ref
        .read(sharedPreferencesProvider)
        .setString(_prefKey, normalized.storageKey);
  }
}

final lastChecklistModeProvider =
    NotifierProvider<LastChecklistModeNotifier, TimelineViewMode>(
      LastChecklistModeNotifier.new,
    );

/// 从清单视图跳转回刻度轴时的待定位分钟数（消费后置 null）。
final pendingTimelineJumpMinuteProvider = StateProvider<int?>((ref) => null);

/// 顶部周条显隐控制（可在「更多」面板切换），默认显示以保证既有交互完整。
class WeekStripVisibleNotifier extends Notifier<bool> {
  static const _prefKey = '${AppSettings.keyPrefix}weekStripVisible';

  @override
  bool build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return prefs.getBool(_prefKey) ?? true;
  }

  Future<void> setVisible(bool visible) async {
    if (state == visible) return;
    state = visible;
    await ref.read(sharedPreferencesProvider).setBool(_prefKey, visible);
  }
}

final weekStripVisibleProvider =
    NotifierProvider<WeekStripVisibleNotifier, bool>(
      WeekStripVisibleNotifier.new,
    );

/// 时段/行为链内联输入栏激活状态，避免与右下角悬浮入口重叠遮挡。
final axisInlineEditingProvider = StateProvider<bool>((ref) => false);

/// 时间轴/清单顶部多选激活态（供顶栏多选按钮局部高亮）。
final timelineBatchModeActiveProvider = StateProvider<bool>((ref) => false);

/// 时间轴顶栏多选按钮点击信号（递增触发清单视图进入/退出多选）。
final timelineBatchToggleSignalProvider = StateProvider<int>((ref) => 0);

/// 从刻度轴点击顶栏多选时自动切到清单并开启多选的一次性请求标记。
final pendingTimelineEnterBatchProvider = StateProvider<bool>((ref) => false);

/// 当前激活的节点分类 ID：`null` 代表「全部日程」，[NodeCategory.uncategorizedId] 代表「未归类」。
final activeNodeCategoryProvider = StateProvider<String?>((ref) => null);

/// 当前在「清单」统一节点流聚焦的节点 key（`'p:<slotId>'` 或 `'t:<nodeId>'`）；`null` 代表展示全部节点。
final activeUnifiedNodeKeyProvider = StateProvider<String?>((ref) => null);

/// 当前在「时段」视图聚焦的时段 ID：`null` 代表展示全部时段（兼容保留）。
final activePeriodSlotIdProvider = StateProvider<String?>((ref) => null);

/// 当前在「行为链」视图聚焦的触发点节点 ID：`null` 代表全部触发点（兼容保留）。
final activeChainNodeIdProvider = StateProvider<String?>((ref) => null);

/// 「更多」面板内迷你日历展开/收起态。
class MoreCalendarExpandedNotifier extends Notifier<bool> {
  static const _prefKey = '${AppSettings.keyPrefix}moreCalendarExpanded';

  @override
  bool build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return prefs.getBool(_prefKey) ?? true;
  }

  Future<void> setExpanded(bool expanded) async {
    if (state == expanded) return;
    state = expanded;
    await ref.read(sharedPreferencesProvider).setBool(_prefKey, expanded);
  }
}

final moreCalendarExpandedProvider =
    NotifierProvider<MoreCalendarExpandedNotifier, bool>(
      MoreCalendarExpandedNotifier.new,
    );

/// 事件轴扩展状态（完成态、跨日触发点骨架、模板库）唯一管理入口。
class EventAxisNotifier extends Notifier<EventAxisState> {
  static const _prefKey = '${AppSettings.keyPrefix}event_axis_v1';
  static const _templateHistoryPrefKey =
      '${AppSettings.keyPrefix}event_axis_template_history_v1';
  static const _uuid = Uuid();

  CoalescedPrefsWriter? _writer;
  EventAxisState? _cacheOwner;
  Map<String, ChainDayData>? _chainDaysOwner;
  List<String>? _sortedActiveChainKeys;
  final Map<String, ChainDayData> _resolvedDayCache = <String, ChainDayData>{};
  final Map<String, List<UnifiedFlowNode>> _unifiedNodesCache =
      <String, List<UnifiedFlowNode>>{};

  @override
  EventAxisState build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final writer = CoalescedPrefsWriter();
    _writer = writer;
    ref.onDispose(() {
      writer.dispose();
      if (identical(_writer, writer)) _writer = null;
    });
    _invalidateCaches();
    return EventAxisState.fromJsonString(
      prefs.getString(_prefKey),
      templateHistoryRaw: prefs.getString(_templateHistoryPrefKey),
    );
  }

  void _invalidateCaches() {
    _cacheOwner = null;
    _chainDaysOwner = null;
    _sortedActiveChainKeys = null;
    _resolvedDayCache.clear();
    _unifiedNodesCache.clear();
  }

  void _syncCaches() {
    if (!identical(_cacheOwner, state)) {
      _cacheOwner = state;
      _unifiedNodesCache.clear();
    }
    if (!identical(_chainDaysOwner, state.chainDays)) {
      _chainDaysOwner = state.chainDays;
      _sortedActiveChainKeys = null;
      _resolvedDayCache.clear();
    }
  }

  void _save(EventAxisState next, {bool templateHistoryChanged = false}) {
    final prevHistory = state.templateHistory;
    final historyDirty =
        templateHistoryChanged || !identical(prevHistory, next.templateHistory);
    state = next;
    final prefs = ref.read(sharedPreferencesProvider);
    final writer = _writer;
    if (writer != null) {
      writer.schedule(
        prefs,
        _prefKey,
        () => next.toJsonString(includeTemplateHistory: false),
      );
      if (historyDirty) {
        writer.schedule(
          prefs,
          _templateHistoryPrefKey,
          () => EventAxisState.encodeTemplateHistory(next.templateHistory),
        );
      }
    } else {
      prefs.setString(
        _prefKey,
        next.toJsonString(includeTemplateHistory: false),
      );
      if (historyDirty) {
        prefs.setString(
          _templateHistoryPrefKey,
          EventAxisState.encodeTemplateHistory(next.templateHistory),
        );
      }
    }
  }

  static bool _stringListEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static List<String> _prependUsedTitle(List<String> current, String rawTitle) {
    final trimmed = rawTitle.trim();
    if (trimmed.isEmpty) return current;
    final next = EventAxisState.normalizeUsedNodeTitles(<String>[
      trimmed,
      ...current,
    ]);
    return _stringListEquals(next, current) ? current : next;
  }

  /// 记录用过的节点名称（去重前置持久化，最多保留 [EventAxisState.maxUsedNodeTitles] 条）。
  void recordUsedNodeTitle(String title) {
    final next = _prependUsedTitle(state.usedNodeTitles, title);
    if (identical(next, state.usedNodeTitles)) return;
    _save(state.copyWith(usedNodeTitles: next));
  }

  bool isDone(String eventId) => state.doneEventIds.contains(eventId);

  bool hasExplicitTime(String eventId) =>
      state.explicitTimedEventIds.contains(eventId);

  void setExplicitTime(String eventId, bool hasTime) {
    final nextTimed = Set<String>.from(state.explicitTimedEventIds);
    final changed = hasTime
        ? nextTimed.add(eventId)
        : nextTimed.remove(eventId);
    if (!changed) return;
    _save(state.copyWith(explicitTimedEventIds: nextTimed));
  }

  /// 批量更新多条日程的显式时刻标记（单次状态更新与落盘）。
  void setExplicitTimes(Iterable<String> eventIds, bool hasTime) {
    final ids = eventIds.toSet();
    if (ids.isEmpty) return;
    final nextTimed = Set<String>.from(state.explicitTimedEventIds);
    var changed = false;
    for (final id in ids) {
      final didChange = hasTime ? nextTimed.add(id) : nextTimed.remove(id);
      if (didChange) changed = true;
    }
    if (!changed) return;
    _save(state.copyWith(explicitTimedEventIds: nextTimed));
  }

  /// 单次原子写入显式时刻与显式时长，避免拖拽/内联创建/编辑保存连续触发两次状态广播。
  void registerExplicitTimedEvent(String eventId, int? durationMinutes) {
    final hasTimed = state.explicitTimedEventIds.contains(eventId);
    final prevDur = state.explicitDurationMinutes[eventId];
    final validDur = durationMinutes != null && durationMinutes > 0
        ? durationMinutes
        : null;
    if (hasTimed && prevDur == validDur) return;
    final nextTimed = hasTimed
        ? state.explicitTimedEventIds
        : (Set<String>.from(state.explicitTimedEventIds)..add(eventId));
    Map<String, int>? nextDurations;
    if (prevDur != validDur) {
      nextDurations = Map<String, int>.from(state.explicitDurationMinutes);
      if (validDur == null) {
        nextDurations.remove(eventId);
      } else {
        nextDurations[eventId] = validDur;
      }
    }
    _save(
      state.copyWith(
        explicitTimedEventIds: nextTimed,
        explicitDurationMinutes: nextDurations,
      ),
    );
  }

  /// 编辑页保存单次合批写入：同步更新显式时刻、可选显式时长与跨日/同日触发器节点绑定（最多 1 次 state 广播）。
  void commitEventEditMeta({
    required DateTime day,
    required String eventId,
    required bool hasExplicitTime,
    bool updateExplicitDuration = false,
    int? explicitDurationMinutes,
    DateTime? detachFromDay,
    String? bindTriggerNodeId,
    bool detachFromNodes = false,
  }) {
    var nextTimed = state.explicitTimedEventIds;
    if (hasExplicitTime != nextTimed.contains(eventId)) {
      final copy = Set<String>.from(nextTimed);
      if (hasExplicitTime) {
        copy.add(eventId);
      } else {
        copy.remove(eventId);
      }
      nextTimed = copy;
    }

    var nextDurations = state.explicitDurationMinutes;
    if (updateExplicitDuration) {
      final normalizedDur =
          (explicitDurationMinutes != null && explicitDurationMinutes > 0)
          ? explicitDurationMinutes
          : null;
      if (nextDurations[eventId] != normalizedDur) {
        final copy = Map<String, int>.from(nextDurations);
        if (normalizedDur == null) {
          copy.remove(eventId);
        } else {
          copy[eventId] = normalizedDur;
        }
        nextDurations = copy;
      }
    }

    var nextDays = state.chainDays;
    final dayKey = formatAxisDateKey(day);

    void detachOnDay(DateTime targetDay) {
      final targetKey = formatAxisDateKey(targetDay);
      final current = nextDays[targetKey];
      if (current == null) return;
      var changed = false;
      final nextNodes = current.nodes
          .map((n) {
            if (!n.eventIds.contains(eventId)) return n;
            changed = true;
            return n.copyWith(
              eventIds: n.eventIds
                  .where((id) => id != eventId)
                  .toList(growable: false),
            );
          })
          .toList(growable: false);
      if (changed) {
        if (identical(nextDays, state.chainDays)) {
          nextDays = Map<String, ChainDayData>.from(state.chainDays);
        }
        nextDays[targetKey] = current.copyWith(nodes: nextNodes);
      }
    }

    if (detachFromDay != null) {
      detachOnDay(detachFromDay);
    }

    if (bindTriggerNodeId != null && bindTriggerNodeId.isNotEmpty) {
      final current = nextDays[dayKey] ?? _readOrInitDay(day);
      final nextNodes = current.nodes
          .map((n) {
            final filtered = n.eventIds
                .where((id) => id != eventId)
                .toList(growable: true);
            if (n.id == bindTriggerNodeId) {
              filtered.add(eventId);
              return n.copyWith(collapsed: false, eventIds: filtered);
            }
            return filtered.length == n.eventIds.length
                ? n
                : n.copyWith(eventIds: filtered);
          })
          .toList(growable: false);
      if (identical(nextDays, state.chainDays)) {
        nextDays = Map<String, ChainDayData>.from(state.chainDays);
      }
      nextDays[dayKey] = current.copyWith(nodes: nextNodes);
    } else if (detachFromNodes) {
      detachOnDay(day);
    }

    if (identical(nextTimed, state.explicitTimedEventIds) &&
        identical(nextDurations, state.explicitDurationMinutes) &&
        identical(nextDays, state.chainDays)) {
      return;
    }
    _save(
      state.copyWith(
        explicitTimedEventIds: nextTimed,
        explicitDurationMinutes: nextDurations,
        chainDays: nextDays,
      ),
    );
  }

  int? explicitDurationOf(String eventId) =>
      state.explicitDurationMinutes[eventId];

  void setExplicitDuration(String eventId, int? minutes) {
    final next = Map<String, int>.from(state.explicitDurationMinutes);
    final changed = (minutes == null || minutes <= 0)
        ? next.remove(eventId) != null
        : (next[eventId] != minutes && (next[eventId] = minutes) == minutes);
    if (!changed) return;
    _save(state.copyWith(explicitDurationMinutes: next));
  }

  void toggleEventDone(String eventId) {
    final nextDone = Set<String>.from(state.doneEventIds);
    final nextTs = Map<String, int>.from(state.doneEventTimestampsMs);
    if (nextDone.add(eventId)) {
      nextTs[eventId] = DateTime.now().millisecondsSinceEpoch;
    } else {
      nextDone.remove(eventId);
      nextTs.remove(eventId);
    }
    _save(
      state.copyWith(doneEventIds: nextDone, doneEventTimestampsMs: nextTs),
    );
  }

  void setEventDone(String eventId, bool done) {
    final nextDone = Set<String>.from(state.doneEventIds);
    final changed = done ? nextDone.add(eventId) : nextDone.remove(eventId);
    if (!changed) return;
    final nextTs = Map<String, int>.from(state.doneEventTimestampsMs);
    if (done) {
      nextTs[eventId] = DateTime.now().millisecondsSinceEpoch;
    } else {
      nextTs.remove(eventId);
    }
    _save(
      state.copyWith(doneEventIds: nextDone, doneEventTimestampsMs: nextTs),
    );
  }

  void setEventsDone(Iterable<String> eventIds, bool done) {
    final ids = eventIds.toSet();
    if (ids.isEmpty) return;
    final nextDone = Set<String>.from(state.doneEventIds);
    final nextTs = Map<String, int>.from(state.doneEventTimestampsMs);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var changed = false;
    for (final id in ids) {
      final didChange = done ? nextDone.add(id) : nextDone.remove(id);
      if (didChange) {
        changed = true;
        if (done) {
          nextTs[id] = nowMs;
        } else {
          nextTs.remove(id);
        }
      }
    }
    if (!changed) return;
    _save(
      state.copyWith(doneEventIds: nextDone, doneEventTimestampsMs: nextTs),
    );
  }

  /// 纯只读解析（带状态版本号记忆化与二分查找 O(log D)）：
  /// 若目标日尚未建立骨架，则向上查找最近一个有触发点的历史日并派生骨架预览。
  ChainDayData resolveDay(DateTime day) {
    _syncCaches();
    final key = formatAxisDateKey(day);
    final existing = state.chainDays[key];
    if (existing != null) return existing;
    final cached = _resolvedDayCache[key];
    if (cached != null) return cached;
    final resolved = _inheritFromPrevious(key) ?? ChainDayData(dateKey: key);
    _resolvedDayCache[key] = resolved;
    return resolved;
  }

  static String _inheritedNodeId(String targetKey, String sourceNodeId) {
    final baseId = stripInheritedTriggerPrefix(sourceNodeId);
    return 'inh:$targetKey:$baseId';
  }

  List<String> _getSortedActiveChainKeys() {
    _syncCaches();
    final cached = _sortedActiveChainKeys;
    if (cached != null) return cached;
    final keys = <String>[
      for (final entry in state.chainDays.entries)
        if (entry.value.activeNodes.isNotEmpty) entry.key,
    ]..sort();
    _sortedActiveChainKeys = keys;
    return keys;
  }

  ChainDayData? _inheritFromPrevious(String targetKey) {
    final sortedKeys = _getSortedActiveChainKeys();
    if (sortedKeys.isEmpty) return null;
    var lo = 0;
    var hi = sortedKeys.length - 1;
    var bestIdx = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (sortedKeys[mid].compareTo(targetKey) < 0) {
        bestIdx = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (bestIdx < 0) return null;
    final sourceKey = sortedKeys[bestIdx];
    final activeNodes =
        state.chainDays[sourceKey]?.activeNodes ?? const <TriggerNode>[];
    if (activeNodes.isEmpty) return null;
    return ChainDayData(
      dateKey: targetKey,
      inheritedFromDateKey: sourceKey,
      nodes: List<TriggerNode>.unmodifiable(<TriggerNode>[
        for (final n in activeNodes)
          TriggerNode(
            id: _inheritedNodeId(targetKey, n.id),
            title: n.title,
            colorArgb: n.colorArgb,
            iconIndex: n.iconIndex,
            periodSlotId: n.periodSlotId,
          ),
      ]),
    );
  }

  /// 纯内存读取或派生当日骨架（不触发额外 `_save`，彻底消除 17 处写方法的双次持久化）。
  ChainDayData _readOrInitDay(DateTime day) {
    _syncCaches();
    final key = formatAxisDateKey(day);
    final existing = state.chainDays[key];
    if (existing != null) return existing;
    return _inheritFromPrevious(key) ?? ChainDayData(dateKey: key);
  }

  void _updateDay(DateTime day, ChainDayData updated) {
    final key = formatAxisDateKey(day);
    final nextDays = Map<String, ChainDayData>.from(state.chainDays)
      ..[key] = updated;
    _save(state.copyWith(chainDays: nextDays));
  }

  /// 添加新触发点节点（可选指定插入索引、卡片颜色、图标索引与关联时段），返回新建的节点实例。
  TriggerNode addTrigger(
    DateTime day,
    String title, {
    int? index,
    int? colorArgb,
    int iconIndex = TriggerNode.defaultIconIndex,
    String? periodSlotId,
    bool inferPeriod = true,
  }) {
    final trimmed = title.trim();
    final current = _readOrInitDay(day);
    final resolvedPeriodId = periodSlotId != null
        ? (periodSlotId.isEmpty ? null : periodSlotId)
        : (inferPeriod
              ? inferPeriodSlotIdForTrigger(trimmed, state.activePeriodSlots)
              : null);
    final node = TriggerNode(
      id: _uuid.v4(),
      title: trimmed,
      colorArgb: colorArgb,
      iconIndex: iconIndex,
      periodSlotId: resolvedPeriodId,
    );
    final nextNodes = List<TriggerNode>.from(current.nodes);
    final insertAt = (index ?? nextNodes.length).clamp(0, nextNodes.length);
    nextNodes.insert(insertAt, node);
    final nextOrder = state.unifiedNodeOrder.isEmpty
        ? state.unifiedNodeOrder
        : _insertKeyIntoOrder(
            state.unifiedNodeOrder,
            UnifiedFlowNode.trigger(node).orderKey,
            periodSlotId: resolvedPeriodId,
            title: trimmed,
            afterPeriod: _prefersAfterPeriod(trimmed),
          );
    final key = formatAxisDateKey(day);
    final nextDays = Map<String, ChainDayData>.from(state.chainDays)
      ..[key] = current.copyWith(nodes: nextNodes);
    _save(
      state.copyWith(
        chainDays: nextDays,
        unifiedNodeOrder: nextOrder,
        usedNodeTitles: _prependUsedTitle(state.usedNodeTitles, trimmed),
      ),
    );
    return node;
  }

  /// 更新触发点名称及可选节点颜色、图标索引与关联时段。
  void updateTrigger(
    DateTime day,
    String nodeId, {
    required String title,
    int? colorArgb,
    int? iconIndex,
    String? periodSlotId,
    bool clearPeriodSlotId = false,
  }) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    final current = _readOrInitDay(day);
    final nextNodes = current.nodes
        .map(
          (n) => n.id == nodeId
              ? n.copyWith(
                  title: trimmed,
                  colorArgb: colorArgb ?? n.colorArgb,
                  iconIndex: iconIndex ?? n.iconIndex,
                  periodSlotId: periodSlotId,
                  clearPeriodSlotId: clearPeriodSlotId,
                )
              : n,
        )
        .toList(growable: false);
    final key = formatAxisDateKey(day);
    final nextDays = Map<String, ChainDayData>.from(state.chainDays)
      ..[key] = current.copyWith(nodes: nextNodes);
    _save(
      state.copyWith(
        chainDays: nextDays,
        usedNodeTitles: _prependUsedTitle(state.usedNodeTitles, trimmed),
      ),
    );
  }

  /// 新增自定义时段节点，并按开始时刻自动排序。
  PeriodSlot addPeriodSlot({
    required String label,
    required int startMinutes,
    required int endMinutes,
    required int colorArgb,
    int iconIndex = 0,
  }) {
    final trimmed = label.trim();
    final safeStart = startMinutes.clamp(0, AppConstants.minutesPerDay - 30);
    final safeEnd = endMinutes.clamp(
      safeStart + 30,
      AppConstants.minutesPerDay,
    );
    final slot = PeriodSlot(
      id: _uuid.v4(),
      label: trimmed.isEmpty ? '新时段' : trimmed,
      startMinutes: safeStart,
      endMinutes: safeEnd,
      colorArgb: colorArgb,
      iconIndex: iconIndex,
    );
    final next = <PeriodSlot>[...state.periodSlots, slot]
      ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
    var nextOrder = state.unifiedNodeOrder;
    if (nextOrder.isNotEmpty) {
      final orderCopy = List<String>.from(nextOrder);
      final newKey = UnifiedFlowNode.period(slot).orderKey;
      if (!orderCopy.contains(newKey)) {
        final activeSorted = next
            .where((p) => !p.archived)
            .toList(growable: false);
        final idxInActive = activeSorted.indexWhere((p) => p.id == slot.id);
        var insertAt = orderCopy.length;
        if (idxInActive >= 0 && idxInActive + 1 < activeSorted.length) {
          final nextSlotKey = 'p:${activeSorted[idxInActive + 1].id}';
          final pos = orderCopy.indexOf(nextSlotKey);
          if (pos >= 0) insertAt = pos;
        }
        orderCopy.insert(insertAt, newKey);
      }
      nextOrder = orderCopy;
    }
    _save(
      state.copyWith(
        periodSlots: next,
        unifiedNodeOrder: nextOrder,
        usedNodeTitles: _prependUsedTitle(state.usedNodeTitles, trimmed),
      ),
    );
    return slot;
  }

  /// 更新指定时段节点属性。
  void updatePeriodSlot(
    String slotId, {
    required String label,
    required int startMinutes,
    required int endMinutes,
    required int colorArgb,
    required int iconIndex,
  }) {
    final trimmed = label.trim();
    if (trimmed.isEmpty) return;
    final safeStart = startMinutes.clamp(0, AppConstants.minutesPerDay - 30);
    final safeEnd = endMinutes.clamp(
      safeStart + 30,
      AppConstants.minutesPerDay,
    );
    final next = state.periodSlots
        .map(
          (p) => p.id == slotId
              ? p.copyWith(
                  label: trimmed,
                  startMinutes: safeStart,
                  endMinutes: safeEnd,
                  colorArgb: colorArgb,
                  iconIndex: iconIndex,
                )
              : p,
        )
        .toList(growable: false);
    _save(
      state.copyWith(
        periodSlots: next,
        usedNodeTitles: _prependUsedTitle(state.usedNodeTitles, trimmed),
      ),
    );
  }

  /// 将已有时间段节点平滑转换为无时间段触发器，平稳迁移当日已分组日程，避免丢失绑定。
  TriggerNode? convertPeriodSlotToTrigger(
    DateTime day,
    String slotId, {
    required String title,
    required int colorArgb,
    required int iconIndex,
    List<Event> dayEvents = const <Event>[],
  }) {
    final existingSlot = state.periodSlots
        .where((p) => p.id == slotId)
        .firstOrNull;
    if (existingSlot == null) return null;

    final trimmed = title.trim().isEmpty ? existingSlot.label : title.trim();
    final currentNodes = resolveUnifiedFlowNodes(day);
    final grouped = groupEventsByUnifiedNodes(dayEvents, currentNodes, state);
    final migratedEventIds = (grouped['p:$slotId'] ?? const <Event>[])
        .map((e) => e.id)
        .toList(growable: false);

    final baseOrder = state.unifiedNodeOrder.isNotEmpty
        ? List<String>.from(state.unifiedNodeOrder)
        : currentNodes.map((n) => n.orderKey).toList(growable: true);

    final newTrigger = TriggerNode(
      id: _uuid.v4(),
      title: trimmed,
      collapsed: state.collapsedPeriodSlotIds.contains(slotId),
      colorArgb: colorArgb,
      iconIndex: iconIndex,
      eventIds: migratedEventIds,
    );

    final dayData = _readOrInitDay(day);
    final dayKey = formatAxisDateKey(day);
    final nextDays = Map<String, ChainDayData>.from(state.chainDays);
    for (final entry in state.chainDays.entries) {
      if (!entry.value.nodes.any((n) => n.periodSlotId == slotId)) continue;
      final cleanedNodes = entry.value.nodes
          .map(
            (n) => n.periodSlotId == slotId
                ? n.copyWith(clearPeriodSlotId: true)
                : n,
          )
          .toList(growable: false);
      nextDays[entry.key] = entry.value.copyWith(nodes: cleanedNodes);
    }

    final targetDayData = nextDays[dayKey] ?? dayData;
    nextDays[dayKey] = targetDayData.copyWith(
      nodes: <TriggerNode>[...targetDayData.nodes, newTrigger],
    );

    final oldKey = 'p:$slotId';
    final newKey = UnifiedFlowNode.trigger(newTrigger).orderKey;
    final replaceIdx = baseOrder.indexOf(oldKey);
    if (replaceIdx >= 0) {
      baseOrder[replaceIdx] = newKey;
    } else if (!baseOrder.contains(newKey)) {
      baseOrder.add(newKey);
    }

    final nextPeriods = state.periodSlots
        .where((p) => p.id != slotId)
        .toList(growable: false);
    final nextCollapsed = Set<String>.from(state.collapsedPeriodSlotIds)
      ..remove(slotId);

    _save(
      state.copyWith(
        periodSlots: nextPeriods,
        chainDays: nextDays,
        unifiedNodeOrder: baseOrder,
        collapsedPeriodSlotIds: nextCollapsed,
        usedNodeTitles: _prependUsedTitle(state.usedNodeTitles, trimmed),
      ),
    );
    return newTrigger;
  }

  /// 将已有无时间段触发器平滑转换为带时间段节点，并在必要时将未定时刻的已绑日程迁入新时段。
  Future<PeriodSlot?> convertTriggerToPeriodSlot(
    DateTime day,
    String nodeId, {
    required String label,
    required int startMinutes,
    required int endMinutes,
    required int colorArgb,
    required int iconIndex,
    List<Event> dayEvents = const <Event>[],
    Future<void> Function(String eventId, DateTime start, DateTime end)?
    rescheduleEvent,
    Future<void> Function(
      Map<String, ({DateTime start, DateTime end})> updates,
    )?
    rescheduleBatch,
    int defaultDurationMinutes = AppConstants.defaultDurationMinutes,
  }) async {
    final dayData = _readOrInitDay(day);
    final trigger = dayData.nodes.where((n) => n.id == nodeId).firstOrNull;
    if (trigger == null) return null;

    final trimmed = label.trim().isEmpty ? trigger.title : label.trim();
    final safeStart = startMinutes.clamp(0, AppConstants.minutesPerDay - 30);
    final safeEnd = endMinutes.clamp(
      safeStart + 30,
      AppConstants.minutesPerDay,
    );
    final baseOrder = state.unifiedNodeOrder.isNotEmpty
        ? List<String>.from(state.unifiedNodeOrder)
        : resolveUnifiedFlowNodes(day).map((n) => n.orderKey).toList();

    final newSlot = PeriodSlot(
      id: _uuid.v4(),
      label: trimmed,
      startMinutes: safeStart,
      endMinutes: safeEnd,
      colorArgb: colorArgb,
      iconIndex: iconIndex,
    );

    final nextPeriods = <PeriodSlot>[...state.periodSlots, newSlot]
      ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
    final dayKey = formatAxisDateKey(day);
    final nextNodes = dayData.nodes
        .where((n) => n.id != nodeId)
        .toList(growable: false);
    final nextDays = Map<String, ChainDayData>.from(state.chainDays)
      ..[dayKey] = dayData.copyWith(nodes: nextNodes);

    final oldKey = UnifiedFlowNode.trigger(trigger).orderKey;
    final newKey = UnifiedFlowNode.period(newSlot).orderKey;
    final replaceIdx = baseOrder.indexOf(oldKey);
    if (replaceIdx >= 0) {
      baseOrder[replaceIdx] = newKey;
    } else if (!baseOrder.contains(newKey)) {
      baseOrder.add(newKey);
    }

    final nextCollapsed = Set<String>.from(state.collapsedPeriodSlotIds);
    if (trigger.collapsed) {
      nextCollapsed.add(newSlot.id);
    }

    _save(
      state.copyWith(
        periodSlots: nextPeriods,
        chainDays: nextDays,
        unifiedNodeOrder: baseOrder,
        collapsedPeriodSlotIds: nextCollapsed,
        usedNodeTitles: _prependUsedTitle(state.usedNodeTitles, trimmed),
      ),
    );

    if ((rescheduleBatch != null || rescheduleEvent != null) &&
        trigger.eventIds.isNotEmpty &&
        dayEvents.isNotEmpty) {
      final eventsById = <String, Event>{for (final ev in dayEvents) ev.id: ev};
      final nextActiveSlots = nextPeriods
          .where((p) => !p.archived)
          .toList(growable: false);
      final dayStart = DateTime(day.year, day.month, day.day);
      var slotInsertCount = 0;
      final batchUpdates = <String, ({DateTime start, DateTime end})>{};

      for (final evId in trigger.eventIds) {
        final ev = eventsById[evId];
        if (ev == null) continue;
        if (state.explicitTimedEventIds.contains(ev.id)) continue;
        if (matchPeriodSlotOrNull(ev.startTime, nextActiveSlots)?.id ==
            newSlot.id) {
          continue;
        }
        final rawDuration = ev.duration.inMinutes;
        final duration = rawDuration >= AppConstants.minEventMinutes
            ? rawDuration.clamp(AppConstants.minEventMinutes, 120)
            : defaultDurationMinutes;
        var range = buildSlotEventRange(
          day,
          newSlot,
          duration,
          existingCountInSlot: slotInsertCount++,
        );
        if (matchPeriodSlotOrNull(range.start, nextActiveSlots)?.id !=
            newSlot.id) {
          for (
            int m = safeStart;
            m <= safeEnd - AppConstants.minEventMinutes;
            m += 15
          ) {
            final probe = dayStart.add(Duration(minutes: m));
            if (matchPeriodSlotOrNull(probe, nextActiveSlots)?.id ==
                newSlot.id) {
              range = clampSameDayRange(day, m ~/ 60, m % 60, duration);
              break;
            }
          }
        }
        batchUpdates[ev.id] = range;
      }
      if (batchUpdates.isNotEmpty) {
        if (rescheduleBatch != null) {
          await rescheduleBatch(batchUpdates);
        } else if (rescheduleEvent != null) {
          for (final entry in batchUpdates.entries) {
            await rescheduleEvent(entry.key, entry.value.start, entry.value.end);
          }
        }
      }
    }

    return newSlot;
  }

  /// 删除指定时段（允许删除最后一个活跃时段及已归档时段）。
  bool deletePeriodSlot(String slotId) {
    final exists = state.periodSlots.any((p) => p.id == slotId);
    if (!exists) return false;
    final next = state.periodSlots
        .where((p) => p.id != slotId)
        .toList(growable: false);
    final nextUnifiedOrder = state.unifiedNodeOrder
        .where((k) => k != 'p:$slotId')
        .toList(growable: false);
    final nextCollapsed = Set<String>.from(state.collapsedPeriodSlotIds)
      ..remove(slotId);
    _save(
      state.copyWith(
        periodSlots: next,
        unifiedNodeOrder: nextUnifiedOrder,
        collapsedPeriodSlotIds: nextCollapsed,
      ),
    );
    return true;
  }

  /// 调整时段展示顺序（上移/下移一位）。
  void movePeriodSlot(String slotId, int delta) {
    final oldIdx = state.periodSlots.indexWhere((p) => p.id == slotId);
    if (oldIdx < 0) return;
    final newIdx = (oldIdx + delta).clamp(0, state.periodSlots.length - 1);
    if (newIdx == oldIdx) return;
    final next = List<PeriodSlot>.from(state.periodSlots);
    final item = next.removeAt(oldIdx);
    next.insert(newIdx, item);
    _save(state.copyWith(periodSlots: next));
  }

  /// 支持 `ReorderableListView`（`onReorderItem` 已修正索引）重排活跃时段顺序。
  void reorderPeriodSlots(int oldIndex, int newIndex) {
    final active = state.periodSlots.where((p) => !p.archived).toList();
    final archived = state.periodSlots
        .where((p) => p.archived)
        .toList(growable: false);
    if (oldIndex < 0 || oldIndex >= active.length) return;
    final targetIndex = newIndex.clamp(0, active.length - 1);
    if (targetIndex == oldIndex) return;
    final moved = active.removeAt(oldIndex);
    active.insert(targetIndex, moved);
    _save(state.copyWith(periodSlots: <PeriodSlot>[...active, ...archived]));
  }

  /// 归档或恢复指定时段（允许归档最后一个时段）。
  bool setPeriodSlotArchived(String slotId, bool archived) {
    final target = state.periodSlots.where((p) => p.id == slotId).firstOrNull;
    if (target == null) return false;
    if (target.archived == archived) return true;
    final next = state.periodSlots
        .map((p) => p.id == slotId ? p.copyWith(archived: archived) : p)
        .toList(growable: false);
    _save(state.copyWith(periodSlots: next));
    return true;
  }

  /// 快捷更新指定时段卡片颜色。
  void updatePeriodSlotColor(String slotId, int colorArgb) {
    final next = state.periodSlots
        .map((p) => p.id == slotId ? p.copyWith(colorArgb: colorArgb) : p)
        .toList(growable: false);
    _save(state.copyWith(periodSlots: next));
  }

  /// 根据事件开始时间匹配对应的动态时段（列表为空时返回 null；重叠时优先时间跨度更精准者，O(P) 零分配）。
  static PeriodSlot? matchPeriodSlotOrNull(
    DateTime time,
    List<PeriodSlot> slots,
  ) {
    if (slots.isEmpty) return null;
    final mins = time.hour * 60 + time.minute;
    PeriodSlot? matched;
    var bestSpan = AppConstants.minutesPerDay + 1;
    var earliest = slots.first;
    var latest = slots.first;
    for (final slot in slots) {
      if (slot.startMinutes < earliest.startMinutes) earliest = slot;
      if (slot.startMinutes > latest.startMinutes) latest = slot;
      if (mins >= slot.startMinutes && mins < slot.endMinutes) {
        final span = slot.endMinutes - slot.startMinutes;
        if (span < bestSpan) {
          bestSpan = span;
          matched = slot;
        }
      }
    }
    if (matched != null) return matched;
    if (mins < earliest.startMinutes) return earliest;
    return latest;
  }

  /// 根据事件开始时间匹配对应的动态时段（列表为空时回退默认时段，供排程建议安全计算时间范围）。
  static PeriodSlot matchPeriodSlot(DateTime time, List<PeriodSlot> slots) =>
      matchPeriodSlotOrNull(
        time,
        slots.isEmpty ? EventAxisState.defaultPeriodSlots : slots,
      )!;

  /// 为指定动态时段计算新建事件的合理同日时间区间。
  static ({DateTime start, DateTime end}) buildSlotEventRange(
    DateTime day,
    PeriodSlot slot,
    int durationMinutes, {
    int existingCountInSlot = 0,
  }) {
    final safeStart = slot.startMinutes.clamp(
      0,
      AppConstants.minutesPerDay - 30,
    );
    final safeEnd = slot.endMinutes.clamp(
      safeStart + 15,
      AppConstants.minutesPerDay - 1,
    );
    final maxAllowedStart = (safeEnd - AppConstants.minEventMinutes).clamp(
      safeStart,
      AppConstants.minutesPerDay - 1 - AppConstants.minEventMinutes,
    );
    final stepStart = (safeStart + existingCountInSlot * 30).clamp(
      safeStart,
      maxAllowedStart,
    );
    return clampSameDayRange(
      day,
      stepStart ~/ 60,
      stepStart % 60,
      durationMinutes.clamp(AppConstants.minEventMinutes, 120),
    );
  }

  void renameTrigger(DateTime day, String nodeId, String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    final current = _readOrInitDay(day);
    final nextNodes = current.nodes
        .map((n) => n.id == nodeId ? n.copyWith(title: trimmed) : n)
        .toList(growable: false);
    final key = formatAxisDateKey(day);
    final nextDays = Map<String, ChainDayData>.from(state.chainDays)
      ..[key] = current.copyWith(nodes: nextNodes);
    _save(
      state.copyWith(
        chainDays: nextDays,
        usedNodeTitles: _prependUsedTitle(state.usedNodeTitles, trimmed),
      ),
    );
  }

  TriggerNode? deleteTrigger(DateTime day, String nodeId) {
    final current = _readOrInitDay(day);
    TriggerNode? removed;
    final nextNodes = <TriggerNode>[];
    for (final n in current.nodes) {
      if (n.id == nodeId) {
        removed = n;
      } else {
        nextNodes.add(n);
      }
    }
    if (removed == null) return null;
    _updateDay(day, current.copyWith(nodes: nextNodes));
    return removed;
  }

  void moveTrigger(DateTime day, String nodeId, int delta) {
    final current = _readOrInitDay(day);
    final oldIdx = current.nodes.indexWhere((n) => n.id == nodeId);
    if (oldIdx < 0) return;
    final newIdx = (oldIdx + delta).clamp(0, current.nodes.length - 1);
    if (newIdx == oldIdx) return;
    final nextNodes = List<TriggerNode>.from(current.nodes);
    final item = nextNodes.removeAt(oldIdx);
    nextNodes.insert(newIdx, item);
    _updateDay(day, current.copyWith(nodes: nextNodes));
  }

  /// 支持 `ReorderableListView`（`onReorderItem` 已修正索引）重排当日活跃触发点顺序。
  void reorderTriggers(DateTime day, int oldIndex, int newIndex) {
    final current = _readOrInitDay(day);
    final active = current.nodes.where((n) => !n.archived).toList();
    final archived = current.nodes
        .where((n) => n.archived)
        .toList(growable: false);
    if (oldIndex < 0 || oldIndex >= active.length) return;
    final targetIndex = newIndex.clamp(0, active.length - 1);
    if (targetIndex == oldIndex) return;
    final moved = active.removeAt(oldIndex);
    active.insert(targetIndex, moved);
    _updateDay(
      day,
      current.copyWith(nodes: <TriggerNode>[...active, ...archived]),
    );
  }

  /// 归档或恢复当日指定触发点节点。
  bool setTriggerArchived(DateTime day, String nodeId, bool archived) {
    final current = _readOrInitDay(day);
    final idx = current.nodes.indexWhere((n) => n.id == nodeId);
    if (idx < 0) return false;
    final nextNodes = current.nodes
        .map((n) => n.id == nodeId ? n.copyWith(archived: archived) : n)
        .toList(growable: false);
    _updateDay(day, current.copyWith(nodes: nextNodes));
    return true;
  }

  /// 快捷更新当日指定触发点卡片颜色。
  void updateTriggerColor(DateTime day, String nodeId, int colorArgb) {
    final current = _readOrInitDay(day);
    final nextNodes = current.nodes
        .map((n) => n.id == nodeId ? n.copyWith(colorArgb: colorArgb) : n)
        .toList(growable: false);
    _updateDay(day, current.copyWith(nodes: nextNodes));
  }

  void toggleCollapsed(DateTime day, String nodeId) {
    final current = _readOrInitDay(day);
    final nextNodes = current.nodes
        .map((n) => n.id == nodeId ? n.copyWith(collapsed: !n.collapsed) : n)
        .toList(growable: false);
    _updateDay(day, current.copyWith(nodes: nextNodes));
  }

  void restoreDay(DateTime day, ChainDayData? snapshot) {
    final key = formatAxisDateKey(day);
    final nextDays = Map<String, ChainDayData>.from(state.chainDays);
    if (snapshot == null) {
      nextDays.remove(key);
    } else {
      nextDays[key] = snapshot;
    }
    _save(state.copyWith(chainDays: nextDays));
  }

  void restoreSnapshot(EventAxisState snapshot) {
    _save(snapshot);
  }

  Future<bool> createNodeEvent(
    DateTime day,
    String nodeKey,
    String rawText,
    List<Event> dayEvents,
  ) async {
    final repo = ref.read(eventRepositoryProvider);
    final settings = ref.read(settingsProvider);

    final axisState = state;
    final allNodes = resolveUnifiedFlowNodes(day);
    final targetNode = allNodes.where((n) => n.nodeKey == nodeKey).firstOrNull;
    if (targetNode == null) return false;

    final slots = axisState.activePeriodSlots;
    final grouped = EventAxisNotifier.groupEventsByUnifiedNodes(
      dayEvents,
      allNodes,
      axisState,
    );
    final existingCount =
        (grouped[targetNode.nodeKey] ?? const <Event>[]).length;

    final ({DateTime start, DateTime end}) range;
    if (targetNode.isPeriod) {
      range = EventAxisNotifier.buildSlotEventRange(
        day,
        targetNode.periodSlot!,
        settings.defaultDurationMinutes,
        existingCountInSlot: existingCount,
      );
    } else {
      final trig = targetNode.triggerNode!;
      final linkedSlot =
          (trig.periodSlotId != null && trig.periodSlotId!.isNotEmpty)
          ? slots.where((s) => s.id == trig.periodSlotId).firstOrNull
          : null;
      if (linkedSlot != null) {
        range = EventAxisNotifier.buildSlotEventRange(
          day,
          linkedSlot,
          settings.defaultDurationMinutes,
          existingCountInSlot: existingCount,
        );
      } else {
        final trigNodes = allNodes
            .where((n) => n.isTrigger)
            .toList(growable: false);
        final rawIdx = trigNodes.indexWhere((n) => n.id == trig.id);
        final trigIdx = rawIdx < 0 ? 0 : rawIdx;
        range = EventAxisNotifier.buildChainEventRange(
          day,
          trigIdx,
          trigNodes.length,
          existingCount,
          settings.defaultDurationMinutes,
        );
      }
    }

    final created = Event.create(
      title: rawText,
      startTime: range.start,
      endTime: range.end,
      color: targetNode.isTrigger
          ? targetNode.colorArgb
          : settings.defaultEventColor,
    );
    await repo.createEvent(created);
    if (targetNode.isTrigger) {
      bindEventToNode(day, targetNode.triggerNode!.id, created.id);
    }
    return true;
  }

  void bindEventToNode(DateTime day, String nodeId, String eventId) {
    final current = _readOrInitDay(day);
    final nextNodes = current.nodes
        .map((n) {
          final filtered = n.eventIds
              .where((id) => id != eventId)
              .toList(growable: true);
          if (n.id == nodeId) {
            filtered.add(eventId);
            return n.copyWith(collapsed: false, eventIds: filtered);
          }
          return filtered.length == n.eventIds.length
              ? n
              : n.copyWith(eventIds: filtered);
        })
        .toList(growable: false);
    _updateDay(day, current.copyWith(nodes: nextNodes));
  }

  /// 将 [orderedIds] 按给定顺序写入目标触发点，并从其他触发点中移出这些日程（拖拽排序/跨节点移动）。
  void setNodeEventOrder(DateTime day, String nodeId, List<String> orderedIds) {
    final current = _readOrInitDay(day);
    final idSet = orderedIds.toSet();
    final nextNodes = current.nodes
        .map((n) {
          if (n.id == nodeId) {
            return n.copyWith(
              collapsed: false,
              eventIds: List<String>.from(orderedIds),
            );
          }
          final filtered = n.eventIds
              .where((id) => !idSet.contains(id))
              .toList(growable: false);
          return filtered.length == n.eventIds.length
              ? n
              : n.copyWith(eventIds: filtered);
        })
        .toList(growable: false);
    _updateDay(day, current.copyWith(nodes: nextNodes));
  }

  /// 收集指定日期中尚未绑定到任何触发点（含已归档触发点）的独立日程。
  static List<Event> unboundEventsForDay(
    List<Event> dayEvents,
    ChainDayData dayData,
  ) {
    final boundIds = <String>{
      for (final node in dayData.nodes) ...node.eventIds,
    };
    return dayEvents
        .where((e) => !boundIds.contains(e.id))
        .toList(growable: false);
  }

  /// 仅将日程从当日触发点节点中移出，保留完成态与显式时刻/时长等元数据（供撤销归入使用）。
  void detachEventFromNodes(DateTime day, String eventId) {
    final key = formatAxisDateKey(day);
    final current = state.chainDays[key];
    if (current == null) return;
    var changed = false;
    final nextNodes = current.nodes
        .map((n) {
          if (!n.eventIds.contains(eventId)) return n;
          changed = true;
          return n.copyWith(
            eventIds: n.eventIds
                .where((id) => id != eventId)
                .toList(growable: false),
          );
        })
        .toList(growable: false);
    if (!changed) return;
    _updateDay(day, current.copyWith(nodes: nextNodes));
  }

  void unbindEvents(DateTime day, Iterable<String> eventIds) {
    final ids = eventIds.toSet();
    if (ids.isEmpty) return;
    final key = formatAxisDateKey(day);
    final current = state.chainDays[key];
    final nextTimed = Set<String>.from(state.explicitTimedEventIds)
      ..removeAll(ids);
    final nextDurations = Map<String, int>.from(state.explicitDurationMinutes)
      ..removeWhere((k, _) => ids.contains(k));
    final nextDone = Set<String>.from(state.doneEventIds)..removeAll(ids);
    final nextTs = Map<String, int>.from(state.doneEventTimestampsMs)
      ..removeWhere((k, _) => ids.contains(k));
    final nextEventCats = Map<String, String>.from(state.eventCategoryIds)
      ..removeWhere((k, _) => ids.contains(k));
    final nextDays = Map<String, ChainDayData>.from(state.chainDays);
    if (current != null) {
      nextDays[key] = current.copyWith(
        nodes: current.nodes
            .map(
              (n) => n.copyWith(
                eventIds: n.eventIds
                    .where((id) => !ids.contains(id))
                    .toList(growable: false),
              ),
            )
            .toList(growable: false),
      );
    }
    _save(
      state.copyWith(
        chainDays: nextDays,
        explicitTimedEventIds: nextTimed,
        explicitDurationMinutes: nextDurations,
        doneEventIds: nextDone,
        doneEventTimestampsMs: nextTs,
        eventCategoryIds: nextEventCats,
      ),
    );
  }

  void unbindEvent(DateTime day, String eventId) {
    final key = formatAxisDateKey(day);
    final current = state.chainDays[key];
    final nextTimed = Set<String>.from(state.explicitTimedEventIds)
      ..remove(eventId);
    final nextDurations = Map<String, int>.from(state.explicitDurationMinutes)
      ..remove(eventId);
    final nextDone = Set<String>.from(state.doneEventIds)..remove(eventId);
    final nextTs = Map<String, int>.from(state.doneEventTimestampsMs)
      ..remove(eventId);
    final nextEventCats = Map<String, String>.from(state.eventCategoryIds)
      ..remove(eventId);
    final nextDays = Map<String, ChainDayData>.from(state.chainDays);
    if (current != null) {
      nextDays[key] = current.copyWith(
        nodes: current.nodes
            .map(
              (n) => n.copyWith(
                eventIds: n.eventIds
                    .where((id) => id != eventId)
                    .toList(growable: false),
              ),
            )
            .toList(growable: false),
      );
    }
    _save(
      state.copyWith(
        chainDays: nextDays,
        explicitTimedEventIds: nextTimed,
        explicitDurationMinutes: nextDurations,
        doneEventIds: nextDone,
        doneEventTimestampsMs: nextTs,
        eventCategoryIds: nextEventCats,
      ),
    );
  }

  /// 创建自定义节点分类。
  NodeCategory addNodeCategory({
    required String name,
    required int colorArgb,
    int iconIndex = 0,
  }) {
    final trimmed = name.trim();
    final category = NodeCategory(
      id: _uuid.v4(),
      name: trimmed.isEmpty ? '新分类' : trimmed,
      colorArgb: colorArgb,
      iconIndex: iconIndex,
    );
    _save(
      state.copyWith(
        nodeCategories: <NodeCategory>[...state.nodeCategories, category],
      ),
    );
    return category;
  }

  /// 更新指定节点分类名称、颜色或图标。
  void updateNodeCategory(
    String categoryId, {
    required String name,
    required int colorArgb,
    required int iconIndex,
  }) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final next = state.nodeCategories
        .map(
          (c) => c.id == categoryId
              ? c.copyWith(
                  name: trimmed,
                  colorArgb: colorArgb,
                  iconIndex: iconIndex,
                )
              : c,
        )
        .toList(growable: false);
    _save(state.copyWith(nodeCategories: next));
  }

  /// 删除节点分类并同步清理事件归属映射。
  void deleteNodeCategory(String categoryId) {
    final nextCats = state.nodeCategories
        .where((c) => c.id != categoryId)
        .toList(growable: false);
    final nextEventCats = <String, String>{
      for (final entry in state.eventCategoryIds.entries)
        if (entry.value != categoryId) entry.key: entry.value,
    };
    _save(
      state.copyWith(nodeCategories: nextCats, eventCategoryIds: nextEventCats),
    );
  }

  /// 为指定事件绑定或清除节点分类。
  void setEventCategory(String eventId, String? categoryId) {
    final nextEventCats = Map<String, String>.from(state.eventCategoryIds);
    if (categoryId == null || categoryId == NodeCategory.uncategorizedId) {
      if (nextEventCats.remove(eventId) == null) return;
    } else {
      if (nextEventCats[eventId] == categoryId) return;
      nextEventCats[eventId] = categoryId;
    }
    _save(state.copyWith(eventCategoryIds: nextEventCats));
  }

  /// 按当前节点分类筛选日程列表。
  static List<Event> filterEventsByCategory(
    List<Event> events,
    String? activeCategoryId,
    EventAxisState axisState,
  ) {
    if (activeCategoryId == null) return events;
    final validCategoryIds = axisState.nodeCategories.map((c) => c.id).toSet();
    if (activeCategoryId == NodeCategory.uncategorizedId) {
      return events
          .where((e) {
            final assigned = axisState.eventCategoryIds[e.id];
            return assigned == null || !validCategoryIds.contains(assigned);
          })
          .toList(growable: false);
    }
    return events
        .where((e) => axisState.eventCategoryIds[e.id] == activeCategoryId)
        .toList(growable: false);
  }

  void moveEventToNode(
    DateTime day,
    String? fromNodeId,
    String toNodeId,
    String eventId,
  ) {
    bindEventToNode(day, toNodeId, eventId);
  }

  /// 支持多选后批量将一组动作移入目标触发点，并自动展开目标触发点（O(M) 线性去重）。
  void moveEventsToNode(
    DateTime day,
    String toNodeId,
    Iterable<String> eventIds,
  ) {
    final moveList = eventIds.toSet();
    if (moveList.isEmpty) return;
    final current = _readOrInitDay(day);
    final orderedToAdd = <String>[];
    final seen = <String>{};
    for (final n in current.nodes) {
      for (final id in n.eventIds) {
        if (moveList.contains(id) && seen.add(id)) {
          orderedToAdd.add(id);
        }
      }
    }
    for (final id in eventIds) {
      if (moveList.contains(id) && seen.add(id)) {
        orderedToAdd.add(id);
      }
    }

    final nextNodes = current.nodes
        .map((n) {
          final remaining = n.eventIds
              .where((id) => !moveList.contains(id))
              .toList(growable: true);
          if (n.id == toNodeId) {
            remaining.addAll(orderedToAdd);
            return n.copyWith(collapsed: false, eventIds: remaining);
          }
          return remaining.length == n.eventIds.length
              ? n
              : n.copyWith(eventIds: remaining);
        })
        .toList(growable: false);
    _updateDay(day, current.copyWith(nodes: nextNodes));
  }

  /// 支持 `ReorderableListView`（`onReorderItem` 已修正索引）在当前触发点内同级拖拽排序。
  void reorderEventInNodeToIndex(
    DateTime day,
    String nodeId,
    int oldIndex,
    int newIndex,
  ) {
    final current = _readOrInitDay(day);
    final nextNodes = current.nodes
        .map((n) {
          if (n.id != nodeId) return n;
          if (oldIndex < 0 || oldIndex >= n.eventIds.length) return n;
          final targetIndex = newIndex.clamp(0, n.eventIds.length - 1);
          if (targetIndex == oldIndex) return n;
          final nextIds = List<String>.from(n.eventIds);
          final moved = nextIds.removeAt(oldIndex);
          nextIds.insert(targetIndex, moved);
          return n.copyWith(eventIds: nextIds);
        })
        .toList(growable: false);
    _updateDay(day, current.copyWith(nodes: nextNodes));
  }

  void reorderEventInNode(
    DateTime day,
    String nodeId,
    String eventId,
    int delta,
  ) {
    final current = _readOrInitDay(day);
    final nextNodes = current.nodes
        .map((n) {
          if (n.id != nodeId) return n;
          final oldIdx = n.eventIds.indexOf(eventId);
          if (oldIdx < 0) return n;
          final newIdx = (oldIdx + delta).clamp(0, n.eventIds.length - 1);
          if (newIdx == oldIdx) return n;
          final nextIds = List<String>.from(n.eventIds);
          final moved = nextIds.removeAt(oldIdx);
          nextIds.insert(newIdx, moved);
          return n.copyWith(eventIds: nextIds);
        })
        .toList(growable: false);
    _updateDay(day, current.copyWith(nodes: nextNodes));
  }

  void _saveTemplatesWithHistory(
    List<ChainTemplate> nextTemplates,
    String summary,
  ) {
    final entry = TemplateHistoryEntry(
      id: _uuid.v4(),
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      summary: summary,
      snapshot: state.templates,
    );
    final nextHistory = <TemplateHistoryEntry>[
      entry,
      ...state.templateHistory,
    ].take(EventAxisState.maxTemplateHistory).toList(growable: false);
    _save(
      state.copyWith(templates: nextTemplates, templateHistory: nextHistory),
    );
  }

  /// 将指定日期的当前活跃节点流存为新模板，自动记录修改历史。
  ChainTemplate? saveCurrentAsTemplate(
    DateTime day,
    String name, {
    String note = '',
  }) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final unifiedNodes = resolveUnifiedFlowNodes(day);
    if (unifiedNodes.isEmpty) return null;

    final tplNodes = <ChainTemplateNode>[
      for (final item in unifiedNodes)
        item.isPeriod
            ? ChainTemplateNode(
                title: item.periodSlot!.label,
                colorArgb: item.periodSlot!.colorArgb,
                iconIndex: item.periodSlot!.iconIndex,
                startMinutes: item.periodSlot!.startMinutes,
                endMinutes: item.periodSlot!.endMinutes,
              )
            : ChainTemplateNode(
                title: item.triggerNode!.title,
                colorArgb:
                    item.triggerNode!.colorArgb ?? AppColors.nodePaletteArgb[0],
                iconIndex: item.triggerNode!.iconIndex,
              ),
    ];
    final tpl = ChainTemplate(
      id: _uuid.v4(),
      name: trimmed,
      note: note.trim(),
      builtin: false,
      nodes: tplNodes,
    );
    _saveTemplatesWithHistory(<ChainTemplate>[
      tpl,
      ...state.templates,
    ], '将今日存为新模板「$trimmed」');
    return tpl;
  }

  /// 原位修改模板名称并记录历史。
  bool renameTemplate(String templateId, String newName) {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return false;
    final idx = state.templates.indexWhere((t) => t.id == templateId);
    if (idx < 0) return false;
    final target = state.templates[idx];
    if (target.name == trimmed) return false;

    final next = List<ChainTemplate>.from(state.templates);
    next[idx] = target.copyWith(name: trimmed);
    _saveTemplatesWithHistory(next, '修改模板名「${target.name}」→「$trimmed」');
    return true;
  }

  /// 原位修改模板备注并记录历史。
  bool updateTemplateNote(String templateId, String newNote) {
    final trimmed = newNote.trim();
    final idx = state.templates.indexWhere((t) => t.id == templateId);
    if (idx < 0) return false;
    final target = state.templates[idx];
    if (target.note == trimmed) return false;

    final next = List<ChainTemplate>.from(state.templates);
    next[idx] = target.copyWith(note: trimmed);
    _saveTemplatesWithHistory(
      next,
      trimmed.isEmpty ? '清空「${target.name}」模板备注' : '更新「${target.name}」模板备注',
    );
    return true;
  }

  /// 拖拽调整模板列表顺序并持久化（适配 `ReorderableListView.onReorderItem` 已修正索引）。
  void reorderTemplates(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= state.templates.length) return;
    final targetIndex = newIndex.clamp(0, state.templates.length - 1);
    if (targetIndex == oldIndex) return;

    final next = List<ChainTemplate>.from(state.templates);
    final moved = next.removeAt(oldIndex);
    next.insert(targetIndex, moved);
    _saveTemplatesWithHistory(next, '调整模板顺序（「${moved.name}」）');
  }

  /// 删除任意模板（含预设模板），自动记录历史快照以便一键撤回。
  bool deleteTemplate(String templateId) {
    final idx = state.templates.indexWhere((t) => t.id == templateId);
    if (idx < 0) return false;
    final removed = state.templates[idx];
    final next = state.templates
        .where((t) => t.id != templateId)
        .toList(growable: false);
    _saveTemplatesWithHistory(next, '删除模板「${removed.name}」');
    return true;
  }

  /// 在模板被全部删除后，一键补回缺失的内置预设并记入历史。
  void restoreBuiltinTemplates() {
    final existingIds = state.templates.map((t) => t.id).toSet();
    final missing = EventAxisState.builtinTemplates
        .where((t) => !existingIds.contains(t.id))
        .toList(growable: false);
    if (missing.isEmpty) return;
    _saveTemplatesWithHistory(<ChainTemplate>[
      ...state.templates,
      ...missing,
    ], '恢复默认内置模板');
  }

  /// 向指定模板末尾新增一个结构化节点并记录历史。
  bool addTemplateNode(String templateId, ChainTemplateNode node) {
    final trimmed = node.title.trim();
    if (trimmed.isEmpty) return false;
    final idx = state.templates.indexWhere((t) => t.id == templateId);
    if (idx < 0) return false;
    final target = state.templates[idx];
    final cleanNode = node.copyWith(title: trimmed);

    final next = List<ChainTemplate>.from(state.templates);
    next[idx] = target.copyWith(
      nodes: <ChainTemplateNode>[...target.nodes, cleanNode],
    );
    _saveTemplatesWithHistory(
      next,
      '在「${target.name}」新增节点「${cleanNode.title}」',
    );
    return true;
  }

  /// 更新指定模板中某个下标位置的节点并记录历史。
  bool updateTemplateNode(
    String templateId,
    int nodeIndex,
    ChainTemplateNode node,
  ) {
    final trimmed = node.title.trim();
    if (trimmed.isEmpty) return false;
    final idx = state.templates.indexWhere((t) => t.id == templateId);
    if (idx < 0) return false;
    final target = state.templates[idx];
    if (nodeIndex < 0 || nodeIndex >= target.nodes.length) return false;

    final oldNode = target.nodes[nodeIndex];
    final cleanNode = node.copyWith(title: trimmed);
    final nextNodes = List<ChainTemplateNode>.from(target.nodes);
    nextNodes[nodeIndex] = cleanNode;

    final nextTemplates = List<ChainTemplate>.from(state.templates);
    nextTemplates[idx] = target.copyWith(nodes: nextNodes);
    final summary = oldNode.title != cleanNode.title
        ? '修改「${target.name}」节点「${oldNode.title}」→「${cleanNode.title}」'
        : '更新「${target.name}」节点「${cleanNode.title}」';
    _saveTemplatesWithHistory(nextTemplates, summary);
    return true;
  }

  /// 删除指定模板中的某条节点并记录历史。
  bool deleteTemplateNode(String templateId, int nodeIndex) {
    final idx = state.templates.indexWhere((t) => t.id == templateId);
    if (idx < 0) return false;
    final target = state.templates[idx];
    if (nodeIndex < 0 || nodeIndex >= target.nodes.length) return false;

    final nextNodes = List<ChainTemplateNode>.from(target.nodes);
    final removed = nextNodes.removeAt(nodeIndex);
    final nextTemplates = List<ChainTemplate>.from(state.templates);
    nextTemplates[idx] = target.copyWith(nodes: nextNodes);
    _saveTemplatesWithHistory(
      nextTemplates,
      '从「${target.name}」删除节点「${removed.title}」',
    );
    return true;
  }

  /// 拖拽调整模板内节点顺序并记录历史（适配 `onReorderItem` 已修正索引）。
  bool reorderTemplateNodes(String templateId, int oldIndex, int newIndex) {
    final idx = state.templates.indexWhere((t) => t.id == templateId);
    if (idx < 0) return false;
    final target = state.templates[idx];
    if (oldIndex < 0 || oldIndex >= target.nodes.length) return false;
    final targetIndex = newIndex.clamp(0, target.nodes.length - 1);
    if (targetIndex == oldIndex) return false;

    final nextNodes = List<ChainTemplateNode>.from(target.nodes);
    final moved = nextNodes.removeAt(oldIndex);
    nextNodes.insert(targetIndex, moved);
    final nextTemplates = List<ChainTemplate>.from(state.templates);
    nextTemplates[idx] = target.copyWith(nodes: nextNodes);
    _saveTemplatesWithHistory(
      nextTemplates,
      '调整「${target.name}」节点顺序（「${moved.title}」）',
    );
    return true;
  }

  /// 撤回至某条历史记录操作之前的模板快照。
  TemplateHistoryEntry? restoreTemplateHistory(String historyId) {
    final idx = state.templateHistory.indexWhere((h) => h.id == historyId);
    if (idx < 0) return null;
    final entry = state.templateHistory[idx];
    final remainingHistory = state.templateHistory
        .sublist(idx + 1)
        .toList(growable: false);
    _save(
      state.copyWith(
        templates: entry.snapshot,
        templateHistory: remainingHistory,
      ),
    );
    return entry;
  }

  /// 记住「替换 / 追加确认框不再提示」偏好。
  void setSkipTemplateApplyConfirm(bool skip) {
    if (state.skipTemplateApplyConfirm == skip) return;
    _save(state.copyWith(skipTemplateApplyConfirm: skip));
  }

  /// 根据模板节点的起止分钟匹配最合适的活跃时段 ID。
  static String? _matchPeriodSlotIdForRange(
    int startMinutes,
    int endMinutes,
    List<PeriodSlot> slots,
  ) {
    if (slots.isEmpty) return null;
    final mid = ((startMinutes + endMinutes) ~/ 2).clamp(
      0,
      AppConstants.minutesPerDay - 1,
    );
    final probe = DateTime(2000, 1, 1, mid ~/ 60, mid % 60);
    return matchPeriodSlotOrNull(probe, slots)?.id;
  }

  /// 套用模板到指定日期，返回修改前的旧骨架快照（用于 3 秒撤销）。
  ChainDayData? applyTemplate(
    DateTime day,
    String templateId, {
    required bool replace,
  }) {
    final tpl = state.templates.where((t) => t.id == templateId).firstOrNull;
    if (tpl == null) return null;
    final key = formatAxisDateKey(day);
    final previousSnapshot = state.chainDays[key];
    final activeSlots = state.activePeriodSlots;
    final newNodes = tpl.nodes
        .map(
          (n) => TriggerNode(
            id: _uuid.v4(),
            title: n.title,
            colorArgb: n.colorArgb,
            iconIndex: n.iconIndex,
            periodSlotId: n.hasTimeRange
                ? (_matchPeriodSlotIdForRange(
                        n.startMinutes!,
                        n.endMinutes!,
                        activeSlots,
                      ) ??
                      inferPeriodSlotIdForTrigger(n.title, activeSlots))
                : inferPeriodSlotIdForTrigger(n.title, activeSlots),
          ),
        )
        .toList(growable: false);

    final nextData = replace || previousSnapshot == null
        ? ChainDayData(
            dateKey: key,
            inheritedFromDateKey: null,
            nodes: newNodes,
          )
        : previousSnapshot.copyWith(
            clearInheritedFrom: true,
            nodes: <TriggerNode>[...previousSnapshot.nodes, ...newNodes],
          );
    _updateDay(day, nextData);
    return previousSnapshot;
  }

  /// 为「时段」视图新建事件计算落在同一天内的起止时间。
  static ({DateTime start, DateTime end}) buildPeriodEventRange(
    DateTime day,
    DayPeriod period,
    int durationMinutes, {
    int? hour,
    int? minute,
    int existingCountInPeriod = 0,
  }) {
    final baseHour = hour ?? period.defaultHour;
    final baseMinute = minute ?? ((existingCountInPeriod * 30) % 60);
    final hourShift = minute == null ? (existingCountInPeriod * 30) ~/ 60 : 0;
    final maxHour = period == DayPeriod.morning
        ? 11
        : (period == DayPeriod.afternoon ? 17 : 23);
    final clampedHour = (baseHour + hourShift).clamp(
      period == DayPeriod.morning
          ? 6
          : (period == DayPeriod.afternoon ? 12 : 18),
      maxHour,
    );
    return clampSameDayRange(
      day,
      clampedHour,
      baseMinute,
      durationMinutes.clamp(AppConstants.minEventMinutes, 120),
    );
  }

  /// 根据触发点名称关键词推断默认所属时段 ID（无活跃时段时返回 null）。
  static String? inferPeriodSlotIdForTrigger(
    String title,
    List<PeriodSlot> slots,
  ) {
    if (slots.isEmpty) return null;
    final sorted = List<PeriodSlot>.from(slots)
      ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
    final text = title.trim();
    if (text.isEmpty) return null;

    PeriodSlot? pickByBucket(int bucket) {
      if (bucket == 0) {
        return sorted.where((s) => s.id == 'period-morning').firstOrNull ??
            sorted.where((s) => s.startMinutes < 720).firstOrNull ??
            sorted.first;
      }
      if (bucket == 1) {
        return sorted.where((s) => s.id == 'period-afternoon').firstOrNull ??
            sorted
                .where((s) => s.startMinutes >= 720 && s.startMinutes < 1080)
                .firstOrNull ??
            sorted[(sorted.length / 2).floor().clamp(0, sorted.length - 1)];
      }
      return sorted.where((s) => s.id == 'period-evening').firstOrNull ??
          sorted.where((s) => s.startMinutes >= 1080).firstOrNull ??
          sorted.last;
    }

    const morningHints = <String>[
      '早',
      '起床',
      '晨',
      '上午',
      '工位',
      '书房',
      '自然醒',
      '早午',
    ];
    const afternoonHints = <String>['午饭', '午休', '下午', '深潜', '出门', '午后'];
    const eveningHints = <String>['晚', '回家', '洗澡', '睡前', '复盘', '夜'];

    if (morningHints.any(text.contains)) return pickByBucket(0)?.id;
    if (afternoonHints.any(text.contains)) return pickByBucket(1)?.id;
    if (eveningHints.any(text.contains)) return pickByBucket(2)?.id;
    return null;
  }

  /// 过滤出真正设定了具体时刻、可画在 24h 刻度轴上的日程。
  static List<Event> scheduledEventsForDay(
    List<Event> dayEvents,
    EventAxisState axisState,
  ) => dayEvents
      .where((e) => axisState.explicitTimedEventIds.contains(e.id))
      .toList(growable: false);

  /// 过滤出尚未定具体时刻（等待排入刻度轴）的清单日程。
  static List<Event> unscheduledEventsForDay(
    List<Event> dayEvents,
    EventAxisState axisState,
  ) => dayEvents
      .where((e) => !axisState.explicitTimedEventIds.contains(e.id))
      .toList(growable: false);

  /// 查找指定事件当日所属的行为链触发点节点。
  static TriggerNode? findTriggerNodeForEvent(
    String eventId,
    ChainDayData dayData,
  ) {
    for (final node in dayData.activeNodes) {
      if (node.eventIds.contains(eventId)) return node;
    }
    for (final node in dayData.nodes) {
      if (node.eventIds.contains(eventId)) return node;
    }
    return null;
  }

  /// 为待排程任务计算一个尽量避开已有已排程块的智能建议时刻区间。
  static ({DateTime start, DateTime end}) suggestScheduleRange(
    DateTime day,
    Event event,
    List<Event> scheduledEvents,
    List<PeriodSlot> slots,
    int defaultDurationMinutes,
    DateTime now,
  ) {
    final slot = matchPeriodSlot(event.startTime, slots);
    final rawDuration = event.duration.inMinutes;
    final duration =
        (rawDuration >= AppConstants.minEventMinutes && rawDuration <= 180)
        ? rawDuration
        : defaultDurationMinutes.clamp(AppConstants.minEventMinutes, 120);
    final slotStart = slot.startMinutes.clamp(
      0,
      AppConstants.minutesPerDay - AppConstants.minEventMinutes - 1,
    );
    final slotEnd = slot.endMinutes.clamp(
      slotStart + duration,
      AppConstants.minutesPerDay - 1,
    );

    final dayStart = DateTime(day.year, day.month, day.day);
    final isToday =
        day.year == now.year && day.month == now.month && day.day == now.day;
    var candidateStart = slotStart;
    if (isToday) {
      final nowMins = now.hour * 60 + now.minute;
      final roundedNextHalf = ((nowMins + 29) ~/ 30) * 30;
      if (roundedNextHalf >= slotStart &&
          roundedNextHalf + duration <= slotEnd) {
        candidateStart = roundedNextHalf;
      }
    }

    final occupied = <({int start, int end})>[
      for (final other in scheduledEvents)
        if (other.id != event.id)
          (
            start: other.startTime.difference(dayStart).inMinutes,
            end: other.endTime.difference(dayStart).inMinutes,
          ),
    ];

    bool overlaps(int startMin, int endMin) {
      for (final other in occupied) {
        if (other.start < endMin && other.end > startMin) {
          return true;
        }
      }
      return false;
    }

    var chosenStart = candidateStart;
    var foundFree = false;
    for (int m = candidateStart; m + duration <= slotEnd; m += 30) {
      if (!overlaps(m, m + duration)) {
        chosenStart = m;
        foundFree = true;
        break;
      }
    }
    if (!foundFree) {
      for (
        int m = slotStart;
        m < candidateStart && m + duration <= slotEnd;
        m += 30
      ) {
        if (!overlaps(m, m + duration)) {
          chosenStart = m;
          foundFree = true;
          break;
        }
      }
    }
    return clampSameDayRange(
      day,
      chosenStart ~/ 60,
      chosenStart % 60,
      duration,
    );
  }

  void togglePeriodSlotCollapsed(String slotId) {
    final next = Set<String>.from(state.collapsedPeriodSlotIds);
    if (!next.add(slotId)) {
      next.remove(slotId);
    }
    _save(state.copyWith(collapsedPeriodSlotIds: next));
  }

  static bool _prefersAfterPeriod(String title) {
    const afterHints = <String>['睡前', '复盘', '夜', '晚饭', '洗澡'];
    return afterHints.any(title.contains);
  }

  static List<String> _insertKeyIntoOrder(
    List<String> order,
    String key, {
    String? periodSlotId,
    required String title,
    required bool afterPeriod,
  }) {
    final copy = List<String>.from(order);
    if (copy.contains(key)) return copy;
    if (periodSlotId != null && periodSlotId.isNotEmpty) {
      final pIdx = copy.indexOf('p:$periodSlotId');
      if (pIdx >= 0) {
        copy.insert(afterPeriod ? pIdx + 1 : pIdx, key);
        return copy;
      }
    }
    copy.add(key);
    return copy;
  }

  /// 解析当日统一节点流（带按状态版本号记忆化，避免单帧多组件重复组装与正则剥离）。
  List<UnifiedFlowNode> resolveUnifiedFlowNodes(DateTime day) {
    _syncCaches();
    final dayKey = formatAxisDateKey(day);
    final cached = _unifiedNodesCache[dayKey];
    if (cached != null) return cached;

    final activePeriods = state.activePeriodSlots;
    final activeTriggers = resolveDay(day).activeNodes;
    final periodItems = <UnifiedFlowNode>[
      for (final slot in activePeriods) UnifiedFlowNode.period(slot),
    ];
    final triggerItems = <UnifiedFlowNode>[
      for (final node in activeTriggers) UnifiedFlowNode.trigger(node),
    ];

    final byOrderKey = <String, UnifiedFlowNode>{
      for (final item in periodItems) item.orderKey: item,
      for (final item in triggerItems) item.orderKey: item,
    };

    final result = <UnifiedFlowNode>[];
    final placedKeys = <String>{};

    if (state.unifiedNodeOrder.isNotEmpty) {
      for (final key in state.unifiedNodeOrder) {
        final item = byOrderKey[key];
        if (item != null && placedKeys.add(item.orderKey)) {
          result.add(item);
        }
      }
    }

    for (final pItem in periodItems) {
      if (!placedKeys.add(pItem.orderKey)) continue;
      final slot = pItem.periodSlot!;
      var insertAt = result.length;
      for (int i = 0; i < result.length; i++) {
        final existingSlot = result[i].periodSlot;
        if (existingSlot != null &&
            existingSlot.startMinutes > slot.startMinutes) {
          insertAt = i;
          break;
        }
      }
      result.insert(insertAt, pItem);
    }

    for (final tItem in triggerItems) {
      if (!placedKeys.add(tItem.orderKey)) continue;
      final trig = tItem.triggerNode!;
      final inferredSlotId =
          (trig.periodSlotId != null && trig.periodSlotId!.isNotEmpty)
          ? trig.periodSlotId
          : inferPeriodSlotIdForTrigger(trig.title, activePeriods);
      if (inferredSlotId != null) {
        final pIdx = result.indexWhere(
          (n) => n.isPeriod && n.periodSlot!.id == inferredSlotId,
        );
        if (pIdx >= 0) {
          final insertIdx = _prefersAfterPeriod(trig.title) ? pIdx + 1 : pIdx;
          result.insert(insertIdx, tItem);
          continue;
        }
      }
      result.add(tItem);
    }

    final unmodifiable = List<UnifiedFlowNode>.unmodifiable(result);
    _unifiedNodesCache[dayKey] = unmodifiable;
    return unmodifiable;
  }

  /// 在统一节点流中调整任意时间段或触发器的前后顺序并持久化。
  void reorderUnifiedNodes(DateTime day, int oldIndex, int newIndex) {
    final current = List<UnifiedFlowNode>.of(resolveUnifiedFlowNodes(day));
    if (oldIndex < 0 || oldIndex >= current.length) return;
    final targetIndex = newIndex.clamp(0, current.length - 1);
    if (targetIndex == oldIndex) return;

    final moved = current.removeAt(oldIndex);
    current.insert(targetIndex, moved);
    final nextOrder = current.map((n) => n.orderKey).toList(growable: false);

    final reorderedActivePeriods = <PeriodSlot>[
      for (final n in current)
        if (n.isPeriod) n.periodSlot!,
    ];
    final archivedPeriods = state.archivedPeriodSlots;
    final nextPeriodSlots = <PeriodSlot>[
      ...reorderedActivePeriods,
      ...archivedPeriods,
    ];

    final dayData = _readOrInitDay(day);
    final reorderedActiveTriggers = <TriggerNode>[
      for (final n in current)
        if (n.isTrigger) n.triggerNode!,
    ];
    final archivedTriggers = dayData.archivedNodes;
    final key = formatAxisDateKey(day);
    final nextDays = Map<String, ChainDayData>.from(state.chainDays)
      ..[key] = dayData.copyWith(
        nodes: <TriggerNode>[...reorderedActiveTriggers, ...archivedTriggers],
      );

    _save(
      state.copyWith(
        unifiedNodeOrder: nextOrder,
        periodSlots: nextPeriodSlots,
        chainDays: nextDays,
      ),
    );
  }

  /// 节点内事件稳定排序：凡带显式时刻的日程严格按时间升序排在前，无时刻日程排在后并保持原有顺序。
  static List<Event> sortNodeEvents(
    List<Event> items,
    EventAxisState axisState,
  ) {
    if (items.length <= 1) return List<Event>.from(items);
    final timed = <({Event event, int minute, int idx})>[];
    final untimed = <Event>[];
    final explicitIds = axisState.explicitTimedEventIds;
    for (int i = 0; i < items.length; i++) {
      final ev = items[i];
      if (explicitIds.contains(ev.id)) {
        timed.add((
          event: ev,
          minute: ev.startTime.hour * 60 + ev.startTime.minute,
          idx: i,
        ));
      } else {
        untimed.add(ev);
      }
    }
    if (timed.isEmpty) return untimed;
    if (timed.length > 1) {
      timed.sort((a, b) {
        if (a.minute != b.minute) return a.minute.compareTo(b.minute);
        final cmp = a.event.startTime.compareTo(b.event.startTime);
        return cmp != 0 ? cmp : a.idx.compareTo(b.idx);
      });
    }
    return <Event>[
      for (final entry in timed) entry.event,
      ...untimed,
    ];
  }

  /// 将当日事件按统一节点流分组，并对每个节点执行时间升序排序：
  /// 1. 已绑定到活跃触发器的事件归入对应触发器；
  /// 2. 其余事件（含刻度轴新建的带时刻日程）按时间匹配归入时段节点。
  static Map<String, List<Event>> groupEventsByUnifiedNodes(
    List<Event> dayEvents,
    List<UnifiedFlowNode> nodes,
    EventAxisState axisState,
  ) {
    final grouped = <String, List<Event>>{
      for (final node in nodes) node.nodeKey: <Event>[],
    };
    final eventsById = <String, Event>{for (final ev in dayEvents) ev.id: ev};
    final assignedIds = <String>{};

    for (final node in nodes) {
      if (!node.isTrigger) continue;
      final trig = node.triggerNode!;
      final bucket = grouped[node.nodeKey]!;
      for (final evId in trig.eventIds) {
        final ev = eventsById[evId];
        if (ev != null && assignedIds.add(ev.id)) {
          bucket.add(ev);
        }
      }
    }

    final activePeriods = <PeriodSlot>[
      for (final node in nodes)
        if (node.isPeriod) node.periodSlot!,
    ];
    if (activePeriods.isNotEmpty) {
      for (final ev in dayEvents) {
        if (assignedIds.contains(ev.id)) continue;
        final matched = matchPeriodSlot(ev.startTime, activePeriods);
        grouped['p:${matched.id}']?.add(ev);
      }
    }

    for (final key in grouped.keys) {
      final bucket = grouped[key]!;
      if (bucket.length > 1) {
        grouped[key] = sortNodeEvents(bucket, axisState);
      }
    }
    return grouped;
  }

  /// 为「行为链」节点内新建动作计算合理的时间位置，保证切回刻度时间轴或时段时自然分布。
  static ({DateTime start, DateTime end}) buildChainEventRange(
    DateTime day,
    int nodeIndex,
    int totalNodes,
    int eventIndexInNode,
    int durationMinutes,
  ) {
    final spanCount = totalNodes <= 1 ? 1 : totalNodes - 1;
    final ratio = totalNodes <= 1 ? 0.15 : (nodeIndex / spanCount);
    final startHour = (8 + (ratio * 13).round()).clamp(7, 22);
    final startMinute = (eventIndexInNode * 20) % 60;
    final extraHour = (eventIndexInNode * 20) ~/ 60;
    return clampSameDayRange(
      day,
      (startHour + extraHour).clamp(7, 23),
      startMinute,
      durationMinutes.clamp(AppConstants.minEventMinutes, 120),
    );
  }
}

final eventAxisProvider = NotifierProvider<EventAxisNotifier, EventAxisState>(
  EventAxisNotifier.new,
);

/// 按 `YYYY-MM-DD` 日期键派生的 `eventId -> 触发点标题` O(1) 映射，
/// 避免时间轴上每个 `EventBlock` 各自在 selector 内 O(T×E) 扫描与重复分配 `activeNodes`。
final dayTriggerTitleMapProvider = Provider.autoDispose
    .family<Map<String, String>, String>((ref, dateKey) {
      final dayData = ref.watch(
        eventAxisProvider.select((s) => s.chainDays[dateKey]),
      );
      if (dayData == null) return const <String, String>{};
      final activeNodes = dayData.activeNodes;
      if (activeNodes.isEmpty) return const <String, String>{};
      final map = <String, String>{};
      for (final node in activeNodes) {
        for (final eventId in node.eventIds) {
          map.putIfAbsent(eventId, () => node.title);
        }
      }
      return Map<String, String>.unmodifiable(map);
    });
