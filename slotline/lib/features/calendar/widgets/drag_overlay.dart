import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/drag_provider.dart';
import 'event_block.dart';

/// 拖拽浮层（§8.5／§十）：副本 1.05＋阴影、气泡显示吸附后的时间范围，
/// 松手后 150ms ease-out 滑到吸附落点再消失（写库与动画并行）。
/// 必须套 `IgnorePointer`，否则浮层吃掉手指事件、拖拽自锁。
/// 定位用屏幕坐标，故本组件要挂在原点＝屏幕左上角的那层 Stack 里。
///
/// 满帧性能优化：
/// - 浮层卡片主体预构并包裹 `RepaintBoundary`，复用已有 `DragShadowTheme` 替代
///   `Material(elevation: 8)` 每帧阴影几何重算；
/// - 非拉伸移动态与 150ms 落位动画期间通过 `TweenAnimationBuilder.child` +
///   `Transform.translate` 纯 GPU 合成位移，零 Stack Relayout、零逐帧重建副本。
class DragOverlay extends StatelessWidget {
  const DragOverlay({super.key, required this.state, this.viewportBounds});

  final DragState state;

  /// 时间轴视口矩形（子树 dp）：限制浮层卡片与气泡不越出时间轴区域（防遮状态栏/底栏）。
  final Rect? viewportBounds;

  @override
  Widget build(BuildContext context) {
    final event = state.event;
    final start = state.currentStart;
    final end = state.currentEnd;
    if (!state.isActive || event == null || start == null || end == null) {
      return const SizedBox.shrink();
    }

    final targetRect = state.settleRect ?? state.rect;
    final displayEvent = event.copyWith(startTime: start, endTime: end);
    final bubbleRange =
        '${state.dayShift == 0 ? '' : '${TimeUtils.monthDay(start)} '}'
        '${TimeUtils.hhmm(start)} – ${TimeUtils.hhmm(end)}';
    final bubble = RepaintBoundary(
      child: _TimeBubble(key: const Key('dragBubble'), range: bubbleRange),
    );

    // 整块移动时高度恒定，预先构建静态副本并作为 TweenAnimationBuilder.child 复用。
    final Widget? staticMoveCard = state.isResizing
        ? null
        : RepaintBoundary(
            child: Transform.scale(
              scale: AppConstants.dragCopyScale,
              child: _DragCopyCard(
                event: displayEvent,
                height: state.rect.height,
                width: state.rect.width,
                isResizing: false,
              ),
            ),
          );

    return Positioned.fill(
      child: ExcludeSemantics(
        child: IgnorePointer(
          child: TweenAnimationBuilder<Rect?>(
            // 拖动中 end 每帧变但 duration＝0（跟手不吸附）；
            // 松手进入 settling 后 duration＝150ms，从当前手指位置滑到吸附落点。
            tween: RectTween(end: targetRect),
            duration: state.isSettling && !MediaQuery.disableAnimationsOf(context)
                ? AppConstants.snapSettleDuration
                : Duration.zero,
            curve: Curves.easeOut,
            child: staticMoveCard,
            builder: (BuildContext context, Rect? animated, Widget? cachedMoveCard) {
              final rect = animated ?? state.rect;
              final bounds = viewportBounds;
              final double displayTop;
              final double displayHeight;
              if (bounds == null) {
                displayTop = rect.top;
                displayHeight = rect.height;
              } else if (state.isResizing) {
                displayTop = rect.top
                    .clamp(bounds.top, bounds.bottom)
                    .toDouble();
                final displayBottom = rect.bottom
                    .clamp(bounds.top, bounds.bottom)
                    .toDouble();
                displayHeight = math.max(1.0, displayBottom - displayTop);
              } else {
                final scaleMargin =
                    (AppConstants.dragCopyScale - 1.0) * rect.height / 2;
                final minTop = bounds.top + scaleMargin;
                final maxTop = math.max(
                  minTop,
                  bounds.bottom - rect.height - scaleMargin,
                );
                displayTop = rect.top.clamp(minTop, maxTop).toDouble();
                displayHeight = rect.height;
              }
              final roomAbove = bounds == null
                  ? double.infinity
                  : displayTop - bounds.top;
              final roomBelow = bounds == null
                  ? double.infinity
                  : bounds.bottom - (displayTop + displayHeight);
              final showBelow = roomAbove < 36.0 && roomBelow >= 28.0;
              final showInsideTop = roomAbove < 36.0 && !showBelow;

              final card =
                  cachedMoveCard ??
                  RepaintBoundary(
                    child: _DragCopyCard(
                      event: displayEvent,
                      height: displayHeight,
                      width: rect.width,
                      isResizing: true,
                    ),
                  );

              return Align(
                alignment: Alignment.topLeft,
                child: Transform.translate(
                  offset: Offset(rect.left, displayTop),
                  child: SizedBox(
                    width: rect.width,
                    height: displayHeight,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        card,
                        Positioned(
                          bottom: !showBelow && !showInsideTop
                              ? displayHeight + AppConstants.dragBubbleGap
                              : null,
                          top: showBelow
                              ? displayHeight + AppConstants.dragBubbleGap
                              : showInsideTop
                              ? AppConstants.xs
                              : null,
                          left: 0,
                          child: bubble,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DragCopyCard extends StatelessWidget {
  const _DragCopyCard({
    required this.event,
    required this.height,
    required this.width,
    required this.isResizing,
  });

  final Event event;
  final double height;
  final double width;
  final bool isResizing;

  @override
  Widget build(BuildContext context) {
    final accent = Color(event.color);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppConstants.blockRadius),
        boxShadow: context.dragShadows.drag,
      ),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: <Widget>[
          EventBlock(
            event: event,
            height: height,
            width: width,
            draggable: false,
          ),
          if (isResizing) ...<Widget>[
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppConstants.blockRadius),
                  border: Border.all(
                    color: accent,
                    width: AppConstants.selectedBorderWidth,
                  ),
                ),
              ),
            ),
            Positioned(
              top: -AppConstants.resizeBarHeight / 2,
              child: AppResizeHandleBar.buildPill(context, accent),
            ),
            Positioned(
              bottom: -AppConstants.resizeBarHeight / 2,
              child: AppResizeHandleBar.buildPill(context, accent),
            ),
          ],
        ],
      ),
    );
  }
}

class _TimeBubble extends StatelessWidget {
  const _TimeBubble({super.key, required this.range});

  final String range;

  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.sm,
        vertical: AppConstants.xs,
      ),
      decoration: BoxDecoration(
        color: dark ? AppColors.surfaceDarkTheme : AppColors.textPrimary,
        borderRadius: BorderRadius.circular(AppConstants.blockRadiusTiny),
        boxShadow: context.dragShadows.bubble,
      ),
      child: Text(
        range,
        style: AppTextStyles.overline.copyWith(
          color: dark ? AppColors.textPrimaryDarkTheme : AppColors.onPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
