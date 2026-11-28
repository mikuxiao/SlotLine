import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/constants/app_constants.dart';
import '../data/models/event_axis_models.dart';
import '../data/models/event_model.dart';
import '../data/models/settings_model.dart';
import 'providers.dart';

/// 当前主视图模式（刻度时间轴 / 时段 / 行为链），持久化至 SharedPreferences。
class TimelineViewModeNotifier extends Notifier<TimelineViewMode> {
  static const _prefKey = '${AppSettings.keyPrefix}timelineViewMode';

  @override
  TimelineViewMode build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return TimelineViewMode.fromStorageKey(prefs.getString(_prefKey));
  }

  Future<void> setMode(TimelineViewMode mode) async {
    if (state == mode) return;
    state = mode;
    await ref
        .read(sharedPreferencesProvider)
        .setString(_prefKey, mode.storageKey);
  }
}

final timelineViewModeProvider =
    NotifierProvider<TimelineViewModeNotifier, TimelineViewMode>(
      TimelineViewModeNotifier.new,
    );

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

/// 当前激活的节点分类 ID：`null` 代表「全部日程」，[NodeCategory.uncategorizedId] 代表「未归类」。
final activeNodeCategoryProvider = StateProvider<String?>((ref) => null);

/// 当前在「时段」视图聚焦的时段 ID：`null` 代表展示全部时段。
final activePeriodSlotIdProvider = StateProvider<String?>((ref) => null);

