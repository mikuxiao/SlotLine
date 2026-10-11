import '../../data/models/settings_model.dart';
import '../constants/app_constants.dart';

/// 吸附（§11.2）。放在这一处，返回 int（Duration 不收 double）。
int resolveSnapMinutes(double zoomLevel, AppSettings settings) {
  if (settings.snapGranularity == 'fixed') return settings.fixedSnapMinutes;
  if (zoomLevel <= 1.0) return 30;
  if (zoomLevel <= 1.5) return 15;
  return 5;
}

/// 吸附到粒度格；结果可能＝1440，`add` 自动进位次日。
DateTime snapTime(DateTime raw, int snapMinutes) {
  final dayStart = DateTime(raw.year, raw.month, raw.day);
  final snapped =
      (raw.difference(dayStart).inMinutes / snapMinutes).round() * snapMinutes;
  return dayStart.add(Duration(minutes: snapped));
}

/// 先吸附再钳制，顺序反了会钳出非整粒度。
DateTime clampSnap(DateTime candidate, DateTime min, DateTime max, int snap) {
  final s = snapTime(candidate, snap);
  if (s.isBefore(min)) return snapTime(min, snap);
  if (s.isAfter(max)) return snapTime(max, snap);
  return s;
}

/// 移动／拉伸的位移 ⇄ 时长
Duration deltaToDuration(double deltaY, double hourHeight) =>
    Duration(minutes: ((deltaY / hourHeight) * 60).round());

/// 开始时间不越 24:00：钳到「当天最后一格 − 最小时长」
DateTime dayStartLimit(DateTime day) => DateTime(day.year, day.month, day.day)
    .add(const Duration(days: 1))
    .subtract(const Duration(minutes: AppConstants.minEventMinutes));
