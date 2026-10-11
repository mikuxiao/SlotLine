import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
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
  });

  final GlobalKey<CalendarBodyState> bodyKey;
  final Listenable scrollSettled;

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
      ref.read(currentDateProvider.notifier).state =
          TimeUtils.dayStartOf(DateTime.now());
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
    final tokens = context.timelineTokens;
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

    return Positioned(
      right: AppConstants.backToNowRight,
      bottom: AppConstants.backToNowBottom,
      child: AnimatedOpacity(
        opacity: target == _Target.none ? 0 : 1,
        duration: target == _Target.none
            ? AppConstants.backToNowFadeOut
            : AppConstants.backToNowFadeIn,
        child: IgnorePointer(
          ignoring: target == _Target.none,
          child: Padding(
            // 命中区外扩 6dp（D40）
            padding: const EdgeInsets.all(AppConstants.backToNowHitPadding),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.selectedCell,
                borderRadius:
                    BorderRadius.circular(AppConstants.backToNowHeight / 2),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: () => _onTap(target),
                  borderRadius: BorderRadius.circular(
                      AppConstants.backToNowHeight / 2),
                  child: SizedBox(
                    height: AppConstants.backToNowHeight,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            label,
                            style: AppTextStyles.pill
                                .copyWith(color: AppColors.onPrimary),
                          ),
                          if (target != _Target.none) ...<Widget>[
                            Text(
                              ' · ',
                              style: AppTextStyles.pill
                                  .copyWith(color: AppColors.onPrimary),
                            ),
                            Text(
                              value,
                              style: AppTextStyles.pillTarget
                                  .copyWith(color: AppColors.onPrimary),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
