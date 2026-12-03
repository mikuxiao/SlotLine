import '../../data/models/settings_model.dart';
import '../constants/app_constants.dart';

/// 缩放动态颗粒度（D76）：2 小时 → 1 小时 → 30 分钟 → 10 分钟。
/// 视觉网格、点击创建与跟随缩放吸附共用同一分档函数，保证「所见即所建」。
int zoomStepMinutes(double hourHeight) {
  if (hourHeight < 32) return 120;
  if (hourHeight < 58) return 60;
  if (hourHeight < 120) return 30;
  return 10;
}

/// 吸附（§11.2 / D76）。放在这一处，返回 int（Duration 不收 double）。
int resolveSnapMinutes(double zoomLevel, AppSettings settings) {
  if (settings.snapGranularity == 'fixed') return settings.fixedSnapMinutes;
  return zoomStepMinutes(zoomLevel * AppConstants.baseHourHeight);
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
