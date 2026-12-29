import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/fragment_utils.dart';

/// 色带保留时长几何，展开与收起经辅助列表操作。
/// 使用单层 `CustomPaint` 直接绘制圆角分段色带与展开短横（将 20~40 个 Widget 压为 1 个），
/// 彻底消除收起态首帧 180ms `Opacity` 离屏 `saveLayer` 动画。
class FragmentBandView extends StatelessWidget {
  const FragmentBandView({
    super.key,
    required this.band,
    required this.width,
    required this.heightPerMinute,
  });

  final FragmentBand band;
  final double width;
  final double heightPerMinute;

  @override
  Widget build(BuildContext context) {
    final dense = heightPerMinute * 60 < AppConstants.fragBandDenseHourHeight;
    final height = dense
        ? AppConstants.fragBandHeightDense
        : AppConstants.fragBandHeight;
    final gap = dense ? 1.0 : AppConstants.fragBandGapWidth;
    final hintColor = context.timelineTokens.fadedText;

    // 库用 Positioned 的紧凑约束把槽位整块给出：色带画在槽顶，
    // 高度固定 12/8dp，槽位再矮也不压扁（OverflowBox 松开高度只画不改布局）。
    return Align(
      alignment: Alignment.topLeft,
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: width,
        maxWidth: width,
        minHeight: 0,
        maxHeight: double.infinity,
        child: SizedBox(
          key: const Key('fragBandBar'),
          width: width,
          height: height,
          child: CustomPaint(
            painter: _FragmentBandPainter(
              band: band,
              gap: gap,
              hintColor: hintColor,
            ),
          ),
        ),
      ),
    );
  }
}

class _FragmentBandPainter extends CustomPainter {
  const _FragmentBandPainter({
    required this.band,
    required this.gap,
    required this.hintColor,
  });

  final FragmentBand band;
  final double gap;
  final Color hintColor;

  @override
  void paint(Canvas canvas, Size size) {
    const padLeft = 2.0;
    const padRight = 3.0;
    const hintGap = 3.0;
    const hintWidth = AppConstants.fragBandExpandWidth;
    final barWidth = size.width - padLeft - padRight - hintGap - hintWidth;
    if (barWidth > 1.0 && band.events.isNotEmpty) {
      final barRect = Rect.fromLTWH(padLeft, 0, barWidth, size.height);
      final barRRect = RRect.fromRectAndRadius(
        barRect,
        const Radius.circular(AppConstants.fragBandRadius),
      );
      canvas.save();
      canvas.clipRRect(barRRect);

      var totalWeight = 0;
      for (final e in band.events) {
        totalWeight += e.duration.inMinutes.clamp(1, 1 << 20);
      }
      final paint = Paint()..style = PaintingStyle.fill;
      var cursorX = padLeft;
      for (var i = 0; i < band.events.length; i++) {
        final e = band.events[i];
        final weight = e.duration.inMinutes.clamp(1, 1 << 20);
        final segWidth = barWidth * weight / totalWeight;
        final drawLeft = i == 0 ? cursorX : cursorX + gap;
        final drawRight = cursorX + segWidth;
        if (drawRight > drawLeft) {
          paint.color = Color(e.color);
          canvas.drawRect(
            Rect.fromLTRB(drawLeft, 0, drawRight, size.height),
            paint,
          );
        }
        cursorX = drawRight;
      }
      canvas.restore();
    }

    // 展开记号：两条 1.5dp 短横（上 14、下 7），非文字（§9.2）
    final hintX = size.width - padRight - hintWidth;
    final centerY = size.height / 2;
    final hintPaint = Paint()..color = hintColor;
    const barH = 1.5;
    const vGap = 2.5;
    final topY = centerY - vGap / 2 - barH;
    final bottomY = centerY + vGap / 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(hintX, topY, hintWidth, barH),
        const Radius.circular(1),
      ),
      hintPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(hintX, bottomY, 7, barH),
        const Radius.circular(1),
      ),
      hintPaint,
    );
  }

  @override
  bool shouldRepaint(_FragmentBandPainter oldDelegate) =>
      !identical(oldDelegate.band, band) ||
      oldDelegate.gap != gap ||
      oldDelegate.hintColor != hintColor;
}

/// 展开／收起就地切换的 180ms 淡入（使用 Compositor 级 `FadeTransition` 替代逐帧 builder）。
class FragmentFadeIn extends StatefulWidget {
  const FragmentFadeIn({super.key, required this.child});

  final Widget child;

  @override
  State<FragmentFadeIn> createState() => _FragmentFadeInState();
}

class _FragmentFadeInState extends State<FragmentFadeIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppConstants.fragExpandDuration,
  );
  late final CurvedAnimation _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeInOut,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1.0;
    } else if (_controller.status == AnimationStatus.dismissed) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _opacity.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: widget.child);
}
