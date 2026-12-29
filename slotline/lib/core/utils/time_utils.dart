import '../constants/app_constants.dart';

/// 时间 ⇄ 坐标、吸附、格式化（§11.1 / §11.2 唯一权威版的落地）。
class TimeUtils {
  const TimeUtils._();

  static const List<String> _twoDigits = <String>[
    '00', '01', '02', '03', '04', '05', '06', '07', '08', '09',
    '10', '11', '12', '13', '14', '15', '16', '17', '18', '19',
    '20', '21', '22', '23', '24', '25', '26', '27', '28', '29',
    '30', '31', '32', '33', '34', '35', '36', '37', '38', '39',
    '40', '41', '42', '43', '44', '45', '46', '47', '48', '49',
    '50', '51', '52', '53', '54', '55', '56', '57', '58', '59',
  ];

  static String twoDigit(int v) =>
      (v >= 0 && v < 60) ? _twoDigits[v] : v.toString().padLeft(2, '0');

  static const double _denseMidpoint =
      (AppConstants.denseZoom + AppConstants.defaultZoom) * 0.5;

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

  static DateTime dayEndOf(DateTime date) =>
      DateTime(date.year, date.month, date.day + 1);

  /// 一天内的分钟数，DST 下用 difference 而非 hour*60+minute。
  static int minutesOfDay(DateTime t) => t.difference(dayStartOf(t)).inMinutes;

  static bool isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// 与当日有交集：start < dayEnd && end > dayStart（端点接触不算）。
  static bool overlapsDay(DateTime start, DateTime end, DateTime day) {
    final dayStart = DateTime(day.year, day.month, day.day);
    final dayEnd = DateTime(day.year, day.month, day.day + 1);
    return start.isBefore(dayEnd) && end.isAfter(dayStart);
  }

  /// 时长文案：`1小时30分` / `45分钟`
  static String durationLabel(Duration d) {
    final totalMinutes = d.inMinutes;
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    if (h == 0) return '$m分钟';
    if (m == 0) return '$h小时';
    return '$h小时$m分';
  }

  /// `HH:mm`
  static String hhmm(DateTime t) => '${twoDigit(t.hour)}:${twoDigit(t.minute)}';

  /// `M月d日`
  static String monthDay(DateTime t) => '${t.month}月${t.day}日';

  /// `MM-dd`
  static String shortDate(DateTime t) =>
      '${twoDigit(t.month)}-${twoDigit(t.day)}';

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
    final ms = t.millisecond;
    final msStr = ms >= 100
        ? '$ms'
        : ms >= 10
        ? '0$ms'
        : '00$ms';
    return '${t.year}-${twoDigit(t.month)}-${twoDigit(t.day)}'
        'T${twoDigit(t.hour)}:${twoDigit(t.minute)}:${twoDigit(t.second)}'
        '.$msStr';
  }

  static DateTime parseWallClock(String value) => DateTime.parse(value);

  /// 密度档位（D39→D44）：70dp/时 ↔ 23dp/时
  static bool isDense(double zoomLevel) => zoomLevel < _denseMidpoint;
}
