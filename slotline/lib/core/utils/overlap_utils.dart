import '../../data/models/event_model.dart';

/// 重叠分组与并排列分配（§11.4 传递合并版，O(N log N) 单趟扫线实现）。
/// 列数＝组内最大并发数（非组内事件总数），上限 3（D11）。
class OverlapGroup {
  OverlapGroup(
    List<Event> events, {
    DateTime? minStart,
    DateTime? maxEnd,
  }) : events = List<Event>.unmodifiable(events),
       _minStart = minStart ?? _computeMinStart(events),
       _maxEnd = maxEnd ?? _computeMaxEnd(events);

  final List<Event> events;

  /// eventId → 列号，由 [assignColumns] 填充
  final Map<String, int> columnOf = <String, int>{};

  /// 本组列数＝min(最大并发, 3)
  int columns = 1;

  final DateTime _minStart;
  final DateTime _maxEnd;
  int? _cachedMaxConcurrency;

  DateTime get minStart => _minStart;

  DateTime get maxEnd => _maxEnd;

  bool overlapsWith(OverlapGroup other) =>
      _minStart.isBefore(other._maxEnd) && other._minStart.isBefore(_maxEnd);

  static final DateTime _epoch = DateTime.fromMillisecondsSinceEpoch(0);

  static DateTime _computeMinStart(List<Event> list) {
    if (list.isEmpty) return _epoch;
    var best = list.first.startTime;
    for (int i = 1; i < list.length; i++) {
      final t = list[i].startTime;
      if (t.isBefore(best)) best = t;
    }
    return best;
  }

  static DateTime _computeMaxEnd(List<Event> list) {
    if (list.isEmpty) return _epoch;
    var best = list.first.endTime;
    for (int i = 1; i < list.length; i++) {
      final t = list[i].endTime;
      if (t.isAfter(best)) best = t;
    }
    return best;
  }

  /// 组内最大并发数（端点接触不算重叠）。
  /// 在已按 startTime 升序贪心分列后，所需列数与区间图色数（最大并发数）严格相等（O(1)）；
  /// 未分列前调用则以 O(K log K) 扫描线计算并缓存。
  int get maxConcurrency {
    final cached = _cachedMaxConcurrency;
    if (cached != null) return cached;
    if (events.isEmpty) return 0;
    if (events.length == 1) return _cachedMaxConcurrency = 1;
    // 扫描线：同时间点先处理结束(-1)再处理开始(+1)，保证端点接触不算重叠。
    final deltas = <({int us, int delta})>[
      for (final e in events) ...<({int us, int delta})>[
        (us: e.startTime.microsecondsSinceEpoch, delta: 1),
        (us: e.endTime.microsecondsSinceEpoch, delta: -1),
      ],
    ]..sort((a, b) {
        final cmp = a.us.compareTo(b.us);
        return cmp != 0 ? cmp : a.delta.compareTo(b.delta);
      });
    var active = 0;
    var best = 0;
    for (final d in deltas) {
      active += d.delta;
      if (active > best) best = active;
    }
    return _cachedMaxConcurrency = best;
  }

  /// 组内按 startTime 升序，依次放进第一个「末件结束 ≤ 本件开始」的列。
  void assignColumns() {
    columnOf.clear();
    if (events.isEmpty) {
      columns = 1;
      _cachedMaxConcurrency = 0;
      return;
    }
    if (events.length == 1) {
      columnOf[events.first.id] = 0;
      columns = 1;
      _cachedMaxConcurrency = 1;
      return;
    }
    final ordered = _isSortedByStartEnd(events)
        ? events
        : (List<Event>.of(events)
            ..sort((a, b) {
              final byStart = a.startTime.compareTo(b.startTime);
              return byStart != 0 ? byStart : a.endTime.compareTo(b.endTime);
            }));
    final columnEnds = <DateTime>[];
    for (final e in ordered) {
      var placed = false;
      for (var i = 0; i < columnEnds.length; i++) {
        if (!columnEnds[i].isAfter(e.startTime)) {
          columnEnds[i] = e.endTime;
          columnOf[e.id] = i;
          placed = true;
          break;
        }
      }
      if (!placed) {
        columnEnds.add(e.endTime);
        columnOf[e.id] = columnEnds.length - 1;
      }
    }
    _cachedMaxConcurrency = columnEnds.length;
    columns = columnEnds.length.clamp(1, 3);
  }
}

bool _isSortedByStartEnd(List<Event> events) {
  for (int i = 1; i < events.length; i++) {
    final prev = events[i - 1];
    final curr = events[i];
    final cmp = prev.startTime.compareTo(curr.startTime);
    if (cmp > 0) return false;
    if (cmp == 0 && prev.endTime.compareTo(curr.endTime) > 0) return false;
  }
  return true;
}

/// 传递合并（O(N log N) 单趟扫描线）：
/// 按 `startTime` 升序排序后，任意与当前连通块存在重叠的后续事件必然满足
/// `event.startTime < currentMaxEnd`，因此单趟扫描即可精确求出所有传递连通块，
/// 且输出天然按 `minStart` 升序排列，无需二次排序。
List<OverlapGroup> buildOverlapGroups(List<Event> events) {
  if (events.isEmpty) return const <OverlapGroup>[];
  if (events.length == 1) {
    return <OverlapGroup>[
      OverlapGroup(events, minStart: events.first.startTime, maxEnd: events.first.endTime)
        ..assignColumns(),
    ];
  }

  final sorted = _isSortedByStartEnd(events)
      ? events
      : (List<Event>.of(events)
          ..sort((a, b) {
            final byStart = a.startTime.compareTo(b.startTime);
            return byStart != 0 ? byStart : a.endTime.compareTo(b.endTime);
          }));

  final result = <OverlapGroup>[];
  var currentGroup = <Event>[sorted.first];
  var currentMinStart = sorted.first.startTime;
  var currentMaxEnd = sorted.first.endTime;

  for (int i = 1; i < sorted.length; i++) {
    final event = sorted[i];
    if (event.startTime.isBefore(currentMaxEnd)) {
      currentGroup.add(event);
      if (event.endTime.isAfter(currentMaxEnd)) {
        currentMaxEnd = event.endTime;
      }
    } else {
      result.add(
        OverlapGroup(
          currentGroup,
          minStart: currentMinStart,
          maxEnd: currentMaxEnd,
        )..assignColumns(),
      );
      currentGroup = <Event>[event];
      currentMinStart = event.startTime;
      currentMaxEnd = event.endTime;
    }
  }
  result.add(
    OverlapGroup(
      currentGroup,
      minStart: currentMinStart,
      maxEnd: currentMaxEnd,
    )..assignColumns(),
  );
  return result;
}

/// 单条事件在某组里的水平槽位：0..columns-1。
int columnOfEvent(List<OverlapGroup> groups, String eventId) {
  for (final g in groups) {
    final c = g.columnOf[eventId];
    if (c != null) return c;
  }
  return 0;
}
