import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../constants/app_constants.dart';
import '../theme/app_theme.dart';
import '../utils/snap_time.dart';
import '../utils/time_utils.dart';

/// 时间轴动态网格线（D76）：随缩放切换 2h / 1h / 30min / 10min 颗粒度。
/// 主线 1dp divider，次级线 1dp halfHourLine，轨道左边线 1dp divider。
class GridLinesPainter extends CustomPainter {
  GridLinesPainter({
    required this.heightPerMinute,
    required this.hourColor,
    required this.halfHourColor,
    required this.trackBorderColor,
    this.startHour = 0,
    this.endHour = 24,
  });

  final double heightPerMinute;
  final Color hourColor;
  final Color halfHourColor;
  final Color trackBorderColor;
  final int startHour;
  final int endHour;

  @override
  void paint(Canvas canvas, Size size) {
    final cellHeight = heightPerMinute * 60;
    final step = zoomStepMinutes(cellHeight);
    final hourPaint = Paint()
      ..color = hourColor
      ..strokeWidth = 0.75;
    final subPaint = Paint()
      ..color = halfHourColor
      ..strokeWidth = 0.5;
    final borderPaint = Paint()
      ..color = trackBorderColor
      ..strokeWidth = 0.75;

    if (step == 120) {
      for (var hour = startHour; hour <= endHour; hour += 2) {
        final y = (hour - startHour) * cellHeight;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), hourPaint);
      }
    } else if (step == 60) {
      for (var hour = startHour; hour <= endHour; hour++) {
        final y = (hour - startHour) * cellHeight;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), hourPaint);
      }
    } else {
      for (var hour = startHour; hour < endHour; hour++) {
        final hourY = (hour - startHour) * cellHeight;
        canvas.drawLine(Offset(0, hourY), Offset(size.width, hourY), hourPaint);
        for (var m = step; m < 60; m += step) {
          final y = hourY + m * heightPerMinute;
          canvas.drawLine(Offset(0, y), Offset(size.width, y), subPaint);
        }
      }
      canvas.drawLine(
        Offset(0, (endHour - startHour) * cellHeight),
        Offset(size.width, (endHour - startHour) * cellHeight),
        hourPaint,
      );
    }
    canvas.drawLine(const Offset(0, 0), Offset(0, size.height), borderPaint);
  }

  @override
  bool shouldRepaint(GridLinesPainter oldDelegate) =>
      oldDelegate.heightPerMinute != heightPerMinute ||
      oldDelegate.hourColor != hourColor ||
      oldDelegate.halfHourColor != halfHourColor ||
      oldDelegate.trackBorderColor != trackBorderColor ||
      oldDelegate.startHour != startHour ||
      oldDelegate.endHour != endHour;
}

/// 当前时间线：2dp danger ＋ 左三角 7dp（§9.3）
class NowLinePainter extends CustomPainter {
  NowLinePainter({
    required this.heightPerMinute,
    required this.now,
    required this.color,
    required this.visible,
    this.startHour = 0,
    this.endHour = 24,
  });

  final double heightPerMinute;
  final DateTime now;
  final Color color;
  final bool visible;
  final int startHour;
  final int endHour;

  @override
  void paint(Canvas canvas, Size size) {
    if (!visible) return;
    final minutes = now.hour * 60 + now.minute;
    if (minutes < startHour * 60 || minutes > endHour * 60) return;
    final y = (minutes - startHour * 60) * heightPerMinute;
    final linePaint = Paint()
      ..color = color
      ..strokeWidth = 2;
    canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    final triangle = Path()
      ..moveTo(0, y)
      ..lineTo(
        AppConstants.nowTriangleSize,
        y - AppConstants.nowTriangleSize / 2,
      )
      ..lineTo(
        AppConstants.nowTriangleSize,
        y + AppConstants.nowTriangleSize / 2,
      )
      ..close();
    canvas.drawPath(triangle, Paint()..color = color);
  }

  @override
  bool shouldRepaint(NowLinePainter oldDelegate) =>
      oldDelegate.heightPerMinute != heightPerMinute ||
      oldDelegate.now != now ||
      oldDelegate.color != color ||
      oldDelegate.visible != visible ||
      oldDelegate.startHour != startHour ||
      oldDelegate.endHour != endHour;
}

/// 整点刻度标签静态排版缓存：按 `(colorArgb, textScaler, widthTenths)` 一次排版 24 个
/// `TextPainter` 后永久复用，滚动 60/120Hz 期间 0 次 Skia/Impeller 文本排版与分配。
class _HourLabelCache {
  int? _colorArgb;
  TextScaler? _textScaler;
  int? _widthTenths;
  List<TextPainter>? _painters;

  List<TextPainter> resolve({
    required Color labelColor,
    required TextScaler textScaler,
    required double width,
  }) {
    final argb = labelColor.toARGB32();
    final widthTenths = (width * 10).round();
    if (_painters != null &&
        _colorArgb == argb &&
        _textScaler == textScaler &&
        _widthTenths == widthTenths) {
      return _painters!;
    }
    if (_painters != null) {
      for (final p in _painters!) {
        p.dispose();
      }
    }
    final style = AppTextStyles.axisTick.copyWith(color: labelColor);
    final built = List<TextPainter>.generate(25, (hour) {
      final tp = TextPainter(
        text: TextSpan(text: '${TimeUtils.twoDigit(hour)}:00', style: style),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.right,
        textScaler: textScaler,
      )..layout(minWidth: width, maxWidth: width);
      return tp;
    }, growable: false);
    _colorArgb = argb;
    _textScaler = textScaler;
    _widthTenths = widthTenths;
    _painters = built;
    return built;
  }
}

