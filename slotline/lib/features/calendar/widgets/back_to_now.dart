import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/providers.dart';
import 'calendar_body.dart';

/// BackToNow 双态药丸（T53，D40）：非常驻、按需淡入。
/// 今天且当前时刻滚出视口→「回现在 · HH:mm」；非今天→「回今天 · MM-dd」；都不满足＝不渲染。
/// 判定只在滚动停下 150ms 后发生（[scrollSettled] 由 CalendarBody 计时器发出）。
class BackToNow extends ConsumerStatefulWidget {
  const BackToNow({
    super.key,
    required this.bodyKey,
    required this.scrollSettled,
    this.topAction,
  });

  final GlobalKey<CalendarBodyState> bodyKey;
  final Listenable scrollSettled;

  /// 常驻展示在「回今天 / 回现在」正上方的快捷入口；当药丸隐藏时平滑落回底部位置。
  final Widget? topAction;

  @override
  ConsumerState<BackToNow> createState() => _BackToNowState();
}

enum _Target { none, now, today }

class _BackToNowState extends ConsumerState<BackToNow> {
  static const _suppressAfterTap = Duration(milliseconds: 400);

  bool _suppressed = false;
  Timer? _suppressTimer;

  @override
  void initState() {
    super.initState();
    widget.scrollSettled.addListener(_onSettled);
  }

  @override
  void didUpdateWidget(BackToNow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollSettled != widget.scrollSettled) {
      oldWidget.scrollSettled.removeListener(_onSettled);
      widget.scrollSettled.addListener(_onSettled);
    }
  }

  @override
  void dispose() {
    widget.scrollSettled.removeListener(_onSettled);
    _suppressTimer?.cancel();
    super.dispose();
  }

  void _onSettled() {
    if (mounted) setState(() {});
  }

  _Target _evaluate(DateTime day, DateTime now) {
    if (_suppressed) return _Target.none;
    if (!TimeUtils.isSameDay(day, now)) return _Target.today;
    return widget.bodyKey.currentState?.nowLineOutOfView == true
        ? _Target.now
        : _Target.none;
  }

  void _onTap(_Target target) {
    if (target == _Target.none) return;
    setState(() => _suppressed = true);
    _suppressTimer?.cancel();
    _suppressTimer = Timer(_suppressAfterTap, () {
      if (mounted) setState(() => _suppressed = false);
    });

    if (target == _Target.today) {
      // 换日由 CalendarBody 负责滚到「当前时刻 − 2h」（§6.3）
      ref.read(currentDateProvider.notifier).state = TimeUtils.dayStartOf(
        DateTime.now(),
      );
      return;
    }
    final body = widget.bodyKey.currentState;
    body?.jumpToOffset(body.centeredNowOffset());
  }

  @override
  Widget build(BuildContext context) {
    final day = ref.watch(currentDateProvider);
    final now = ref.watch(currentTimeProvider);
    final target = _evaluate(day, now);
    final minimum = UiScale.minTouchTargetOf(context);
    final label = switch (target) {
      _Target.now => '回现在',
      _Target.today => '回今天',
      _Target.none => '',
    };
    final value = switch (target) {
      _Target.now => TimeUtils.hhmm(now),
      _Target.today => TimeUtils.shortDate(now),
      _Target.none => '',
    };

    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final animDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : AppConstants.backToNowFadeIn;
    final pillVisible = target != _Target.none;
    final pill = ExcludeSemantics(
      excluding: !pillVisible,
      child: IgnorePointer(
        ignoring: !pillVisible,
        child: AnimatedOpacity(
          opacity: pillVisible ? 1 : 0,
          duration: animDuration,
          child: widget.topAction != null && !pillVisible
              ? const SizedBox.shrink()
              : Padding(
                  padding: EdgeInsets.only(
                    top: widget.topAction != null ? AppConstants.sm : 0,
                  ),
                  child: FilledButton(
                    key: const Key('backToNowButton'),
                    style: FilledButton.styleFrom(
                      minimumSize: Size(minimum, minimum),
                      backgroundColor: dark
                          ? scheme.surfaceContainerHigh
                          : AppColors.cardSurface,
                      foregroundColor:
                          dark ? scheme.primary : AppColors.primary,
                      elevation: 2,
                      shadowColor: const Color(0x1F111827),
                      side: BorderSide(
                        color: dark ? scheme.outlineVariant : AppColors.divider,
                        width: 1.0,
                      ),
                      shape: const StadiumBorder(),
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.padded,
                      textStyle: Theme.of(context).textTheme.labelMedium,
                    ),
                    onPressed: () => _onTap(target),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(label),
                        if (pillVisible) Text(' · $value'),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );

    return Positioned(
      left: AppConstants.backToNowRight,
      right: AppConstants.backToNowRight,
      bottom: AppConstants.inlineBarGap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          if (widget.topAction != null) widget.topAction!,
          if (widget.topAction != null && animDuration > Duration.zero)
            AnimatedSize(
              duration: animDuration,
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomRight,
              child: pill,
            )
          else
            pill,
        ],
      ),
    );
  }
}
