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
///
/// 极致渲染优化：
/// - 顶层不再 `ref.watch(currentDateProvider)` 或 `visibleDayCountsProvider`，
///   订阅彻底下沉至月份标签与单格 `_ReactiveWeekCell`，切天仅重建旧/新 2 个格子；
/// - 两端 `_EdgeFade` 仅在强度值真实变化时刷新，正常 2000~2100 年区间内 0 次重绘；
/// - 高速惯性甩动期自动节流下游逐格换日风暴，减速/停止瞬间一步精准落位。
class WeekStrip extends ConsumerStatefulWidget {
  const WeekStrip({
    super.key,
    this.onHeaderSwipeLeft,
    this.onHeaderSwipeRight,
    this.backgroundColor,
  });

  final VoidCallback? onHeaderSwipeLeft;
  final VoidCallback? onHeaderSwipeRight;
  final Color? backgroundColor;

  static Object? _monthRowHeightCacheKey;
  static double? _monthRowHeightCacheValue;

  static double monthRowHeightOf(BuildContext context) {
    final style = _monthLabelStyle(Theme.of(context).textTheme);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final minTouch = UiScale.minTouchTargetOf(context);
    final cacheKey = Object.hash(style, scaler, direction, minTouch);
    if (_monthRowHeightCacheKey == cacheKey &&
        _monthRowHeightCacheValue != null) {
      return _monthRowHeightCacheValue!;
    }
    final value = math.max(
      minTouch,
      _measureText(context, '12月', style).height +
          AppConstants.weekCellVPadding * 2,
    );
    _monthRowHeightCacheKey = cacheKey;
    _monthRowHeightCacheValue = value;
    return value;
  }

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
  /// - 慢拖保持 1:1 实时跟手；
  /// - 高速惯性甩动（单帧位移 > 0.45 格宽）暂缓逐格轰炸下方日视图，待减速/停止瞬间精准落位。
  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null) _userScrolling = true;
      return false;
    }
    if (!_userScrolling) return false;
    if (notification is ScrollUpdateNotification) {
      final index = _indexOfOffset(notification.metrics.pixels);
      _centeredIndex = index;
      final isFastFling =
          notification.dragDetails == null &&
          (notification.scrollDelta?.abs() ?? 0.0) > _cellWidth * 0.45;
      if (!isFastFling) {
        _selectDay(_dateAt(index));
      }
      return false;
    }
    if (notification is ScrollEndNotification) {
      _userScrolling = false;
      final index = _indexOfOffset(notification.metrics.pixels);
      _centeredIndex = index;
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
    // 仅通过 ref.listen 响应外部日期变化驱动居中滚动，顶层周条 0 次因切天重建。
    ref.listen<DateTime>(currentDateProvider, (_, next) {
      _requestCenter(_indexOf(next));
    });

    final metrics = _WeekCellMetrics.of(context);
    final widthChanged = metrics.width != _cellWidth;
    _cellWidth = metrics.width;
    if (widthChanged) {
      _userScrolling = false;
      _requestCenter(_indexOf(ref.read(currentDateProvider)), jump: true);
    } else if (_centeredIndex < 0) {
      _requestCenter(_indexOf(ref.read(currentDateProvider)), jump: true);
    }

    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final monthHeight = WeekStrip.monthRowHeightOf(context);
    final dividerThickness = dark ? 1.0 : AppConstants.hairlineDivider;
    final headerSwipeEnabled =
        widget.onHeaderSwipeLeft != null || widget.onHeaderSwipeRight != null;

    final stripBg =
        widget.backgroundColor ??
        (dark ? theme.scaffoldBackgroundColor : AppColors.cardSurface);

    return RepaintBoundary(
      child: SizedBox(
        height:
            AppConstants.weekMonthTopPad +
            monthHeight +
            AppConstants.weekMonthBottomPad +
            metrics.height +
            dividerThickness,
        child: ColoredBox(
          color: stripBg,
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
                    child: _WeekMonthLabel(dark: dark),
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
                            addAutomaticKeepAlives: false,
                            addRepaintBoundaries: false,
                            itemBuilder: (context, i) {
                              final date = _dateAt(i);
                              return _ReactiveWeekCell(
                                key: ValueKey<int>(i),
                                date: date,
                                width: _cellWidth,
                                height: constraints.maxHeight,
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
                            backgroundColor: stripBg,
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
                            backgroundColor: stripBg,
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
                      : AppColors.divider.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WeekMonthLabel extends ConsumerWidget {
  const _WeekMonthLabel({required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final month = ref.watch(currentDateProvider.select((d) => d.month));
    final theme = Theme.of(context);
    return Text(
      '$month月',
      textAlign: TextAlign.center,
      style: _monthLabelStyle(theme.textTheme)?.copyWith(
        color: dark ? theme.colorScheme.onSurface : AppColors.titleDark,
      ),
    );
  }
}

class _ReactiveWeekCell extends ConsumerWidget {
  const _ReactiveWeekCell({
    super.key,
    required this.date,
    required this.width,
    required this.height,
    required this.onTap,
  });

  final DateTime date;
  final double width;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(
      currentDateProvider.select((d) => TimeUtils.isSameDay(d, date)),
    );
    final hasRecords = ref.watch(
      visibleDayCountsProvider.select((v) => (v.value?[date] ?? 0) > 0),
    );
    final isToday = ref.watch(
      currentTimeProvider.select((t) => TimeUtils.isSameDay(t, date)),
    );
    return WeekCell(
      date: date,
      width: width,
      height: height,
      selected: selected,
      isToday: isToday,
      eventCount: hasRecords ? 1 : 0,
      onTap: onTap,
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
  const _WeekCellMetrics(this.width, this.height, this.dayNumberWidths);

  final double width;
  final double height;
  final List<double> dayNumberWidths;

  static Object? _cacheKey;
  static _WeekCellMetrics? _cacheValue;

  factory _WeekCellMetrics.of(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final labelStyle = textTheme.labelMedium;
    final numberStyle = _dayNumberStyle(textTheme);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final minimum = UiScale.minTouchTargetOf(context);
    final key = Object.hash(labelStyle, numberStyle, scaler, direction, minimum);
    if (_cacheKey == key && _cacheValue != null) {
      return _cacheValue!;
    }

    // 中文星期名（周一~周日）均为 2 个等宽全角字符，数字样式启用了 tabularFigures（等宽数字）；
    // 只需测量 3 个样本替代原先 38 次同步 TextPainter 排版，大幅缩短首帧耗时。
    final weekday = _measureText(
      context,
      TimeUtils.weekdayFullNames.first,
      labelStyle,
    );
    final singleDigit = _measureText(context, '8', numberStyle);
    final doubleDigit = _measureText(context, '28', numberStyle);
    final dayNumberWidths = List<double>.generate(
      32,
      (d) => d < 10 ? singleDigit.width : doubleDigit.width,
      growable: false,
    );
    final maxNumberWidth = math.max(singleDigit.width, doubleDigit.width);
    final maxNumberHeight = math.max(singleDigit.height, doubleDigit.height);

    final numberWidth =
        maxNumberWidth +
        2 *
            (AppConstants.todayDotSize +
                AppConstants.todayDotRing +
                AppConstants.weekCellPadding);
    final result = _WeekCellMetrics(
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
            maxNumberHeight +
            AppConstants.densityBarGap +
            AppConstants.densityBarHeight +
            AppConstants.weekCellVPadding * 2,
      ),
      dayNumberWidths,
    );
    _cacheKey = key;
    _cacheValue = result;
    return result;
  }
}

enum _Edge { left, right }

/// 两端渐隐，提示可横滑（D36）。
/// 仅当量化后的强度值真正改变时才刷新（2000~2100 百年范围内 99.999% 恒为 1.0），
/// 彻底消除原先横滑期间 120Hz 空转重建渐变层的开销。
class _EdgeFade extends StatefulWidget {
  const _EdgeFade({
    required this.edge,
    required this.controller,
    required this.height,
    required this.backgroundColor,
  });

  final _Edge edge;
  final ScrollController controller;
  final double height;
  final Color backgroundColor;

  @override
  State<_EdgeFade> createState() => _EdgeFadeState();
}

class _EdgeFadeState extends State<_EdgeFade> {
  double _strength = 1.0;

  @override
  void initState() {
    super.initState();
    _strength = _computeStrength();
    widget.controller.addListener(_onScrollChanged);
  }

  @override
  void didUpdateWidget(covariant _EdgeFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScrollChanged);
      widget.controller.addListener(_onScrollChanged);
    }
    _strength = _computeStrength();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScrollChanged);
    super.dispose();
  }

  double _computeStrength() {
    final c = widget.controller;
    final ready = c.hasClients && c.position.hasContentDimensions;
    final extent = ready
        ? switch (widget.edge) {
            _Edge.left => c.offset,
            _Edge.right => c.position.maxScrollExtent - c.offset,
          }
        : 1.0 * AppConstants.weekEdgeFadeWidth;
    final raw = (extent / AppConstants.weekEdgeFadeWidth).clamp(0.0, 1.0);
    return (raw * 20).round() / 20.0;
  }

  void _onScrollChanged() {
    final next = _computeStrength();
    if (next != _strength && mounted) {
      setState(() => _strength = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_strength <= 0) return const SizedBox.shrink();
    final bg = widget.backgroundColor;
    return IgnorePointer(
      child: SizedBox(
        width: AppConstants.weekEdgeFadeWidth,
        height: widget.height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: widget.edge == _Edge.left
                  ? Alignment.centerLeft
                  : Alignment.centerRight,
              end: widget.edge == _Edge.left
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              colors: <Color>[
                bg.withValues(alpha: _strength),
                bg.withValues(alpha: 0),
              ],
            ),
          ),
        ),
      ),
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
    final theme = Theme.of(context);
    final tokens = theme.extension<TimelineTokens>()!;
    final dark = theme.brightness == Brightness.dark;
    final hasRecords = eventCount > 0;
    final faded = !selected && !hasRecords ? tokens.fadedText : null;
    final textColor = selected
        ? tokens.selectedCellText
        : (!hasRecords ? tokens.axisLabel : tokens.unselectedText);
    final densityColor = selected
        ? AppColors.onPrimary.withValues(
            alpha: AppConstants.blockDarkStripeAlpha,
          )
        : (faded ?? (dark ? AppColors.primaryDarkTheme : AppColors.primary));

    final textTheme = theme.textTheme;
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
                          // 今天＝日号右侧 4dp danger 红点（用 Border 替代 BoxShadow 避开阴影管线）
                          if (isToday)
                            Positioned(
                              top:
                                  AppConstants.todayDotTop -
                                  (selected ? AppConstants.todayDotRing : 0),
                              left:
                                  (width - AppConstants.weekCellPadding * 2) /
                                      2 +
                                  _WeekCellMetrics.of(
                                        context,
                                      ).dayNumberWidths[date.day.clamp(1, 31)] /
                                      2 +
                                  AppConstants.weekCellPadding +
                                  (selected ? 0 : AppConstants.todayDotRing),
                              child: Container(
                                key: const Key('weekTodayDot'),
                                width:
                                    AppConstants.todayDotSize +
                                    (selected
                                        ? AppConstants.todayDotRing * 2
                                        : 0),
                                height:
                                    AppConstants.todayDotSize +
                                    (selected
                                        ? AppConstants.todayDotRing * 2
                                        : 0),
                                decoration: BoxDecoration(
                                  color: tokens.nowLine,
                                  shape: BoxShape.circle,
                                  border: selected
                                      ? Border.all(
                                          color: AppColors.onPrimary,
                                          width: AppConstants.todayDotRing,
                                        )
                                      : null,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppConstants.densityBarGap),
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

/// 按 14 天对齐的日期计数窗口键：常规左右翻天与周条拖拽落在同一桶内，
/// 彻底避免每切 1 天就销毁并重建一次 SQLite 范围查询流。
final _visibleDayCountAnchorProvider = Provider.autoDispose<DateTime>((ref) {
  final selected = TimeUtils.dayStartOf(ref.watch(currentDateProvider));
  final ordinal =
      DateTime.utc(selected.year, selected.month, selected.day)
          .millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
  final bucketStartOrdinal = (ordinal ~/ 14) * 14;
  final utc = DateTime.fromMillisecondsSinceEpoch(
    bucketStartOrdinal * Duration.millisecondsPerDay,
    isUtc: true,
  );
  return DateTime(utc.year, utc.month, utc.day);
});

/// 可见日格的事件条数（密度条），按日聚合；按 14 天桶覆盖前后共 56 天
final visibleDayCountsProvider = StreamProvider<Map<DateTime, int>>((ref) {
  final anchor = ref.watch(_visibleDayCountAnchorProvider);
  return ref
      .watch(eventRepositoryProvider)
      .watchEventCountByDay(
        anchor.subtract(const Duration(days: 21)),
        anchor.add(const Duration(days: 35)),
      );
});
