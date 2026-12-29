import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'event_axis_provider.dart';
import 'file_shelf_provider.dart';

/// 单日打卡统计节点。
@immutable
class DailyCheckinPoint {
  const DailyCheckinPoint({
    required this.date,
    required this.weekdayLabel,
    required this.count,
    required this.isToday,
  });

  final DateTime date;
  final String weekdayLabel;
  final int count;
  final bool isToday;

  @override
  bool operator ==(Object other) =>
      other is DailyCheckinPoint &&
      other.date == date &&
      other.weekdayLabel == weekdayLabel &&
      other.count == count &&
      other.isToday == isToday;

  @override
  int get hashCode => Object.hash(date, weekdayLabel, count, isToday);
}

/// 打卡统计聚合结果（同时汇总时间轴日程完成与文件栏待办完成记录）。
@immutable
class CheckinStatsSummary {
  const CheckinStatsSummary({
    required this.todayCount,
    required this.weekTotal,
    required this.currentStreakDays,
    required this.bestStreakDays,
    required this.totalRecordedDone,
    required this.last7Days,
  });

  final int todayCount;
  final int weekTotal;
  final int currentStreakDays;
  final int bestStreakDays;
  final int totalRecordedDone;
  final List<DailyCheckinPoint> last7Days;

  @override
  bool operator ==(Object other) =>
      other is CheckinStatsSummary &&
      other.todayCount == todayCount &&
      other.weekTotal == weekTotal &&
      other.currentStreakDays == currentStreakDays &&
      other.bestStreakDays == bestStreakDays &&
      other.totalRecordedDone == totalRecordedDone &&
      listEquals(other.last7Days, last7Days);

  @override
  int get hashCode => Object.hash(
    todayCount,
    weekTotal,
    currentStreakDays,
    bestStreakDays,
    totalRecordedDone,
    Object.hashAll(last7Days),
  );
}

@immutable
class _DoneTimestampsSnapshot {
  const _DoneTimestampsSnapshot(this.timestamps);

  final List<DateTime> timestamps;

  @override
  bool operator ==(Object other) =>
      other is _DoneTimestampsSnapshot &&
      listEquals(other.timestamps, timestamps);

  @override
  int get hashCode => Object.hashAll(timestamps);
}

/// 仅提取文件栏已完成待办的完成时间戳值对象签名，阻断文件夹操作或未完成待办编辑触发打卡统计重算。
final _shelfDoneTimestampsProvider =
    Provider.autoDispose<_DoneTimestampsSnapshot>((ref) {
      final todos = ref.watch(fileShelfProvider.select((s) => s.todos));
      final result = <DateTime>[];
      for (final t in todos) {
        if (t.done && t.completedAt != null) {
          result.add(t.completedAt!);
        }
      }
      return _DoneTimestampsSnapshot(result);
    });

/// 纯派生打卡统计 Provider（按需 autoDispose + 精确字段选择，零无关重算）。
final checkinStatsProvider = Provider.autoDispose<CheckinStatsSummary>((ref) {
  final (doneIds, doneTimestamps) = ref.watch(
    eventAxisProvider.select((s) => (s.doneEventIds, s.doneEventTimestampsMs)),
  );
  final shelfDoneTimestamps = ref
      .watch(_shelfDoneTimestampsProvider)
      .timestamps;
  return computeCheckinStats(
    doneEventIds: doneIds,
    doneEventTimestampsMs: doneTimestamps,
    shelfDoneTimestamps: shelfDoneTimestamps,
    now: DateTime.now(),
  );
});

/// 供计算与测试复用的纯函数聚合器。
CheckinStatsSummary computeCheckinStats({
  required Set<String> doneEventIds,
  required Map<String, int> doneEventTimestampsMs,
  required List<DateTime> shelfDoneTimestamps,
  required DateTime now,
}) {
  final dailyCounts = <DateTime, int>{};
  var totalRecordedDone = 0;

  void addTimestamp(DateTime dt) {
    final day = DateTime(dt.year, dt.month, dt.day);
    dailyCounts[day] = (dailyCounts[day] ?? 0) + 1;
    totalRecordedDone++;
  }

  for (final entry in doneEventTimestampsMs.entries) {
    if (!doneEventIds.contains(entry.key)) continue;
    addTimestamp(DateTime.fromMillisecondsSinceEpoch(entry.value));
  }
  for (final dt in shelfDoneTimestamps) {
    addTimestamp(dt);
  }

  final today = DateTime(now.year, now.month, now.day);
  final todayCount = dailyCounts[today] ?? 0;

  const weekdayLabels = <String>['一', '二', '三', '四', '五', '六', '日'];
  final last7Days = <DailyCheckinPoint>[];
  var weekTotal = 0;
  for (int offset = 6; offset >= 0; offset--) {
    final day = DateTime(today.year, today.month, today.day - offset);
    final count = dailyCounts[day] ?? 0;
    weekTotal += count;
    last7Days.add(
      DailyCheckinPoint(
        date: day,
        weekdayLabel: weekdayLabels[day.weekday - 1],
        count: count,
        isToday: offset == 0,
      ),
    );
  }

  // 当前连续打卡天数：今日有完成则从今日倒推；否则若昨日有完成则从昨日倒推；否则为 0。
  var currentStreak = 0;
  DateTime? streakCursor;
  final yesterday = DateTime(today.year, today.month, today.day - 1);
  if (todayCount > 0) {
    streakCursor = today;
  } else if ((dailyCounts[yesterday] ?? 0) > 0) {
    streakCursor = yesterday;
  }
  while (streakCursor != null && (dailyCounts[streakCursor] ?? 0) > 0) {
    currentStreak++;
    streakCursor = DateTime(
      streakCursor.year,
      streakCursor.month,
      streakCursor.day - 1,
    );
  }

  // 历史最长连续打卡天数（按 UTC 日历日求差，彻底避免夏令时 23/25 小时日误断连）
  final activeDays =
      dailyCounts.entries
          .where((e) => e.value > 0)
          .map((e) => e.key)
          .toList()
        ..sort();
  var bestStreak = 0;
  var run = 0;
  DateTime? prevDay;
  for (final day in activeDays) {
    if (prevDay != null &&
        DateTime.utc(day.year, day.month, day.day)
                .difference(DateTime.utc(prevDay.year, prevDay.month, prevDay.day))
                .inDays ==
            1) {
      run++;
    } else {
      run = 1;
    }
    if (run > bestStreak) bestStreak = run;
    prevDay = day;
  }

  return CheckinStatsSummary(
    todayCount: todayCount,
    weekTotal: weekTotal,
    currentStreakDays: currentStreak,
    bestStreakDays: bestStreak,
    totalRecordedDone: totalRecordedDone,
    last7Days: List<DailyCheckinPoint>.unmodifiable(last7Days),
  );
}
