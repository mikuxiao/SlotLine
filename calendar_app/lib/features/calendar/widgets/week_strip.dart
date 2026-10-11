import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/providers.dart';

/// 七列周条（T51，D36/D45③；滑动换日＝D47）：**居中格＝当前日**，
/// 横滑松手吸附到中心格即换日，点任意日号也换日并把那一格滑到中心。
/// 选中＝主色实心块＋白字，今天＝右侧 4dp 红点，不画横线。
class WeekStrip extends ConsumerStatefulWidget {
  const WeekStrip({super.key});

  @override
  ConsumerState<WeekStrip> createState() => _WeekStripState();
}

class _WeekStripState extends ConsumerState<WeekStrip> {
  /// 虚拟日格的起算日：居中吸附要求选中格左右都有余量，故不能只渲染本周 9 格
  static final DateTime _epoch = DateTime(2000, 1, 1);
  static final DateTime _epochEnd = DateTime(2100, 1, 1);

  static int get _totalDays => _epochEnd.difference(_epoch).inDays;

  late final ScrollController _controller = ScrollController(
    initialScrollOffset: _offsetOf(_indexOf(ref.read(currentDateProvider))),
  );
  int _centeredIndex = -1;

  /// 正午锚定，避开跨夏令时导致的 ±1 天
  static int _indexOf(DateTime day) {
    final target = DateTime(day.year, day.month, day.day, 12);
    final anchor = DateTime(_epoch.year, _epoch.month, _epoch.day, 12);
    return target.difference(anchor).inDays;
  }

  static DateTime _dateAt(int index) =>
      DateTime(_epoch.year, _epoch.month, _epoch.day + index);

  /// 左右内缩量＝(视口 − 一格)/2，于是「第 i 格居中」恒等于 offset ＝ i × 格宽
  static double _padOf(double viewport) =>
      (viewport - AppConstants.weekCellWidth) / 2;

  static double _offsetOf(int index) => index * AppConstants.weekCellWidth;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _selectDay(DateTime day) {
    final notifier = ref.read(currentDateProvider.notifier);
    if (!TimeUtils.isSameDay(notifier.state, day)) notifier.state = day;
  }

  void _animateTo(double target) {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    if (!position.hasContentDimensions) return;
    final clamped = target
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if ((clamped - position.pixels).abs() < 0.5) return;
    _controller.animateTo(
      clamped,
      duration: AppConstants.weekSnapDuration,
      curve: Curves.easeOutCubic,
    );
  }

  /// 松手／惯性滚停：把最接近视口中心的格吸附到正中，并认它作当前日。
  /// 吸附动画必须排到下一帧——本回调跑在 IdleScrollActivity.onEnter 里，
  /// 同帧 beginActivity 会被上层覆盖（同 M2 选区重开的坑）。
  bool _onScrollEnd(ScrollEndNotification notification) {
    final index = (notification.metrics.pixels / AppConstants.weekCellWidth)
        .round()
        .clamp(0, _totalDays - 1)
        .toInt();
    _selectDay(_dateAt(index));
    _scheduleCenter(index);
    return false;
  }

