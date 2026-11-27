import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/providers.dart';

TextStyle? _monthLabelStyle(TextTheme textTheme) =>
    textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
      fontFeatures: AppTextStyles.tabularFigures,
    );

TextStyle? _dayNumberStyle(TextTheme textTheme) =>
    textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
      fontFeatures: AppTextStyles.tabularFigures,
    );

/// 七列周条（T51，D36/D45③；滑动换日＝D47，拖动中实时换日＝D56）：**居中格＝当前日**，
/// 手指拖着走的每一格只要越过中心就立刻换日（下面的时间轴同步跟上），
/// 松手再吸附到中心格；点任意日号也换日并把那一格滑到中心。
/// 选中＝主色实心块＋白字，今天＝右侧 4dp 红点，不画横线。
class WeekStrip extends ConsumerStatefulWidget {
  const WeekStrip({
    super.key,
    this.onHeaderSwipeLeft,
    this.onHeaderSwipeRight,
  });

  final VoidCallback? onHeaderSwipeLeft;
  final VoidCallback? onHeaderSwipeRight;

  static double monthRowHeightOf(BuildContext context) => math.max(
    UiScale.minTouchTargetOf(context),
    _measureText(
          context,
          '12月',
          _monthLabelStyle(Theme.of(context).textTheme),
        ).height +
        AppConstants.weekCellVPadding * 2,
  );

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
  double _cellWidth = AppConstants.weekCellWidth;

  /// 手指／惯性正在驱动这条条子（D56 live follow 的开关）
  bool _userScrolling = false;
  double? _headerSwipeStartX;
  double _headerSwipeDx = 0;

  /// 正午锚定，避开跨夏令时导致的 ±1 天
  static int _indexOf(DateTime day) {
    final target = DateTime(day.year, day.month, day.day, 12);
    final anchor = DateTime(_epoch.year, _epoch.month, _epoch.day, 12);
    return target.difference(anchor).inDays;
  }

  static DateTime _dateAt(int index) =>
      DateTime(_epoch.year, _epoch.month, _epoch.day + index);

  /// 左右内缩量＝(视口 − 一格)/2，于是「第 i 格居中」恒等于 offset ＝ i × 格宽
  double _padOf(double viewport) => math.max(0, (viewport - _cellWidth) / 2);

