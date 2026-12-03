import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../providers/drag_provider.dart';
import 'event_block.dart';

/// 拖拽浮层（§8.5／§十）：副本 1.05＋阴影、气泡显示吸附后的时间范围，
/// 松手后 150ms ease-out 滑到吸附落点再消失（写库与动画并行）。
/// 必须套 `IgnorePointer`，否则浮层吃掉手指事件、拖拽自锁。
/// 定位用屏幕坐标，故本组件要挂在原点＝屏幕左上角的那层 Stack 里。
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

    return TweenAnimationBuilder<Rect?>(
      // 拖动中 end 每帧变但 duration＝0（跟手不吸附）；
      // 松手进入 settling 后 duration＝150ms，从当前手指位置滑到吸附落点。
      tween: RectTween(end: state.settleRect ?? state.rect),
      duration: state.isSettling && !MediaQuery.disableAnimationsOf(context)
          ? AppConstants.snapSettleDuration
          : Duration.zero,
      curve: Curves.easeOut,
      builder: (BuildContext context, Rect? animated, Widget? child) {
        final rect = animated ?? state.rect;
        final bounds = viewportBounds;
        final double displayTop;
        final double displayHeight;
        if (bounds == null) {
          displayTop = rect.top;
          displayHeight = rect.height;
        } else if (state.isResizing) {
          displayTop = rect.top.clamp(bounds.top, bounds.bottom).toDouble();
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
        final roomAbove = bounds == null ? double.infinity : displayTop - bounds.top;
        final roomBelow = bounds == null
            ? double.infinity
            : bounds.bottom - (displayTop + displayHeight);
        final showBelow = roomAbove < 36.0 && roomBelow >= 28.0;
        final showInsideTop = roomAbove < 36.0 && !showBelow;

        final accent = Color(event.color);
        Widget copy() => Material(
          elevation: 8,
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(AppConstants.blockRadius),
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: <Widget>[
              EventBlock(
                // 副本按吸附后的时间渲染，块内起止文案与气泡一致
                event: event.copyWith(startTime: start, endTime: end),
                height: displayHeight,
                width: rect.width,
                draggable: false,
              ),
              if (state.isResizing) ...<Widget>[
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(
                        AppConstants.blockRadius,
                      ),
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

        return Positioned(
          left: rect.left,
          top: displayTop,
          width: rect.width,
          height: displayHeight,
          child: ExcludeSemantics(
            child: IgnorePointer(
              child: Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  // 拉伸时边跟手指走，不能再放大 1.05（放大会让手指对不上边）
                  if (state.isResizing)
                    copy()
                  else
                    Transform.scale(
                      scale: AppConstants.dragCopyScale,
                      child: copy(),
                    ),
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
                    child: _TimeBubble(
                      key: const Key('dragBubble'),
                      // 跨日后带日期前缀（§8.5），否则落点看不出是哪天
                      range:
                          '${state.dayShift == 0 ? '' : '${TimeUtils.monthDay(start)} '}'
                          '${TimeUtils.hhmm(start)} – ${TimeUtils.hhmm(end)}',
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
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
