import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/fragment_utils.dart';

/// 色带保留时长几何，展开与收起经辅助列表操作。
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

    final segments = <Widget>[];
    for (var i = 0; i < band.events.length; i++) {
      final event = band.events[i];
      segments.add(
        Expanded(
          // 段宽＝时长占比（最短 1 分钟兜底，防零宽段）；
          // 段缝用左内边距减自己而不是另插固定宽 Widget——窄槽位里不会撑出 Row 溢出
          flex: event.duration.inMinutes.clamp(1, 1 << 20),
          child: Padding(
            padding: EdgeInsets.only(left: i == 0 ? 0 : gap),
            child: ColoredBox(color: Color(event.color)),
          ),
        ),
      );
    }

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
        child: FragmentFadeIn(
          child: SizedBox(
            key: const Key('fragBandBar'),
            child: Padding(
              padding: const EdgeInsets.only(left: 2, right: 3),
              child: SizedBox(
                height: height,
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          AppConstants.fragBandRadius,
                        ),
                        child: Row(children: segments),
                      ),
                    ),
                    const SizedBox(width: 3),
                    _ExpandHint(color: hintColor),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 展开记号：两条 1.5dp 短横（上 14、下 7），非文字（§9.2）
class _ExpandHint extends StatelessWidget {
  const _ExpandHint({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: AppConstants.fragBandExpandWidth,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (var i = 0; i < 2; i++) ...<Widget>[
          if (i == 1) const SizedBox(height: 2.5),
          Container(
            width: i == 0 ? AppConstants.fragBandExpandWidth : 7,
            height: 1.5,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(1),
            ),
          ),
        ],
      ],
    ),
  );
}

/// 展开／收起就地切换的 180ms 淡入（备案5 ③：easeInOut）
class FragmentFadeIn extends StatelessWidget {
  const FragmentFadeIn({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween<double>(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : AppConstants.fragExpandDuration,
    curve: Curves.easeInOut,
    builder: (context, value, child) => Opacity(opacity: value, child: child),
    child: child,
  );
}
