import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/settings_provider.dart';
import 'checkin_stats_sheet.dart';
import 'node_category_deck.dart';

/// 顶栏 / 清单顶部的目标概览卡片（浅灰底、纯白卡片 + 1dp 极浅冷灰边框 + 极轻投影）：
/// - 每日基准目标固定为 1 项，左侧单层渐变进度环内展示 `$done/$dailyGoal` 与达成状态，超额时在右上角叠加 `+$extraDone` 胶囊角标；
/// - 右侧仅保留绿字主行 + 胶囊操作区（打开统计、节点面板、已完成）。
class ProgressOverviewCard extends ConsumerWidget {
  const ProgressOverviewCard({
    super.key,
    required this.day,
    this.onOpenDeck,
    this.isPrimaryPage = true,
  });

  static const int dailyGoal = 1;

  final DateTime day;
  final VoidCallback? onOpenDeck;

  /// 当作为 PageView 预加载的相邻页渲染时为 false，避免与主页面产生重复静态 Key。
  final bool isPrimaryPage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final events = ref.watch(eventsProvider(day)).value ?? const [];
    // 返回整型完成计数（值相等），彻底消除 Set 引用相等假性 select 导致的跨日 3 卡连环重建。
    final done = ref.watch(
      eventAxisProvider.select((s) {
        final doneIds = s.doneEventIds;
        var count = 0;
        for (final e in events) {
          if (doneIds.contains(e.id)) count++;
        }
        return count;
      }),
    );
    final extraDone = math.max(0, done - dailyGoal);
    final goalMet = done >= dailyGoal;
    final ringProgress = (done / dailyGoal).clamp(0.0, 1.0);

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = theme.extension<TimelineTokens>()!;
    final dark = theme.brightness == Brightness.dark;

    final success = dark ? const Color(0xFF34D399) : const Color(0xFF059669);
    final ringColor = goalMet ? success : scheme.primary;
    final trackColor = dark
        ? scheme.surfaceContainerHighest
        : const Color(0xFFEBEEF3);
    final ringGradientColors = goalMet
        ? (dark
              ? const <Color>[Color(0xFF6EE7B7), Color(0xFF10B981)]
              : const <Color>[Color(0xFF34D399), Color(0xFF0B8A56)])
        : null;
    final badgeBg = dark ? const Color(0xFF047857) : const Color(0xFF0F7B4D);
    final ringPrimaryText = done > 0
        ? (dark ? scheme.onSurface : AppColors.titleDark)
        : tokens.axisLabel;

    final cardBg = dark ? scheme.surfaceContainerLow : AppColors.cardSurface;
    final cardBorder = dark
        ? scheme.outlineVariant.withValues(alpha: 0.45)
        : const Color(0xFFE6EAF0);

    final statsBg = dark
        ? AppColors.primaryDarkTheme.withValues(alpha: 0.22)
        : AppColors.primaryContainer;
    final statsBorder = dark
        ? AppColors.primaryDarkTheme.withValues(alpha: 0.40)
        : const Color(0xFFD2E3FC);
    final statsFg = dark
        ? AppColors.primaryDarkTheme
        : AppColors.onPrimaryContainer;