  void _scheduleCenter(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _animateTo(_offsetOf(index));
    });
  }

  /// 外部换日（回今天、点日号）＝把目标格滑到中心
  void _requestCenter(int index) {
    if (_centeredIndex == index) return;
    _centeredIndex = index;
    _scheduleCenter(index);
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(currentDateProvider);
    final index = _indexOf(selected);
    final counts =
        ref.watch(visibleDayCountsProvider).value ?? const <DateTime, int>{};
    _requestCenter(index);

    final theme = Theme.of(context);
    return SizedBox(
      height: AppConstants.weekStripHeight,
      child: ColoredBox(
        color: theme.scaffoldBackgroundColor,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const SizedBox(height: AppConstants.weekMonthTopPad),
            // 备案5 的 .datebar 顶部：居中「10月」行，跟着当前日走（D43）
            Text(
              '${selected.month}月',
              textAlign: TextAlign.center,
              style: AppTextStyles.monthLabel.copyWith(
                color: context.timelineTokens.axisLabel,
              ),
            ),
            const SizedBox(height: AppConstants.weekMonthBottomPad),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final pad = _padOf(constraints.maxWidth);
                  return Stack(
                    children: <Widget>[
                      NotificationListener<ScrollEndNotification>(
                        onNotification: _onScrollEnd,
                        child: ListView.builder(
                          controller: _controller,
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          padding: EdgeInsets.symmetric(horizontal: pad),
                          itemExtent: AppConstants.weekCellWidth,
                          itemCount: _totalDays,
                          itemBuilder: (context, i) {
                            final date = _dateAt(i);
                            return WeekCell(
                              key: ValueKey<int>(i),
                              date: date,
                              height: constraints.maxHeight,
                              selected: i == index,
                              isToday: TimeUtils.isSameDay(
                                date,
                                DateTime.now(),
                              ),
                              eventCount:
                                  counts[TimeUtils.dayStartOf(date)] ?? 0,
                              onTap: () => _selectDay(date),
                            );
                          },
                        ),
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        child: _EdgeFade(
                          edge: _Edge.left,
                          controller: _controller,
                          height: constraints.maxHeight,
                        ),
                      ),
                      Positioned(
                        right: 0,
                        top: 0,
                        bottom: 0,
                        child: _EdgeFade(
                          edge: _Edge.right,
                          controller: _controller,
                          height: constraints.maxHeight,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            // 备案5 .datebar 的下边框（用 §9.1 divider token，不用 M3 默认 outlineVariant）
            SizedBox(
              height: 1,
              child: ColoredBox(color: context.timelineTokens.trackBorder),
            ),
          ],
        ),
      ),
    );
  }
}

enum _Edge { left, right }

/// 两端渐隐，提示可横滑（D36）
class _EdgeFade extends StatelessWidget {
  const _EdgeFade({
    required this.edge,
    required this.controller,
    required this.height,
  });

  final _Edge edge;
  final ScrollController controller;
  final double height;

  @override
  Widget build(BuildContext context) {
    final background = Theme.of(context).scaffoldBackgroundColor;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        // hasClients 早于内容尺寸就绪，直接读 maxScrollExtent 会踩空值。
        final ready =
            controller.hasClients && controller.position.hasContentDimensions;
        final extent = ready
            ? switch (edge) {
                _Edge.left => controller.offset,
                _Edge.right =>
                  controller.position.maxScrollExtent - controller.offset,
              }
            : switch (edge) {
                _Edge.left => 0.0,
                _Edge.right => double.infinity,
              };
        final strength = (extent / AppConstants.weekEdgeFadeWidth).clamp(
          0.0,
          1.0,
        );
        if (strength <= 0) return const SizedBox.shrink();
        return IgnorePointer(
          child: Container(
            width: AppConstants.weekEdgeFadeWidth,
            height: height,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: edge == _Edge.left
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                end: edge == _Edge.left
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                colors: <Color>[
                  background.withValues(alpha: strength),
                  background.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class WeekCell extends StatelessWidget {
  const WeekCell({
    super.key,
    required this.date,
    required this.height,
    required this.selected,
    required this.isToday,
    required this.eventCount,
    required this.onTap,
  });

  final DateTime date;

  /// 行高由外层给定：ListView 给格子的只是松散约束，不显式撑满的话选中底色
  /// 会矮于一行，末行的密度条就溢到框外被裁（D47 真机截图踩到）。
  final double height;
  final bool selected;
  final bool isToday;
  final int eventCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.timelineTokens;
    final dark = context.isDark;
    final hasRecords = eventCount > 0;
    final faded = !selected && !hasRecords ? tokens.fadedText : null;
    final textColor = selected
        ? tokens.selectedCellText
        : (faded ?? tokens.unselectedText);
    final densityColor = selected
        ? AppColors.onPrimary.withValues(
            alpha: AppConstants.blockDarkStripeAlpha,
          )
        : (faded ?? (dark ? AppColors.primaryDarkTheme : AppColors.primary));

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: SizedBox(
          width: AppConstants.weekCellWidth,
          height: height - AppConstants.weekCellVPadding * 2,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: selected ? tokens.selectedCell : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadius.event),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppConstants.weekCellPadding,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(
                    TimeUtils.weekdayFull(date),
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    style: AppTextStyles.weekLabel.copyWith(color: textColor),
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: Stack(
                      alignment: Alignment.topCenter,
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        Text(
                          '${date.day}',
                          textAlign: TextAlign.center,
                          style: AppTextStyles.weekDayNumber.copyWith(
                            color: textColor,
                          ),
                        ),
                        // 今天＝日号右侧 4dp danger 红点（D45③）；选中格底是主色，描边才压得住
                        if (isToday)
                          Positioned(
                            top: AppConstants.todayDotTop,
                            left:
                                (AppConstants.weekCellWidth -
                                        AppConstants.weekCellPadding * 2) /
                                    2 +
                                AppConstants.todayDotOffset,
                            child: Container(
                              key: const Key('weekTodayDot'),
                              width: AppConstants.todayDotSize,
                              height: AppConstants.todayDotSize,
                              decoration: BoxDecoration(
                                color: tokens.nowLine,
                                shape: BoxShape.circle,
                                boxShadow: <BoxShadow>[
                                  if (selected)
                                    BoxShadow(
                                      color: AppColors.onPrimary,
                                      spreadRadius: AppConstants.todayDotRing,
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  SizedBox(height: AppConstants.densityBarGap),
                  Container(
                    key: const Key('weekDensityBar'),
                    width: AppConstants.densityBarWidth,
                    height: AppConstants.densityBarHeight,
                    decoration: BoxDecoration(
                      color: densityColor,
                      borderRadius: BorderRadius.circular(
                        AppConstants.densityBarRadius,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 可见日格的事件条数（密度条），按日聚合；窗口跟着居中格走
final visibleDayCountsProvider = StreamProvider<Map<DateTime, int>>((ref) {
  final selected = TimeUtils.dayStartOf(ref.watch(currentDateProvider));
  const span = Duration(days: 5);
  return ref
      .watch(eventRepositoryProvider)
      .watchEventCountByDay(selected.subtract(span), selected.add(span));
});