class _NowCapsuleCache {
  String? _text;
  int? _colorArgb;
  TextScaler? _textScaler;
  TextPainter? _painter;

  TextPainter resolve({
    required String text,
    required Color color,
    required TextScaler textScaler,
  }) {
    final argb = color.toARGB32();
    if (_painter != null &&
        _text == text &&
        _colorArgb == argb &&
        _textScaler == textScaler) {
      return _painter!;
    }
    _painter?.dispose();
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: AppTextStyles.axisCapsule.copyWith(color: color),
      ),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout();
    _text = text;
    _colorArgb = argb;
    _textScaler = textScaler;
    _painter = tp;
    return tp;
  }
}

/// 刻度列（§6.3 TimeAxis）：
/// · 整点标签 10sp 等宽右对齐、距轨道 9dp；起止边界不画标签只画线；
/// · 当前时间胶囊挂在本列内（left 9dp），与整点标签同帧冲突时该标签本帧不画；
/// · 启用整点/胶囊 `TextPainter` 跨帧复用缓存 + 可见视口裁剪，滚动重绘耗时降至微秒级。
class TimelineLabelsPainter extends CustomPainter {
  TimelineLabelsPainter({
    required this.heightPerMinute,
    required this.labelColor,
    required this.now,
    required this.showNowCapsule,
    required this.capsuleColor,
    required this.capsuleTextColor,
    this.textScaler = TextScaler.noScaling,
    this.startHour = 0,
    this.endHour = 24,
  });

  final double heightPerMinute;
  final Color labelColor;
  final DateTime now;
  final bool showNowCapsule;
  final Color capsuleColor;
  final Color capsuleTextColor;
  final TextScaler textScaler;
  final int startHour;
  final int endHour;

  /// 落在当前时间线附近这个像素带里的整点标签本帧不画（§9.3）
  static const _conflictBand = 12.0;

  static final _HourLabelCache _hourCache = _HourLabelCache();
  static final _NowCapsuleCache _capsuleCache = _NowCapsuleCache();

  @override
  void paint(Canvas canvas, Size size) {
    paintVisible(canvas, size);
  }

  /// 支持传入当前视口内容坐标系 `[visibleTop, visibleBottom]` 裁剪屏外刻度标签。
  void paintVisible(
    Canvas canvas,
    Size size, {
    double? visibleTop,
    double? visibleBottom,
  }) {
    final cellHeight = heightPerMinute * 60;
    final hourStep = zoomStepMinutes(cellHeight) == 120 ? 2 : 1;
    final nowMinutes = _minutesOfDay(now);
    final nowVisible =
        showNowCapsule &&
        nowMinutes >= startHour * 60 &&
        nowMinutes <= endHour * 60;
    final nowY = nowVisible
        ? (nowMinutes - startHour * 60) * heightPerMinute
        : null;

    final painters = _hourCache.resolve(
      labelColor: labelColor,
      textScaler: textScaler,
      width: size.width,
    );

    final minY = visibleTop != null ? visibleTop - 24.0 : double.negativeInfinity;
    final maxY = visibleBottom != null ? visibleBottom + 24.0 : double.infinity;

    var firstHour = startHour + 1;
    var lastHour = endHour - 1;
    if (visibleTop != null && visibleBottom != null && cellHeight > 0) {
      firstHour = math.max(
        firstHour,
        startHour + (minY / cellHeight).floor(),
      );
      lastHour = math.min(
        lastHour,
        startHour + (maxY / cellHeight).ceil(),
      );
    }

    for (var hour = firstHour; hour <= lastHour; hour++) {
      if (hourStep == 2 && hour.isOdd) continue;
      final y = (hour - startHour) * cellHeight;
      if (y < minY || y > maxY) continue;
      if (nowY != null && (nowY - y).abs() <= _conflictBand) continue;
      final tp = painters[hour];
      tp.paint(canvas, Offset(0, y - tp.height / 2));
    }

    if (nowY != null && nowY >= minY && nowY <= maxY) {
      _paintCapsule(canvas, nowY);
    }
  }

  void _paintCapsule(Canvas canvas, double centerY) {
    final painter = _capsuleCache.resolve(
      text: TimeUtils.hhmm(now),
      color: capsuleTextColor,
      textScaler: textScaler,
    );
    final height = math.max(AppConstants.nowCapsuleHeight, painter.height + 4.0);
    // 画布外层已有 4dp 横向 padding，left 9dp 要减回去
    final rect = Rect.fromLTWH(
      AppConstants.nowCapsuleLeft - 4,
      centerY - height / 2,
      painter.width + 10,
      height,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(height / 2)),
      Paint()..color = capsuleColor,
    );
    painter.paint(
      canvas,
      Offset(rect.left + 5, rect.top + (height - painter.height) / 2),
    );
  }

  static int _minutesOfDay(DateTime t) =>
      t.hour * 60 + t.minute; // 与库的坐标口径一致（库内部也用 hour*60+minute）

  @override
  bool shouldRepaint(TimelineLabelsPainter oldDelegate) =>
      oldDelegate.heightPerMinute != heightPerMinute ||
      oldDelegate.labelColor != labelColor ||
      oldDelegate.capsuleColor != capsuleColor ||
      oldDelegate.capsuleTextColor != capsuleTextColor ||
      oldDelegate.now != now ||
      oldDelegate.showNowCapsule != showNowCapsule ||
      oldDelegate.textScaler != textScaler ||
      oldDelegate.startHour != startHour ||
      oldDelegate.endHour != endHour;
}
