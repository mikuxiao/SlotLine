import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/constants/app_constants.dart';
import '../data/models/event_axis_models.dart';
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

  bool isUntimed(String eventId) => state.untimedEventIds.contains(eventId);

  void setEventUntimed(String eventId, bool untimed) {
    final nextUntimed = Set<String>.from(state.untimedEventIds);
    final changed = untimed
        ? nextUntimed.add(eventId)
        : nextUntimed.remove(eventId);
    if (!changed) return;
    _save(state.copyWith(untimedEventIds: nextUntimed));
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

  ChainDayData? _inheritFromPrevious(String targetKey) {
    final earlierKeys =
        state.chainDays.keys
            .where((k) => k.compareTo(targetKey) < 0)
            .toList(growable: false)
          ..sort((a, b) => b.compareTo(a));
    for (final k in earlierKeys) {
      final candidate = state.chainDays[k];
      if (candidate != null && candidate.nodes.isNotEmpty) {
        return ChainDayData(
          dateKey: targetKey,
          inheritedFromDateKey: k,
          nodes: candidate.nodes
              .map((n) => TriggerNode(id: _uuid.v4(), title: n.title))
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

  /// 添加新触发点节点（可选指定插入索引），返回新建的节点实例。
  TriggerNode addTrigger(DateTime day, String title, {int? index}) {
    final current = _ensureDayData(day);
    final node = TriggerNode(id: _uuid.v4(), title: title.trim());
    final nextNodes = List<TriggerNode>.from(current.nodes);
    final insertAt = (index ?? nextNodes.length).clamp(0, nextNodes.length);
    nextNodes.insert(insertAt, node);
    _updateDay(day, current.copyWith(nodes: nextNodes));
    return node;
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

  void unbindEvent(DateTime day, String eventId) {
    final key = formatAxisDateKey(day);
    final current = state.chainDays[key];
    final nextUntimed = Set<String>.from(state.untimedEventIds)
      ..remove(eventId);
    final nextDone = Set<String>.from(state.doneEventIds)..remove(eventId);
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
        untimedEventIds: nextUntimed,
        doneEventIds: nextDone,
      ),
    );
  }

  void moveEventToNode(
    DateTime day,
    String? fromNodeId,
    String toNodeId,
    String eventId,
  ) {
    bindEventToNode(day, toNodeId, eventId);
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
    final nodes = resolveDay(day).nodes;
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
