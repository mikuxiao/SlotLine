import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../data/models/event_model.dart';

/// 记录块（D42 两套配方 ＋ D41/D42 短块降级档位，生效稿 `外观稿/备案5.html`）。
/// 图标默认不画（D46）。长按拖拽／边缘拉伸在 M3 从外层挂上（§十）。
class EventBlock extends StatelessWidget {
  const EventBlock({
    super.key,
    required this.event,
    required this.height,
    required this.width,
    this.onTap,
  });

  final Event event;
  final double height;
  final double width;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final base = Color(event.color);
    final dark = context.isDark;
    // <17dp＝色条：备案5 的 .ev.sliver 用 box-shadow:none 把左条与环一起关掉
    final isSliver = height < AppConstants.blockTitleOnlyHeight;
    final fill = EventBlockStyle.fill(base, dark: dark, sliver: isSliver);
    final ring = isSliver ? null : EventBlockStyle.ring(base, dark: dark);
    final radius = BorderRadius.circular(_radiusFor(height));

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: height,
        width: width,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: radius,
          // 亮色 1px 同色 34% 环＝0 blur + 1px spread；暗色不画环（D42）
          boxShadow: <BoxShadow>[
            if (ring != null)
              BoxShadow(color: ring, spreadRadius: AppConstants.blockRingWidth),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: isSliver
            ? null
            : _Stripe(
                color: EventBlockStyle.stripe(base, dark: dark),
                radius: radius,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                      horizontal: AppConstants.blockPaddingHorizontal,
                      vertical: _verticalPaddingFor(height)),
                  child: _content(context, base, dark),
                ),
              ),
      ),
    );
  }

  static double _radiusFor(double height) =>
      height >= AppConstants.blockRangeHeight
          ? AppConstants.blockRadius
          : height >= AppConstants.blockTitleOnlyHeight
              ? AppConstants.blockRadiusTiny
              : AppConstants.blockRadiusSliver;

  static double _verticalPaddingFor(double height) =>
      height < AppConstants.blockRangeHeight
          ? AppConstants.blockPaddingVerticalTiny
          : AppConstants.blockPaddingVertical;

  Widget _content(BuildContext context, Color base, bool dark) {
    final titleColor = EventBlockStyle.titleColor(base, dark: dark);
    final metaColor = EventBlockStyle.metaColor(base, dark: dark);
    // 块高 <17dp 一律不写字（§9.3 降级档位）
    if (height < AppConstants.blockTitleOnlyHeight) {
      return const SizedBox.shrink();
    }
    if (height < AppConstants.blockRangeHeight) {
      // 17–26.5dp：12sp 标题单行，上下各 1dp 居中（.ev.tiny）
      return Text(
        event.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyles.blockTitleSmall.copyWith(color: titleColor),
      );
    }

    // 备案5 口径＝标题与时长同行（.nm flex:1 1 auto ＋ .du flex:none 靠右），起止另起一行
    final head = Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: <Widget>[
        Expanded(
          child: Text(
            event.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.blockTitle.copyWith(color: titleColor),
          ),
        ),
        const SizedBox(width: AppConstants.blockTextGap),
        Text(
          TimeUtils.durationLabel(event.duration),
          maxLines: 1,
          style: AppTextStyles.blockMetaBold.copyWith(color: metaColor),
        ),
      ],
    );
    if (height < AppConstants.blockFullHeight) return head;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[head, _range(metaColor)],
    );
  }

  Widget _range(Color color) => Text(
        _rangeLabel(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyles.blockMeta.copyWith(color: color),
      );

  String _rangeLabel() {
    final start = TimeUtils.hhmm(event.startTime);
    final end = TimeUtils.hhmm(event.endTime);
    final crossesDay = !TimeUtils.isSameDay(event.startTime, event.endTime);
    return crossesDay ? '$start – 次日 $end' : '$start – $end';
  }
}

/// 3dp 实色左条。备案5 的 CSS 口径是 `inset box-shadow`；Flutter 的 BoxShadow
/// 画在 background 之下（实心底会把它整条盖掉），故用裁圆角的子层实现同一观感，
/// 依然不用 border＋伪元素那套（D42）。
class _Stripe extends StatelessWidget {
  const _Stripe({
    required this.color,
    required this.radius,
    required this.child,
  });

  final Color color;
  final BorderRadius radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: AppConstants.blockStripeWidth,
          child: ClipRRect(
            borderRadius: radius,
            child: ColoredBox(color: color),
          ),
        ),
        child,
      ],
    );
  }
}

/// 亮／暗两套配方（D42 / §9.3）
class EventBlockStyle {
  const EventBlockStyle._();

  static Color fill(Color base, {required bool dark, bool sliver = false}) =>
      dark
          ? AppColors.darkFillFor(base)
          : Color.lerp(Colors.white, base,
              sliver ? AppConstants.blockSliverFill : AppConstants.blockLightFill)!;

  static Color? ring(Color base, {required bool dark}) => dark
      ? null
      : Color.lerp(Colors.white, base, AppConstants.blockLightRing);

  static Color stripe(Color base, {required bool dark}) => dark
      ? Colors.white.withValues(alpha: AppConstants.blockDarkStripeAlpha)
      : base;

  static Color titleColor(Color base, {required bool dark}) =>
      dark ? AppColors.onPrimary : AppColors.textPrimary;

  static Color metaColor(Color base, {required bool dark}) =>
      dark ? AppColors.onPrimary : AppColors.eventTimeText;
}
