import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'event_axis_provider.dart';
import 'file_shelf_provider.dart';

/// 单日打卡统计节点。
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
}

/// 打卡统计聚合结果（同时汇总时间轴日程完成与文件栏待办完成记录）。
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
}

/// 纯派生打卡统计 Provider。
final checkinStatsProvider = Provider<CheckinStatsSummary>((ref) {
  final axisState = ref.watch(eventAxisProvider);
  final shelfState = ref.watch(fileShelfProvider);
  return computeCheckinStats(
    doneEventIds: axisState.doneEventIds,
    doneEventTimestampsMs: axisState.doneEventTimestampsMs,
    shelfDoneTimestamps: shelfState.todos
        .where((t) => t.done && t.completedAt != null)
        .map((t) => t.completedAt!)
        .toList(growable: false),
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
    final day = today.subtract(Duration(days: offset));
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
  if (todayCount > 0) {
    streakCursor = today;
  } else if ((dailyCounts[today.subtract(const Duration(days: 1))] ?? 0) > 0) {
    streakCursor = today.subtract(const Duration(days: 1));
  }
  while (streakCursor != null && (dailyCounts[streakCursor] ?? 0) > 0) {
    currentStreak++;
    streakCursor = streakCursor.subtract(const Duration(days: 1));
  }

  // 历史最长连续打卡天数
  final activeDays = dailyCounts.entries
      .where((e) => e.value > 0)
      .map((e) => e.key)
      .toList()
    ..sort();
  var bestStreak = 0;
  var run = 0;
  DateTime? prevDay;
  for (final day in activeDays) {
    if (prevDay != null && day.difference(prevDay).inDays == 1) {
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
