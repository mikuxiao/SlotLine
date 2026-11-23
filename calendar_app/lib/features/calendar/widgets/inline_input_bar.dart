import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/inline_input_provider.dart';

/// 内联输入工具条（§6.3 的 InlineInputOverlay／§8.1 的 helper）：时间提示＋完成。
/// 时长不给选（D50）：创建一律 `AppConstants.defaultDurationMinutes`＝1 小时。
/// 当选区自身高度低于最小触控目标 `m`（如紧凑档 23dp/h）时，标题输入框自动落在此处
/// 以确保最终屏幕命中高度 ≥48dp，而不伪造时间轴几何（T70）。
class InlineInputBar extends ConsumerWidget {
  const InlineInputBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(inlineInputProvider);
    if (state == null) return const SizedBox.shrink();

    final minimum = UiScale.minTouchTargetOf(context);
    final heightPerMinute = ref.watch(heightPerMinuteProvider);
    final selectionHeight =
        state.selection.durationInMinutes * heightPerMinute;
    final useBarField = selectionHeight < minimum;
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (useBarField)
                _BarTitleField(
                  key: ValueKey<DateTime>(state.start),
                  minimum: minimum,
                ),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppConstants.sm,
                children: <Widget>[
                  Text(
                    '$start – $end',
                    key: const Key('inlineRangeText'),
                    style: textTheme.bodyMedium?.copyWith(
                      color: tokens.blockMeta,
                    ),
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
            ],
          ),
        ),
      ),
    );
  }
}

class _BarTitleField extends ConsumerStatefulWidget {
  const _BarTitleField({super.key, required this.minimum});

  final double minimum;

  @override
  ConsumerState<_BarTitleField> createState() => _BarTitleFieldState();
}

class _BarTitleFieldState extends ConsumerState<_BarTitleField> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _text.text = ref.read(inlineInputProvider)?.draft ?? '';
    _text.addListener(_pushDraft);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _pushDraft() =>
      ref.read(inlineInputProvider.notifier).setDraft(_text.value.text);

  Future<void> _submit() async {
    _focusNode.unfocus();
    await submitInlineInput(ref);
  }

  @override
  void dispose() {
    _text.removeListener(_pushDraft);
    if (_focusNode.hasFocus) _focusNode.unfocus();
    _focusNode.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppConstants.xs),
      child: TextField(
        key: const Key('inlineTitleField'),
        controller: _text,
        focusNode: _focusNode,
        maxLines: 1,
        minLines: 1,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        style: textTheme.bodyLarge,
        decoration: InputDecoration(
          hintText: '添加标题',
          constraints: BoxConstraints(minHeight: widget.minimum),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: AppConstants.sm,
            vertical: AppConstants.sm,
          ),
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}
