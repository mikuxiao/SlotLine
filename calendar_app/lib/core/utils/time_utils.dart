import 'dart:math' as math;

import '../constants/app_constants.dart';

/// 时间 ⇄ 坐标、吸附、格式化（§11.1 / §11.2 唯一权威版的落地）。
class TimeUtils {
  const TimeUtils._();

  /// 以当天 0 点为原点做时长偏移，夏令时日（23/25 小时）天然正确。
  static double timeToY(DateTime t, double hourHeight, DateTime dayStart) =>
      (t.difference(dayStart).inMinutes / 60) * hourHeight;

  static DateTime yToTime(double y, double hourHeight, DateTime dayStart) =>
      dayStart.add(Duration(minutes: ((y / hourHeight) * 60).round()));

  static double durationToHeight(Duration d, double hourHeight) =>
      (d.inMinutes / 60) * hourHeight;

  static double hourHeightOf(double zoomLevel) =>
      AppConstants.baseHourHeight * zoomLevel;

  static double heightPerMinuteOf(double zoomLevel) =>
      hourHeightOf(zoomLevel) / 60;

  /// 当天 0 点（本地墙钟）
  static DateTime dayStartOf(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  static DateTime dayEndOf(DateTime date) => dayStartOf(date)
      .add(const Duration(days: 1));

  /// 一天内的分钟数，DST 下用 difference 而非 hour*60+minute。
  static int minutesOfDay(DateTime t) =>
      t.difference(dayStartOf(t)).inMinutes;

  static bool isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// 与当日有交集：start < dayEnd && end > dayStart（端点接触不算）。
  static bool overlapsDay(DateTime start, DateTime end, DateTime day) {
    final dayStart = dayStartOf(day);
    return start.isBefore(dayEndOf(day)) && end.isAfter(dayStart);
  }

  /// 时长文案：`1小时30分` / `45分钟`
  static String durationLabel(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    if (h == 0) return '${m}分钟';
    if (m == 0) return '${h}小时';
    return '${h}小时$m分';
  }

  /// `HH:mm`
  static String hhmm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// `M月d日`
  static String monthDay(DateTime t) => '${t.month}月${t.day}日';

  /// `MM-dd`
  static String shortDate(DateTime t) =>
      '${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

  static const weekdayFullNames = <String>[
    '星期一',
    '星期二',
    '星期三',
    '星期四',
    '星期五',
    '星期六',
    '星期日',
  ]; // DateTime.weekday: 1=周一

  static String weekdayFull(DateTime t) => weekdayFullNames[t.weekday - 1];

  /// JSON 导出用的无时区本地墙钟串（§5.4）
  static String wallClockIso(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)}'
        'T${two(t.hour)}:${two(t.minute)}:${two(t.second)}'
        '.${t.millisecond.toString().padLeft(3, '0')}';
  }

  static DateTime parseWallClock(String value) => DateTime.parse(value);

  /// 密度档位（D39→D44）：70dp/时 ↔ 23dp/时
  static bool isDense(double zoomLevel) =>
      math.pow(zoomLevel - AppConstants.denseZoom, 2) <
      math.pow(zoomLevel - AppConstants.defaultZoom, 2);
}
