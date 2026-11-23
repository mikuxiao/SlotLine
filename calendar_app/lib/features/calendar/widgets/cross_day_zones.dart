import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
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
