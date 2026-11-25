import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/inline_input_provider.dart';
import 'event_block.dart';

/// 原位内联输入卡片（D77）：无论选区处于何种缩放密度，光标始终直接显示在
/// 时间轴的选区块内；配合外层透明 ≥48dp 热区与 [InlineInputBar] 轻量完成条，
/// 彻底避免底部弹出第二个输入框。
class InlineInputCard extends ConsumerStatefulWidget {
  const InlineInputCard({
    super.key,
    required this.selection,
    this.focusNode,
  });

  final SlotSelection selection;
  final FocusNode? focusNode;

  @override
  ConsumerState<InlineInputCard> createState() => _InlineInputCardState();
}

class _InlineInputCardState extends ConsumerState<InlineInputCard> {
  final TextEditingController _text = TextEditingController();
  FocusNode? _ownedFocusNode;

  FocusNode get _focusNode => widget.focusNode ?? (_ownedFocusNode ??= FocusNode());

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
    // 焦点还在块上就被拆树（例如换日）时，先交回焦点，
    // 否则 EditableText 会在已 deactivate 的元素上响应焦点通知。
    if (_focusNode.hasFocus) _focusNode.unfocus();
    _ownedFocusNode?.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.timelineTokens;
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final base = const Color(Event.defaultColorArgb);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < AppConstants.blockRangeHeight;
        final textStyle =
            (compact ? AppTextStyles.blockTitleSmall : AppTextStyles.blockTitle)
                .copyWith(color: tokens.blockTitle);

        return Container(
          decoration: BoxDecoration(
            color: EventBlockStyle.fill(base, dark: dark),
            borderRadius: BorderRadius.circular(AppConstants.blockRadius),
            // 原位编辑态使用清晰主色焦点框，明确区分正在编辑的选区与普通记录块
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: dark ? tokens.selectedCellText : scheme.primary,
                spreadRadius: 1.5,
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: <Widget>[
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: AppConstants.blockStripeWidth,
                child: ColoredBox(
                  color: EventBlockStyle.stripe(base, dark: dark),
                ),
              ),
              SizedBox.expand(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: AppConstants.blockPaddingHorizontal,
                    vertical: compact ? 0 : AppConstants.blockPaddingVerticalTiny,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextField(
                      key: const Key('inlineTitleField'),
                      controller: _text,
                      focusNode: _focusNode,
                      maxLines: 1,
                      minLines: 1,
                      textAlignVertical: TextAlignVertical.center,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _submit(),
                      cursorColor: dark ? tokens.selectedCellText : scheme.primary,
                      style: textStyle,
                      decoration: InputDecoration(
                        hintText: '添加标题',
                        hintStyle: textStyle.copyWith(
                          fontWeight: FontWeight.w400,
                          color: dark
                              ? tokens.selectedCellText.withValues(alpha: 0.72)
                              : tokens.axisLabel,
                        ),
                        isDense: true,
                        filled: false,
                        contentPadding: EdgeInsets.zero,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
