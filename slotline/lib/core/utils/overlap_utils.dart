import '../../data/models/event_model.dart';

/// 重叠分组与并排列分配（§11.4 传递合并版）。
/// 列数＝组内最大并发数（非组内事件总数），上限 3（D11）。
class OverlapGroup {
  OverlapGroup(List<Event> events) : events = [...events];

  final List<Event> events;

  /// eventId → 列号，由 [assignColumns] 填充
  final Map<String, int> columnOf = <String, int>{};

  /// 本组列数＝min(最大并发, 3)
  int columns = 1;

  DateTime get minStart =>
      events.map((e) => e.startTime).reduce((a, b) => a.isBefore(b) ? a : b);

  DateTime get maxEnd =>
      events.map((e) => e.endTime).reduce((a, b) => a.isAfter(b) ? a : b);

  bool overlapsWith(OverlapGroup other) =>
      minStart.isBefore(other.maxEnd) && other.minStart.isBefore(maxEnd);

  /// 扫描组内所有起止时刻，取「start ≤ p < end 的事件数」最大值。
  /// 端点接触（14–15 与 15–16）不算重叠。
  int get maxConcurrency {
    final points = <int>{
      for (final e in events) ...[
        e.startTime.microsecondsSinceEpoch,
        e.endTime.microsecondsSinceEpoch,
      ],
    };
    var max = 0;
    for (final p in points) {
      var count = 0;
      for (final e in events) {
        if (e.startTime.microsecondsSinceEpoch <= p &&
            p < e.endTime.microsecondsSinceEpoch) {
          count++;
        }
      }
      if (count > max) max = count;
    }
    return max;
  }

  /// 组内按 startTime 升序，依次放进第一个「末件结束 ≤ 本件开始」的列。
  void assignColumns() {
    final columns_ = <List<Event>>[];
    for (final e in events) {
      var placed = false;
      for (var i = 0; i < columns_.length; i++) {
        if (!columns_[i].last.endTime.isAfter(e.startTime)) {
          columns_[i].add(e);
          columnOf[e.id] = i;
          placed = true;
          break;
        }
      }
      if (!placed) {
        columns_.add([e]);
        columnOf[e.id] = columns_.length - 1;
      }
    }
    columns = columns_.length.clamp(1, 3);
  }
}

/// 传递合并：新事件命中多组时全部并入第一组，
/// 否则会出现两段各占 100% 宽互相压住（旧「只并第一命中组」版已废弃）。
List<OverlapGroup> buildOverlapGroups(List<Event> events) {
  final sorted = [...events]
    ..sort((a, b) {
      final byStart = a.startTime.compareTo(b.startTime);
      return byStart != 0 ? byStart : a.endTime.compareTo(b.endTime);
    });

  final groups = <List<Event>>[];
  for (final event in sorted) {
    final hits = <int>[];
    for (var i = 0; i < groups.length; i++) {
      if (groups[i].any(
        (x) =>
            x.startTime.isBefore(event.endTime) &&
            event.startTime.isBefore(x.endTime),
      )) {
        hits.add(i);
      }
    }
    if (hits.isEmpty) {
      groups.add([event]);
    } else if (hits.length == 1) {
      groups[hits.first].add(event);
    } else {
      final target = groups[hits.first];
      for (final other
          in hits.skip(1).map((i) => groups[i]).toList().reversed) {
        target.addAll(other);
        groups.remove(other);
      }
      target.add(event);
    }
  }

  final result = groups.map((e) => OverlapGroup(e)..assignColumns()).toList()
    ..sort((a, b) => a.minStart.compareTo(b.minStart));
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
