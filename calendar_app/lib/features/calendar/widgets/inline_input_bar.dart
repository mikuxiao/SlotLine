import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:infinite_calendar_view/infinite_calendar_view.dart' as icv;

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../providers/inline_input_provider.dart';

/// 内联输入工具条（§6.3 的 InlineInputOverlay／§8.1 的 helper）：
/// 时间提示＋标准时长档（半小时／1 小时）＋完成。
/// 放在页面层而不是块里，是因为块高＝选区高，30 分钟档只有 35dp，
/// 再塞一行会溢出；页面层的 Stack 全屏，控件也才点得着。
class InlineInputBar extends ConsumerWidget {
  const InlineInputBar({super.key, required this.controller});

  final icv.EventsController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(inlineInputProvider);
    if (state == null) return const SizedBox.shrink();

    final keyboard = MediaQuery.of(context).viewInsets.bottom;
    final tokens = context.timelineTokens;
    final shadows = context.dragShadows;
    final start = TimeUtils.hhmm(state.start);
    final end = TimeUtils.hhmm(state.end);

    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppConstants.md,
          0,
          AppConstants.md,
          keyboard > 0
              ? keyboard + AppConstants.inlineBarGap
              : AppConstants.bottomNavHeight + AppConstants.inlineBarGap,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(AppRadius.input),
            boxShadow: shadows.input,
          ),
          padding: const EdgeInsets.symmetric(
              horizontal: AppConstants.sm, vertical: AppConstants.xs),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '$start – $end',
                  key: const Key('inlineRangeText'),
                  maxLines: 1,
                  style: AppTextStyles.body.copyWith(color: tokens.blockMeta),
                ),
              ),
              ...AppConstants.durationOptionsMinutes.map(
                (minutes) => _DurationChip(
                  label: TimeUtils.durationLabel(Duration(minutes: minutes)),
                  selected: state.selection.durationInMinutes == minutes,
                  onTap: () =>
                      setInlineInputDuration(ref, controller, minutes),
                ),
              ),
              SizedBox(width: AppConstants.xs),
              TextButton(
                key: const Key('inlineSubmit'),
                onPressed: () async {
                  await submitInlineInput(ref);
                  controller.changeSlotSelection(null);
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

/// 标准时长档胶囊，选中＝主色底＋onPrimary 字（同周条选中格 D45③）
class _DurationChip extends StatelessWidget {
  const _DurationChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.timelineTokens;
    return Padding(
      padding: const EdgeInsets.only(left: AppConstants.xs),
      child: GestureDetector(
        key: Key('durationChip$label'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: AppConstants.sm, vertical: 3),
          decoration: BoxDecoration(
            color: selected ? tokens.selectedCell : Colors.transparent,
            borderRadius: BorderRadius.circular(AppConstants.blockRadiusTiny),
            border: Border.all(color: tokens.hourLine, width: 1),
          ),
          child: Text(
            label,
            key: Key('durationLabel$label'),
            maxLines: 1,
            style: AppTextStyles.overline.copyWith(
              color: selected ? tokens.selectedCellText : tokens.blockMeta,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}
