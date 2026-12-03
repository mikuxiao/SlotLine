import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../providers/drag_provider.dart';

/// 跨日热区（§8.4／§12.4 皮＝secondary 15%＋chevron）：只画不测，
/// 进出判定在 [DragNotifier.trackPointer]（D62）。
/// 必须套 `IgnorePointer`，否则热区吃掉手指、拖拽断手（D60）。
class CrossDayZones extends StatelessWidget {
  const CrossDayZones({super.key, required this.state});

  final DragState state;

  @override
  Widget build(BuildContext context) {
    if (!state.zonesVisible) return const SizedBox.shrink();
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      bottom: 0,
      child: IgnorePointer(
        child: Row(
          children: <Widget>[
            _Zone(
              key: const Key('crossDayZoneLeft'),
              label: '前一天',
              chevron: Icons.chevron_left,
              hovered: state.hoverSide == CrossDaySide.left,
            ),
            const Spacer(),
            _Zone(
              key: const Key('crossDayZoneRight'),
              label: '后一天',
              chevron: Icons.chevron_right,
              hovered: state.hoverSide == CrossDaySide.right,
            ),
          ],
        ),
      ),
    );
  }
}

class _Zone extends StatelessWidget {
  const _Zone({
    super.key,
    required this.label,
    required this.chevron,
    required this.hovered,
  });

  final String label;
  final IconData chevron;
  final bool hovered;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final secondary = scheme.secondary;
    final foreground = scheme.onSurface;
    return Container(
      width: UiScale.minTouchTargetOf(context),
      color: secondary.withValues(
        alpha: hovered
            ? AppConstants.crossDayZoneHoverAlpha
            : AppConstants.crossDayZoneAlpha,
      ),
      alignment: Alignment.center,
      // 40dp 横排放不下三个字，竖排一字一行
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            chevron,
            size: AppConstants.crossDayZoneChevronSize,
            color: foreground,
          ),
          Text(
            label.split('').join('\n'),
            textAlign: TextAlign.center,
            style: AppTextStyles.caption.copyWith(
              fontWeight: FontWeight.w600,
              color: foreground,
            ),
          ),
        ],
      ),
    );
  }
}

/// 时间轴上下边缘自动滚动热区提示层：只绘不拦截指针事件，仅在触发自动滚动方向时淡入显示。
class EdgeScrollZones extends StatelessWidget {
  const EdgeScrollZones({super.key, required this.state});

  final DragState state;

  @override
  Widget build(BuildContext context) {
    if (!state.isDragging) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final duration = AppMotion.resolve(context, AppMotion.fast);

    return Positioned.fill(
      child: IgnorePointer(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final zoneHeight = math.min(
              AppConstants.dragAutoScrollZone,
              constraints.maxHeight * 0.15,
            );
            Widget buildBar({
              required Key barKey,
              required bool top,
              required bool active,
            }) {
              final colors = <Color>[
                scheme.primary.withValues(
                  alpha: AppConstants.dragAutoScrollZoneAlpha,
                ),
                scheme.primary.withValues(alpha: 0),
              ];
              return Align(
                alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
                child: AnimatedOpacity(
                  key: barKey,
                  opacity: active ? 1.0 : 0.0,
                  duration: duration,
                  curve: AppMotion.emphasized,
                  child: Container(
                    height: zoneHeight,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: top
                            ? Alignment.topCenter
                            : Alignment.bottomCenter,
                        end: top ? Alignment.bottomCenter : Alignment.topCenter,
                        colors: colors,
                      ),
                    ),
                    alignment: top
                        ? Alignment.topCenter
                        : Alignment.bottomCenter,
                    padding: EdgeInsets.only(
                      top: top ? AppConstants.xs : 0,
                      bottom: top ? 0 : AppConstants.xs,
                    ),
                    child: Icon(
                      top
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: scheme.primary,
                    ),
                  ),
                ),
              );
            }

            return Stack(
              children: <Widget>[
                buildBar(
                  barKey: const Key('edgeScrollZoneTop'),
                  top: true,
                  active: state.edgeScrollSide == EdgeScrollSide.top,
                ),
                buildBar(
                  barKey: const Key('edgeScrollZoneBottom'),
                  top: false,
                  active: state.edgeScrollSide == EdgeScrollSide.bottom,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