  double _offsetOf(int index) => index * _cellWidth;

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
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpTo(clamped);
    } else {
      _controller.animateTo(
        clamped,
        duration: AppConstants.weekSnapDuration,
        curve: Curves.easeOutCubic,
      );
    }
  }

  /// 滚动事件统一入口（D56）：条子只认「用户手指／惯性」驱动的那段。
  /// · 拖动中＝中心格落到哪天，当前日就是哪天，下面时间轴实时跟着换；
  /// · 松手停＝吸附到最接近中心的格并认它；
  /// · 程序化 animateTo（回今天、点日号）＝不逐个换日，否则一路跨十几格
  ///   会把跳转链变成十几次日视图重排。
  /// 吸附动画必须排到下一帧——ScrollEnd 回调跑在 IdleScrollActivity.onEnter 里，
  /// 同帧 beginActivity 会被上层覆盖（同 M2 选区重开的坑）。
  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null) _userScrolling = true;
      return false;
    }
    if (!_userScrolling) return false;
    if (notification is ScrollUpdateNotification) {
      final index = _indexOfOffset(notification.metrics.pixels);
      _centeredIndex = index; // 滑到哪认哪格，反过来别让 _requestCenter 抢手势
      _selectDay(_dateAt(index));
      return false;
    }
    if (notification is ScrollEndNotification) {
      _userScrolling = false;
      final index = _indexOfOffset(notification.metrics.pixels);
      _selectDay(_dateAt(index));
      _scheduleCenter(index);
    }
    return false;
  }

  int _indexOfOffset(double pixels) =>
      (pixels / _cellWidth).round().clamp(0, _totalDays - 1).toInt();

  void _scheduleCenter(int index, {bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      if (jump) {
        _controller.jumpTo(_offsetOf(index));
      } else {
        _animateTo(_offsetOf(index));
      }
    });
  }

  /// 外部换日（回今天、点日号）＝把目标格滑到中心
  void _requestCenter(int index, {bool jump = false}) {
    if (_centeredIndex == index && !jump) return;
    _centeredIndex = index;
    if (_userScrolling) return;
    _scheduleCenter(index, jump: jump);
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(currentDateProvider);
    final index = _indexOf(selected);
    final counts =
        ref.watch(visibleDayCountsProvider).value ?? const <DateTime, int>{};
    final metrics = _WeekCellMetrics.of(context);
    final widthChanged = metrics.width != _cellWidth;
    _cellWidth = metrics.width;
    if (widthChanged) _userScrolling = false;
    _requestCenter(index, jump: widthChanged);

    final theme = Theme.of(context);
    final dark = context.isDark;
    final monthHeight = WeekStrip.monthRowHeightOf(context);
    final dividerThickness = dark ? 1.0 : AppConstants.hairlineDivider;
    final headerSwipeEnabled =
        widget.onHeaderSwipeLeft != null || widget.onHeaderSwipeRight != null;

    return SizedBox(
      height:
          AppConstants.weekMonthTopPad +
          monthHeight +
          AppConstants.weekMonthBottomPad +
          metrics.height +
          dividerThickness,
      child: ColoredBox(
        color: dark ? theme.scaffoldBackgroundColor : AppColors.cardSurface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const SizedBox(height: AppConstants.weekMonthTopPad),
            GestureDetector(
              key: const Key('weekStripHeaderSwipeArea'),
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragDown: headerSwipeEnabled
                  ? (d) {
                      _headerSwipeStartX = d.localPosition.dx;
                      _headerSwipeDx = 0;
                    }
                  : null,
              onHorizontalDragUpdate: headerSwipeEnabled
                  ? (d) {
                      _headerSwipeDx = _headerSwipeStartX != null
                          ? (d.localPosition.dx - _headerSwipeStartX!)
                          : (_headerSwipeDx + d.delta.dx);
                    }
                  : null,
              onHorizontalDragEnd: headerSwipeEnabled
                  ? (d) {
                      final vx = d.primaryVelocity ?? 0;
                      final dx = _headerSwipeDx;
                      _headerSwipeStartX = null;
                      _headerSwipeDx = 0;
                      if (vx < -120 || dx <= -28) {
                        widget.onHeaderSwipeLeft?.call();
                      } else if (vx > 120 || dx >= 28) {
                        widget.onHeaderSwipeRight?.call();
                      }
                    }
                  : null,
              onHorizontalDragCancel: headerSwipeEnabled
                  ? () {
                      _headerSwipeStartX = null;
                      _headerSwipeDx = 0;
                    }
                  : null,
              child: SizedBox(
                height: monthHeight,
                child: Align(
                  alignment: Alignment.center,
                  child: Text(
                    '${selected.month}月',
                    textAlign: TextAlign.center,
                    style: _monthLabelStyle(theme.textTheme)?.copyWith(
                      color: dark
                          ? theme.colorScheme.onSurface
                          : AppColors.titleDark,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppConstants.weekMonthBottomPad),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final pad = _padOf(constraints.maxWidth);
                  return Stack(
                    children: <Widget>[
                      NotificationListener<ScrollNotification>(
                        onNotification: _onScroll,
                        child: ListView.builder(
                          controller: _controller,
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          padding: EdgeInsets.symmetric(horizontal: pad),
                          itemExtent: _cellWidth,
                          itemCount: _totalDays,
                          itemBuilder: (context, i) {
                            final date = _dateAt(i);
                            return WeekCell(
                              key: ValueKey<int>(i),
                              date: date,
                              width: _cellWidth,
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
            // 顶栏极细分割线（0.5dp #E5E7EB）
            SizedBox(
              height: dividerThickness,
              child: ColoredBox(
                color: dark
                    ? context.timelineTokens.trackBorder
                    : AppColors.divider,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Size _measureText(BuildContext context, String text, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final size = painter.size;
  painter.dispose();
  return size;
}

class _WeekCellMetrics {
  const _WeekCellMetrics(this.width, this.height);

  final double width;
  final double height;

  factory _WeekCellMetrics.of(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    Size largest(Iterable<String> labels, TextStyle? style) =>
        labels.fold(Size.zero, (size, label) {
          final measured = _measureText(context, label, style);
          return Size(
            math.max(size.width, measured.width),
            math.max(size.height, measured.height),
          );
        });

    final weekday = largest(TimeUtils.weekdayFullNames, textTheme.labelMedium);
    final number = largest(
      Iterable.generate(31, (i) => '${i + 1}'),
      _dayNumberStyle(textTheme),
    );
    final minimum = UiScale.minTouchTargetOf(context);
    final numberWidth =
        number.width +
        2 *
            (AppConstants.todayDotSize +
                AppConstants.todayDotRing +
                AppConstants.weekCellPadding);
    return _WeekCellMetrics(
      math
          .max(
            math.max(AppConstants.weekCellWidth, minimum),
            math.max(weekday.width, numberWidth) +
                AppConstants.weekCellPadding * 2,
          )
          .ceilToDouble(),
      math.max(
        minimum,
        weekday.height +
            number.height +
            AppConstants.densityBarGap +
            AppConstants.densityBarHeight +
            AppConstants.weekCellVPadding * 2,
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
    required this.width,
    required this.height,
    required this.selected,
    required this.isToday,
    required this.eventCount,
    required this.onTap,
  });

  final DateTime date;
  final double width;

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
    // 无记录日仍是有效可点日期（§9.2/§9.4），文字改用 axisLabel 保证 ≥4.5:1 对比度；
    // 密度条保留 fadedText 区分有无记录层次。
    final textColor = selected
        ? tokens.selectedCellText
        : (!hasRecords ? tokens.axisLabel : tokens.unselectedText);
    final densityColor = selected
        ? AppColors.onPrimary.withValues(
            alpha: AppConstants.blockDarkStripeAlpha,
          )
        : (faded ?? (dark ? AppColors.primaryDarkTheme : AppColors.primary));

    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: selected,
      label:
          '${date.year}年${date.month}月${date.day}日 '
          '${TimeUtils.weekdayFull(date)}${isToday ? '，今天' : ''}',
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: Center(
          child: SizedBox(
            width: width,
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
                      style: textTheme.labelMedium?.copyWith(color: textColor),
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
                            style: _dayNumberStyle(
                              textTheme,
                            )?.copyWith(color: textColor),
                          ),
                          // 今天＝日号右侧 4dp danger 红点（D45③）；选中格底是主色，描边才压得住
                          if (isToday)
                            Positioned(
                              top: AppConstants.todayDotTop,
                              left:
                                  (width - AppConstants.weekCellPadding * 2) /
                                      2 +
                                  _measureText(
                                        context,
                                        '${date.day}',
                                        _dayNumberStyle(textTheme),
                                      ).width /
                                      2 +
                                  AppConstants.weekCellPadding +
                                  AppConstants.todayDotRing,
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