    final deckBg = dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA);
    final deckBorder = dark ? scheme.outlineVariant : const Color(0xFFE2E8F0);
    final deckFg = dark ? scheme.onSurface : AppColors.textPrimary;

    final activeNodeKey = onOpenDeck != null
        ? ref.watch(activeUnifiedNodeKeyProvider)
        : null;
    // 精准 Record 选择当前筛选节点的视觉摘要，不再在条件分支里整包 watch(eventAxisProvider)
    ({String title, int colorArgb, int iconIndex})? activeNode;
    if (activeNodeKey != null) {
      if (activeNodeKey.startsWith('p:')) {
        final slotId = activeNodeKey.substring(2);
        activeNode = ref.watch(
          eventAxisProvider.select((s) {
            for (final slot in s.activePeriodSlots) {
              if (slot.id == slotId) {
                return (
                  title: slot.label,
                  colorArgb: slot.colorArgb,
                  iconIndex: slot.iconIndex,
                );
              }
            }
            return null;
          }),
        );
      } else if (activeNodeKey.startsWith('t:')) {
        final nodeId = activeNodeKey.substring(2);
        ref.watch(eventAxisProvider.select((s) => s.chainDays));
        final nodes = ref
            .read(eventAxisProvider.notifier)
            .resolveDay(day)
            .activeNodes;
        for (final node in nodes) {
          if (node.id == nodeId) {
            activeNode = (
              title: node.title,
              colorArgb: node.colorArgb ?? 0xFF4A90D9,
              iconIndex: node.iconIndex,
            );
            break;
          }
        }
      }
    }
    final activeDeckVisual = activeNode == null
        ? null
        : AppColors.resolveDeckVisual(
            style: DeckColorStyle.fromStorageKey(
              ref.watch(settingsProvider.select((s) => s.deckColorStyle)),
            ),
            accent: Color(activeNode.colorArgb),
            dark: dark,
            selected: false,
            scheme: scheme,
          );

    final completedBg = done > 0
        ? (dark ? success.withValues(alpha: 0.18) : const Color(0xFFE4F6EE))
        : (dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA));
    final completedBorder = done > 0
        ? (dark ? success.withValues(alpha: 0.36) : const Color(0xFFBCE6D3))
        : (dark ? scheme.outlineVariant : const Color(0xFFE2E8F0));
    final completedFg = done > 0 ? success : scheme.onSurface;
    final completedIconColor = done > 0 ? success : tokens.axisLabel;

    final headline = done == 0
        ? null
        : (extraDone == 0 ? '已达成今日目标' : '超额完成 $extraDone 次');

    final ringCenterContent = Center(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: <Widget>[
                  Text(
                    '$done',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      fontSize: 21,
                      height: 1.0,
                      color: ringPrimaryText,
                      fontFeatures: AppTextStyles.tabularFigures,
                    ),
                  ),
                  const SizedBox(width: 1),
                  Text(
                    '/$dailyGoal',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                      height: 1.0,
                      color: tokens.axisLabel.withValues(alpha: 0.85),
                      fontFeatures: AppTextStyles.tabularFigures,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                goalMet ? '已达成' : '未达成',
                maxLines: 1,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w500,
                  fontSize: 10,
                  height: 1.1,
                  color: tokens.axisLabel.withValues(alpha: 0.82),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final Widget ringVisual = SizedBox(
      key: isPrimaryPage ? const Key('progressOverviewRing') : null,
      width: 74,
      height: 74,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: <Widget>[
          RepaintBoundary(
            child: !isPrimaryPage
                ? CustomPaint(
                    painter: ProgressRingPainter(
                      progress: ringProgress,
                      color: ringColor,
                      trackColor: trackColor,
                      strokeWidth: 7.0,
                      gradientColors: ringGradientColors,
                    ),
                    child: ringCenterContent,
                  )
                : TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: ringProgress),
                    duration: AppMotion.resolve(context, AppMotion.medium),
                    curve: AppMotion.emphasized,
                    child: ringCenterContent,
                    builder: (context, value, child) => CustomPaint(
                      painter: ProgressRingPainter(
                        progress: value,
                        color: ringColor,
                        trackColor: trackColor,
                        strokeWidth: 7.0,
                        gradientColors: ringGradientColors,
                      ),
                      child: child,
                    ),
                  ),
          ),
          if (extraDone > 0)
            Positioned(
              top: -3,
              right: -6,
              child: DecoratedBox(
                key: isPrimaryPage
                    ? const Key('progressOverviewExtraBadge')
                    : null,
                decoration: ShapeDecoration(
                  color: badgeBg,
                  shape: StadiumBorder(
                    side: BorderSide(color: cardBg, width: 2.0),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  child: Text(
                    '+$extraDone',
                    maxLines: 1,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      height: 1.0,
                      color: Colors.white,
                      fontFeatures: AppTextStyles.tabularFigures,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppConstants.lg,
        AppConstants.md,
        AppConstants.lg,
        AppConstants.sm,
      ),
      child: DecoratedBox(
        key: isPrimaryPage ? const Key('progressOverviewCard') : null,
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(16.0),
          border: Border.all(color: cardBorder, width: 1.0),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              ringVisual,
              const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (headline != null) ...[
                        Text(
                          headline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                            color: done > 0 ? success : scheme.onSurface,
                            fontFeatures: AppTextStyles.tabularFigures,
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          Material(
                            key: isPrimaryPage
                                ? const Key('progressOverviewStatsBtn')
                                : null,
                            color: statsBg,
                            shape: StadiumBorder(
                              side: BorderSide(color: statsBorder, width: 1.0),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () {
                                unawaited(HapticFeedback.selectionClick());
                                unawaited(showCheckinStatsSheet(context));
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 13,
                                  vertical: 6.5,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      Icons.bar_chart_rounded,
                                      size: 15,
                                      color: statsFg,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      '统计',
                                      maxLines: 1,
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: statsFg,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (onOpenDeck != null)
                            if (activeNode != null && activeDeckVisual != null)
                              Material(
                                key: isPrimaryPage
                                    ? const Key('progressOverviewDeckBtn')
                                    : null,
                                color: activeDeckVisual.fill,
                                shape: StadiumBorder(
                                  side: BorderSide(
                                    color: activeDeckVisual.borderWidth > 0
                                        ? activeDeckVisual.border
                                        : activeDeckVisual.textColor.withValues(
                                            alpha: dark ? 0.28 : 0.16,
                                          ),
                                    width: activeDeckVisual.borderWidth > 0
                                        ? activeDeckVisual.borderWidth
                                        : 1.0,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    InkWell(
                                      key: isPrimaryPage
                                          ? const Key('activeDeckFilterChip')
                                          : null,
                                      onTap: () {
                                        unawaited(
                                          HapticFeedback.selectionClick(),
                                        );
                                        onOpenDeck!();
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          11,
                                          6.5,
                                          7,
                                          6.5,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Icon(
                                              periodSlotIconAt(
                                                activeNode.iconIndex,
                                              ),
                                              size: 15,
                                              color: activeDeckVisual.iconColor,
                                            ),
                                            const SizedBox(width: 5),
                                            ConstrainedBox(
                                              constraints: const BoxConstraints(
                                                maxWidth: 112,
                                              ),
                                              child: Text(
                                                activeNode.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: theme
                                                    .textTheme
                                                    .labelMedium
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: activeDeckVisual
                                                          .textColor,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Container(
                                      width: 1,
                                      height: 12,
                                      color: activeDeckVisual.textColor
                                          .withValues(alpha: 0.22),
                                    ),
                                    Tooltip(
                                      message: '显示全部',
                                      child: InkWell(
                                        key: isPrimaryPage
                                            ? const Key(
                                                'activeDeckClearFilterBtn',
                                              )
                                            : null,
                                        onTap: () {
                                          unawaited(
                                            HapticFeedback.selectionClick(),
                                          );
                                          ref
                                                  .read(
                                                    activeUnifiedNodeKeyProvider
                                                        .notifier,
                                                  )
                                                  .state =
                                              null;
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            6,
                                            6.5,
                                            9,
                                            6.5,
                                          ),
                                          child: Icon(
                                            Icons.close_rounded,
                                            size: 14,
                                            color: activeDeckVisual.textColor
                                                .withValues(alpha: 0.85),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else
                              Material(
                                key: isPrimaryPage
                                    ? const Key('progressOverviewDeckBtn')
                                    : null,
                                color: deckBg,
                                shape: StadiumBorder(
                                  side: BorderSide(
                                    color: deckBorder,
                                    width: 1.0,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () {
                                    unawaited(HapticFeedback.selectionClick());
                                    onOpenDeck!();
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 13,
                                      vertical: 6.5,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Icon(
                                          Icons.layers_outlined,
                                          size: 15,
                                          color: deckFg,
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          '节点面板',
                                          maxLines: 1,
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                                color: deckFg,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          Material(
                            key: isPrimaryPage
                                ? const Key('progressOverviewCompletedBtn')
                                : null,
                            color: completedBg,
                            shape: StadiumBorder(
                              side: BorderSide(
                                color: completedBorder,
                                width: 1.0,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () {
                                unawaited(HapticFeedback.selectionClick());
                                unawaited(
                                  _showCompletedEventsSheet(context, day),
                                );
                              },
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  11,
                                  6.5,
                                  8,
                                  6.5,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      done > 0
                                          ? Icons.check_circle_rounded
                                          : Icons.check_circle_outline_rounded,
                                      size: 15,
                                      color: completedIconColor,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      '已完成',
                                      maxLines: 1,
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: completedFg,
                                          ),
                                    ),
                                    const SizedBox(width: 1),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 16,
                                      color: completedIconColor,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
  }
}

Future<void> _showCompletedEventsSheet(BuildContext context, DateTime day) {
  return showAppFloatingPanel<void>(
    context: context,
    barrierLabel: '关闭已完成清单',
    maxWidth: 380,
    maxHeightFactor: 0.72,
    aboveBottomNav: true,
    builder: (_) => _CompletedEventsSheet(day: day),
  );
}

class _CompletedEventsSheet extends ConsumerWidget {
  const _CompletedEventsSheet({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final events = ref.watch(eventsProvider(day)).value ?? const [];
    final (doneIds, explicitTimedIds) = ref.watch(
      eventAxisProvider.select((s) => (s.doneEventIds, s.explicitTimedEventIds)),
    );
    final doneEvents = events
        .where((e) => doneIds.contains(e.id))
        .toList(growable: false);

    final theme = Theme.of(context);
    final tokens = theme.extension<TimelineTokens>()!;
    final dark = theme.brightness == Brightness.dark;
    final success = dark ? const Color(0xFF34D399) : const Color(0xFF059669);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppFloatingPanelHeader(
          icon: Icons.check_circle_outline_rounded,
          title: '已完成（${doneEvents.length}）',
          onClose: () => Navigator.of(context).pop(),
        ),
        Flexible(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
            child: doneEvents.isEmpty
                ? AppFloatingPanelCard(
                    key: const Key('completedSheetEmpty'),
                    padding: const EdgeInsets.all(AppConstants.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.check_circle_outline_rounded,
                          size: 32,
                          color: tokens.axisLabel,
                        ),
                        const SizedBox(height: AppConstants.sm),
                        Text(
                          '还没有已完成的任务',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: AppConstants.xs),
                        Text(
                          '勾选清单中的任务会自动收纳到这里',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.axisLabel,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: doneEvents.length <= 8,
                    itemCount: doneEvents.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppConstants.sm),
                    itemBuilder: (context, index) {
                      final ev = doneEvents[index];
                      final hasTime = explicitTimedIds.contains(ev.id);
                      return AppFloatingPanelCard(
                        key: ValueKey<String>('completedItem-${ev.id}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppConstants.sm,
                          vertical: 6,
                        ),
                        child: Row(
                          children: <Widget>[
                            IconButton(
                              tooltip: '恢复到未完成',
                              onPressed: () {
                                unawaited(HapticFeedback.lightImpact());
                                ref
                                    .read(eventAxisProvider.notifier)
                                    .toggleEventDone(ev.id);
                              },
                              icon: Container(
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: success,
                                ),
                                child: const Icon(
                                  Icons.check_rounded,
                                  size: 13,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Text(
                                    ev.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.blockTitle.copyWith(
                                      color: tokens.axisLabel,
                                      fontWeight: FontWeight.w500,
                                      decoration: TextDecoration.lineThrough,
                                      decorationColor: tokens.axisLabel,
                                    ),
                                  ),
                                  if (hasTime) ...<Widget>[
                                    const SizedBox(height: 2),
                                    Text(
                                      TimeUtils.hhmm(ev.startTime),
                                      style: AppTextStyles.axisTick.copyWith(
                                        color: tokens.axisLabel,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            TextButton(
                              key: ValueKey<String>('restoreCompleted-${ev.id}'),
                              onPressed: () {
                                unawaited(HapticFeedback.lightImpact());
                                ref
                                    .read(eventAxisProvider.notifier)
                                    .toggleEventDone(ev.id);
                              },
                              child: const Text('恢复'),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

/// 圆环进度绘制器：底轨 + 自 12 点方向顺时针展开的单层进度弧（支持可选左上至右下线性渐变）。
class ProgressRingPainter extends CustomPainter {
  const ProgressRingPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
    this.strokeWidth = 5,
    this.gradientColors,
  });

  final double progress;
  final Color color;
  final Color trackColor;
  final double strokeWidth;
  final List<Color>? gradientColors;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    if (radius <= 0) return;
    final center = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: center, radius: radius);

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = trackColor;
    canvas.drawCircle(center, radius, track);

    final clamped = progress.clamp(0.0, 1.0);
    if (clamped <= 0) return;

    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    final colors = gradientColors;
    if (colors != null && colors.length >= 2) {
      arc.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: colors,
      ).createShader(rect);
    } else {
      arc.color = color;
    }

    if (clamped >= 1.0) {
      canvas.drawCircle(center, radius, arc);
    } else {
      canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * clamped, false, arc);
    }
  }

  @override
  bool shouldRepaint(ProgressRingPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.trackColor != trackColor ||
      old.strokeWidth != strokeWidth ||
      !listEquals(old.gradientColors, gradientColors);
}