/// 当前在「行为链」视图聚焦的触发点节点 ID：`null` 代表全部触发点，非空代表单个 [TriggerNode.id]。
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
  static const _uuid = Uuid();

  @override
  EventAxisState build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return EventAxisState.fromJsonString(prefs.getString(_prefKey));
  }

  void _save(EventAxisState next) {
    state = next;
    ref.read(sharedPreferencesProvider).setString(_prefKey, next.toJsonString());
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
    if (!nextDone.add(eventId)) {
      nextDone.remove(eventId);
    }
    _save(state.copyWith(doneEventIds: nextDone));
  }

  void setEventDone(String eventId, bool done) {
    final nextDone = Set<String>.from(state.doneEventIds);
    final changed = done ? nextDone.add(eventId) : nextDone.remove(eventId);
    if (!changed) return;
    _save(state.copyWith(doneEventIds: nextDone));
  }

  /// 纯只读解析：若目标日尚未建立骨架，则向上查找最近一个有触发点的历史日并派生骨架预览。
  ChainDayData resolveDay(DateTime day) {
    final key = formatAxisDateKey(day);
    final existing = state.chainDays[key];
    if (existing != null) return existing;
    return _inheritFromPrevious(key) ?? ChainDayData(dateKey: key);
  }

  static final _inheritedIdPrefix = RegExp(r'^inh:\d{4}-\d{2}-\d{2}:');

  static String _inheritedNodeId(String targetKey, String sourceNodeId) {
    final baseId = sourceNodeId.replaceFirst(_inheritedIdPrefix, '');
    return 'inh:$targetKey:$baseId';
  }

  ChainDayData? _inheritFromPrevious(String targetKey) {
    final earlierKeys =
        state.chainDays.keys
            .where((k) => k.compareTo(targetKey) < 0)
            .toList(growable: false)
          ..sort((a, b) => b.compareTo(a));
    for (final k in earlierKeys) {
      final candidate = state.chainDays[k];
      final activeNodes = candidate?.activeNodes ?? const <TriggerNode>[];
      if (activeNodes.isNotEmpty) {
        return ChainDayData(
          dateKey: targetKey,
          inheritedFromDateKey: k,
          nodes: activeNodes
              .map(
                (n) => TriggerNode(
                  id: _inheritedNodeId(targetKey, n.id),
                  title: n.title,
                  colorArgb: n.colorArgb,
                ),
              )
              .toList(growable: false),
        );
      }
    }
    return null;
  }

  ChainDayData _ensureDayData(DateTime day) {
    final key = formatAxisDateKey(day);
    final existing = state.chainDays[key];
    if (existing != null) return existing;
    final resolved = _inheritFromPrevious(key) ?? ChainDayData(dateKey: key);
    final nextDays = Map<String, ChainDayData>.from(state.chainDays)
      ..[key] = resolved;
    _save(state.copyWith(chainDays: nextDays));
    return resolved;
  }

  void _updateDay(DateTime day, ChainDayData updated) {
    final key = formatAxisDateKey(day);
    final nextDays = Map<String, ChainDayData>.from(state.chainDays)
      ..[key] = updated;
    _save(state.copyWith(chainDays: nextDays));
  }

  /// 添加新触发点节点（可选指定插入索引与卡片颜色），返回新建的节点实例。
  TriggerNode addTrigger(
    DateTime day,
    String title, {
    int? index,
    int? colorArgb,
  }) {
    final current = _ensureDayData(day);
    final node = TriggerNode(
      id: _uuid.v4(),
      title: title.trim(),
      colorArgb: colorArgb,
    );
    final nextNodes = List<TriggerNode>.from(current.nodes);
    final insertAt = (index ?? nextNodes.length).clamp(0, nextNodes.length);
    nextNodes.insert(insertAt, node);
    _updateDay(day, current.copyWith(nodes: nextNodes));
    return node;
  }

  /// 更新触发点名称及可选节点颜色。
  void updateTrigger(
    DateTime day,
    String nodeId, {
    required String title,
    int? colorArgb,
  }) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    final current = _ensureDayData(day);
    final nextNodes = current.nodes
        .map(
          (n) => n.id == nodeId
              ? n.copyWith(title: trimmed, colorArgb: colorArgb ?? n.colorArgb)
              : n,
        )
        .toList(growable: false);
    _updateDay(day, current.copyWith(nodes: nextNodes));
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
    final safeEnd = endMinutes.clamp(safeStart + 30, AppConstants.minutesPerDay);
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
    _save(state.copyWith(periodSlots: next));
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
    final safeEnd = endMinutes.clamp(safeStart + 30, AppConstants.minutesPerDay);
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
    _save(state.copyWith(periodSlots: next));
  }

  /// 删除指定时段（至少保留 1 个活跃时段以免空屏；允许直接删除已归档时段）。
  bool deletePeriodSlot(String slotId) {
    final target = state.periodSlots.where((p) => p.id == slotId).firstOrNull;
    if (target == null) return false;
    final activeCount = state.periodSlots.where((p) => !p.archived).length;
    if (!target.archived && activeCount <= 1) return false;
    final next = state.periodSlots
        .where((p) => p.id != slotId)
        .toList(growable: false);
    _save(state.copyWith(periodSlots: next));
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

  /// 归档或恢复指定时段（至少保留 1 个活跃时段，归档失败返回 false）。
  bool setPeriodSlotArchived(String slotId, bool archived) {
    final target = state.periodSlots.where((p) => p.id == slotId).firstOrNull;
    if (target == null) return false;
    if (archived && !target.archived) {
      final activeCount = state.periodSlots.where((p) => !p.archived).length;
      if (activeCount <= 1) return false;
    }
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

  /// 根据事件开始时间匹配对应的动态时段（重叠时优先时间跨度更精准者）。
  static PeriodSlot matchPeriodSlot(DateTime time, List<PeriodSlot> slots) {
    final list = slots.isEmpty ? EventAxisState.defaultPeriodSlots : slots;
    final mins = time.hour * 60 + time.minute;
    PeriodSlot? matched;
    var bestSpan = AppConstants.minutesPerDay + 1;
    for (final slot in list) {
      if (mins >= slot.startMinutes && mins < slot.endMinutes) {
        final span = slot.endMinutes - slot.startMinutes;
        if (span < bestSpan) {
          bestSpan = span;
          matched = slot;
        }
      }
    }
    if (matched != null) return matched;
    final sorted = List<PeriodSlot>.from(list)
      ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
    if (mins < sorted.first.startMinutes) return sorted.first;
    return sorted.last;
  }

  /// 为指定动态时段计算新建事件的合理同日时间区间。
  static ({DateTime start, DateTime end}) buildSlotEventRange(
    DateTime day,
    PeriodSlot slot,
    int durationMinutes, {
    int existingCountInSlot = 0,
  }) {
    final safeStart = slot.startMinutes.clamp(0, AppConstants.minutesPerDay - 30);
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
    final current = _ensureDayData(day);
    final nextNodes = current.nodes
        .map((n) => n.id == nodeId ? n.copyWith(title: trimmed) : n)
        .toList(growable: false);
    _updateDay(day, current.copyWith(nodes: nextNodes));
  }

  TriggerNode? deleteTrigger(DateTime day, String nodeId) {
    final current = _ensureDayData(day);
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
    final current = _ensureDayData(day);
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
    final current = _ensureDayData(day);
    final active = current.nodes.where((n) => !n.archived).toList();
    final archived = current.nodes
        .where((n) => n.archived)
        .toList(growable: false);
    if (oldIndex < 0 || oldIndex >= active.length) return;
    final targetIndex = newIndex.clamp(0, active.length - 1);
    if (targetIndex == oldIndex) return;
    final moved = active.removeAt(oldIndex);
    active.insert(targetIndex, moved);
    _updateDay(day, current.copyWith(nodes: <TriggerNode>[...active, ...archived]));
  }

  /// 归档或恢复当日指定触发点节点。
  bool setTriggerArchived(DateTime day, String nodeId, bool archived) {
    final current = _ensureDayData(day);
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
    final current = _ensureDayData(day);
    final nextNodes = current.nodes
        .map((n) => n.id == nodeId ? n.copyWith(colorArgb: colorArgb) : n)
        .toList(growable: false);
    _updateDay(day, current.copyWith(nodes: nextNodes));
  }

  void toggleCollapsed(DateTime day, String nodeId) {
    final current = _ensureDayData(day);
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

  void bindEventToNode(DateTime day, String nodeId, String eventId) {
    final current = _ensureDayData(day);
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

  void unbindEvent(DateTime day, String eventId) {
    final key = formatAxisDateKey(day);
    final current = state.chainDays[key];
    final nextTimed = Set<String>.from(state.explicitTimedEventIds)
      ..remove(eventId);
    final nextDurations = Map<String, int>.from(state.explicitDurationMinutes)
      ..remove(eventId);
    final nextDone = Set<String>.from(state.doneEventIds)..remove(eventId);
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
      state.copyWith(
        nodeCategories: nextCats,
        eventCategoryIds: nextEventCats,
      ),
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

  /// 支持多选后批量将一组动作移入目标触发点，并自动展开目标触发点。
  void moveEventsToNode(
    DateTime day,
    String toNodeId,
    Iterable<String> eventIds,
  ) {
    final moveList = eventIds.toSet();
    if (moveList.isEmpty) return;
    final current = _ensureDayData(day);
    final orderedToAdd = <String>[];
    for (final n in current.nodes) {
      for (final id in n.eventIds) {
        if (moveList.contains(id) && !orderedToAdd.contains(id)) {
          orderedToAdd.add(id);
        }
      }
    }
    for (final id in eventIds) {
      if (moveList.contains(id) && !orderedToAdd.contains(id)) {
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
    final current = _ensureDayData(day);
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
    final current = _ensureDayData(day);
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

  ChainTemplate? saveCurrentAsTemplate(DateTime day, String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final nodes = resolveDay(day).activeNodes;
    if (nodes.isEmpty) return null;
    final tpl = ChainTemplate(
      id: _uuid.v4(),
      name: trimmed,
      builtin: false,
      triggers: nodes.map((n) => n.title).toList(growable: false),
    );
    _save(state.copyWith(templates: <ChainTemplate>[tpl, ...state.templates]));
    return tpl;
  }

  void deleteTemplate(String templateId) {
    final next = state.templates
        .where((t) => t.id != templateId || t.builtin)
        .toList(growable: false);
    _save(state.copyWith(templates: next));
  }

  /// 套用模板到指定日期，返回修改前的旧骨架快照（用于 3 秒撤销）。
  ChainDayData? applyTemplate(
    DateTime day,
    String templateId, {
    required bool replace,
  }) {
    final tpl = state.templates
        .where((t) => t.id == templateId)
        .firstOrNull;
    if (tpl == null) return null;
    final key = formatAxisDateKey(day);
    final previousSnapshot = state.chainDays[key];
    final newNodes = tpl.triggers
        .map((title) => TriggerNode(id: _uuid.v4(), title: title))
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
      period == DayPeriod.morning ? 6 : (period == DayPeriod.afternoon ? 12 : 18),
      maxHour,
    );
    return clampSameDayRange(
      day,
      clampedHour,
      baseMinute,
      durationMinutes.clamp(AppConstants.minEventMinutes, 120),
    );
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

final eventAxisProvider =
    NotifierProvider<EventAxisNotifier, EventAxisState>(
      EventAxisNotifier.new,
    );
