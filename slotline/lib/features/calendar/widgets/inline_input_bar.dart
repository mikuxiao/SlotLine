import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../providers/inline_input_provider.dart';

/// 内联输入轻量完成条（D77）：只承载已选时间范围与「完成」按钮，
/// 不渲染第二份输入框，确保光标永远直接停留在时间轴选区块内。
class InlineInputBar extends ConsumerWidget {
  const InlineInputBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 仅订阅起止时间范围（Dart Record 值相等），彻底杜绝打字期间重建底部悬浮完成条。
    final range = ref.watch(
      inlineInputProvider.select(
        (s) => s == null ? null : (start: s.start, end: s.end),
      ),
    );
    if (range == null) return const SizedBox.shrink();

    final minimum = UiScale.minTouchTargetOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shadows = context.dragShadows;
    final start = TimeUtils.hhmm(range.start);
    final end = TimeUtils.hhmm(range.end);

    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.md,
          0,
          AppConstants.md,
          AppConstants.inlineBarGap,
        ),
        child: SizedBox(
          width: double.infinity,
          child: AppSurfaceCard(
            color: scheme.surfaceContainerLowest,
            borderRadius: AppRadius.input,
            boxShadow: shadows.input,
            padding: const EdgeInsets.symmetric(
              horizontal: AppConstants.sm,
              vertical: AppConstants.xs,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) => SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppConstants.xs,
                  runSpacing: AppConstants.xs,
                  children: <Widget>[
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.schedule_rounded,
                            size: 16,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: AppConstants.xs),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '$start – $end',
                                key: const Key('inlineRangeText'),
                                maxLines: 1,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w500,
                                  fontFeatures: AppTextStyles.tabularFigures,
                                  color: context.timelineTokens.blockMeta,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      key: const Key('inlineSubmit'),
                      style: TextButton.styleFrom(
                        minimumSize: Size(minimum, minimum),
                        backgroundColor: scheme.primaryContainer,
                        foregroundColor: scheme.onPrimaryContainer,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppConstants.md,
                        ),
                        visualDensity: VisualDensity.standard,
                        tapTargetSize: MaterialTapTargetSize.padded,
                      ),
                      onPressed: () async {
                        await submitInlineInput(ref);
                      },
                      child: const Text('完成'),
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
