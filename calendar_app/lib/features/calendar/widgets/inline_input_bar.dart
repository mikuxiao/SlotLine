import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../providers/inline_input_provider.dart';

/// 内联输入工具条（§6.3 的 InlineInputOverlay／§8.1 的 helper）：时间提示＋完成。
/// 时长不给选（D50）：创建一律 `AppConstants.defaultDurationMinutes`＝1 小时。
/// 放在页面层而不是块里，是因为块高＝选区高，再塞一行会溢出；
/// 页面层的 Stack 全屏，控件也才点得着。
class InlineInputBar extends ConsumerWidget {
  const InlineInputBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(inlineInputProvider);
    if (state == null) return const SizedBox.shrink();

    final minimum = UiScale.minTouchTargetOf(context);
    final textTheme = Theme.of(context).textTheme;
    final tokens = context.timelineTokens;
    final shadows = context.dragShadows;
    final start = TimeUtils.hhmm(state.start);
    final end = TimeUtils.hhmm(state.end);

    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.md,
          0,
          AppConstants.md,
          AppConstants.inlineBarGap,
        ),
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(AppRadius.input),
            boxShadow: shadows.input,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: AppConstants.sm,
            vertical: AppConstants.xs,
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppConstants.sm,
            children: <Widget>[
              Text(
                '$start – $end',
                key: const Key('inlineRangeText'),
                style: textTheme.bodyMedium?.copyWith(color: tokens.blockMeta),
              ),
              TextButton(
                key: const Key('inlineSubmit'),
                style: TextButton.styleFrom(
                  minimumSize: Size(minimum, minimum),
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
    );
  }
}
