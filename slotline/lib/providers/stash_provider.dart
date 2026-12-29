import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/coalesced_prefs_writer.dart';
import '../core/utils/time_utils.dart';
import '../data/models/event_json.dart';
import '../data/models/event_model.dart';
import '../data/models/settings_model.dart';
import 'providers.dart';

/// 暂存在悬浮面板中的日程条目，支持跨天、跨节点、重启后持久留存。
@immutable
class StashedEvent {
  const StashedEvent({
    required this.event,
    required this.hadExplicitTime,
    this.explicitDurationMinutes,
    required this.stashedAt,
  });

  final Event event;
  final bool hadExplicitTime;
  final int? explicitDurationMinutes;
  final DateTime stashedAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'event': EventJsonCodec.eventToJson(event),
    'hadExplicitTime': hadExplicitTime,
    if (explicitDurationMinutes != null)
      'explicitDurationMinutes': explicitDurationMinutes,
    'stashedAt': TimeUtils.wallClockIso(stashedAt),
  };

  static StashedEvent? fromJson(Object? raw) {
    if (raw is! Map) return null;
    try {
      final map = raw.cast<String, Object?>();
      final eventRaw = map['event'];
      if (eventRaw is! Map) return null;
      final event = EventJsonCodec.eventFromJson(
        eventRaw.cast<String, Object?>(),
      );
      final stashedAtRaw = map['stashedAt'];
      final stashedAt = stashedAtRaw is String
          ? TimeUtils.parseWallClock(stashedAtRaw)
          : DateTime.now();
      final durationRaw = map['explicitDurationMinutes'];
      return StashedEvent(
        event: event,
        hadExplicitTime: map['hadExplicitTime'] == true,
        explicitDurationMinutes: durationRaw is int ? durationRaw : null,
        stashedAt: stashedAt,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 悬浮暂存面板状态管理（持久化至 SharedPreferences，合批防抖落盘）。
class StashNotifier extends Notifier<List<StashedEvent>> {
  static const _prefKey = '${AppSettings.keyPrefix}stashed_events_v1';

  CoalescedPrefsWriter? _writer;

  @override
  List<StashedEvent> build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final writer = CoalescedPrefsWriter();
    _writer = writer;
    ref.onDispose(() {
      writer.dispose();
      if (identical(_writer, writer)) _writer = null;
    });
    final raw = prefs.getString(_prefKey);
    if (raw == null || raw.isEmpty) return const <StashedEvent>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <StashedEvent>[];
      return List<StashedEvent>.unmodifiable(
        decoded.map(StashedEvent.fromJson).whereType<StashedEvent>(),
      );
    } catch (_) {
      return const <StashedEvent>[];
    }
  }

  void _save(List<StashedEvent> next) {
    final immutable = List<StashedEvent>.unmodifiable(next);
    state = immutable;
    final prefs = ref.read(sharedPreferencesProvider);
    String encode() => jsonEncode(
      immutable.map((item) => item.toJson()).toList(growable: false),
    );
    final writer = _writer;
    if (writer != null) {
      writer.schedule(prefs, _prefKey, encode);
    } else {
      prefs.setString(_prefKey, encode());
    }
  }

  /// 写入暂存面板（按日程 ID 去重并置顶，方便用户立刻看到刚放入的条目）。
  void add(StashedEvent item) {
    final next = <StashedEvent>[
      item,
      ...state.where((e) => e.event.id != item.event.id),
    ];
    _save(next);
  }

  /// 按 ID 移除并返回原索引与条目（用于撤销）。
  (int, StashedEvent)? removeById(String eventId) {
    final idx = state.indexWhere((e) => e.event.id == eventId);
    if (idx < 0) return null;
    final removed = state[idx];
    final next = List<StashedEvent>.from(state)..removeAt(idx);
    _save(next);
    return (idx, removed);
  }

  /// 按指定索引插回（用于撤销删除或撤销放回）。
  void insertAt(int index, StashedEvent item) {
    final next = state.where((e) => e.event.id != item.event.id).toList();
    final safeIdx = index.clamp(0, next.length);
    next.insert(safeIdx, item);
    _save(next);
  }
}

final stashProvider = NotifierProvider<StashNotifier, List<StashedEvent>>(
  StashNotifier.new,
);
