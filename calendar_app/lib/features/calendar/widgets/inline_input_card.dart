import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/inline_input_provider.dart';
import 'event_block.dart';

/// 块高等于选区高，时间提示与提交按钮放在页面层，避免短块溢出。
/// 当选区高度低于最小触控目标 `m` 时（如紧凑档 23dp/h），标题输入框自动移至
/// [InlineInputBar]，此处仅保留真实时间几何的视觉选区占位（T70）。
class InlineInputCard extends ConsumerStatefulWidget {
  const InlineInputCard({
    super.key,
    required this.selection,
    this.inlineEditable = true,
  });

  final SlotSelection selection;
  final bool inlineEditable;

  @override
  ConsumerState<InlineInputCard> createState() => _InlineInputCardState();
}

class _InlineInputCardState extends ConsumerState<InlineInputCard> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _text.text = ref.read(inlineInputProvider)?.draft ?? '';
    _text.addListener(_pushDraft);
    if (widget.inlineEditable) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.inlineEditable) _focusNode.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(InlineInputCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.inlineEditable && !oldWidget.inlineEditable) {
      final draft = ref.read(inlineInputProvider)?.draft ?? '';
      if (_text.text != draft) {
        _text.value = TextEditingValue(
          text: draft,
          selection: TextSelection.collapsed(offset: draft.length),
        );
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.inlineEditable) _focusNode.requestFocus();
      });
    } else if (!widget.inlineEditable &&
        oldWidget.inlineEditable &&
        _focusNode.hasFocus) {
      _focusNode.unfocus();
    }
  }

  void _pushDraft() {
    if (!widget.inlineEditable) return;
    ref.read(inlineInputProvider.notifier).setDraft(_text.value.text);
  }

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
    _focusNode.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.timelineTokens;
    final dark = context.isDark;
    final base = const Color(Event.defaultColorArgb);
    final ring = EventBlockStyle.ring(base, dark: dark);
    final draft = widget.inlineEditable
        ? null
        : (ref.watch(inlineInputProvider.select((s) => s?.draft)) ?? '');

    return Container(
      decoration: BoxDecoration(
        color: EventBlockStyle.fill(base, dark: dark),
        borderRadius: BorderRadius.circular(AppConstants.blockRadius),
        // 亮色 1px 同色 34% 环，暗色不画（D42，与记录块同款）
        boxShadow: <BoxShadow>[
          if (ring != null)
            BoxShadow(color: ring, spreadRadius: AppConstants.blockRingWidth),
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
            child: ColoredBox(color: EventBlockStyle.stripe(base, dark: dark)),
          ),
          if (widget.inlineEditable)
            SizedBox.expand(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppConstants.blockPaddingHorizontal,
                  vertical: AppConstants.blockPaddingVerticalTiny,
                ),
                child: TextField(
                  key: const Key('inlineTitleField'),
                  controller: _text,
                  focusNode: _focusNode,
                  maxLines: 1,
                  minLines: 1,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  cursorColor: AppColors.primary,
                  style: AppTextStyles.blockTitle.copyWith(
                    color: tokens.blockTitle,
                  ),
                  decoration: const InputDecoration(
                    hintText: '添加标题',
                    isDense: true,
                    filled: false,
                    contentPadding: EdgeInsets.zero,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxHeight < AppConstants.blockTitleOnlyHeight) {
                  return const SizedBox.shrink();
                }
                final label = draft!.isEmpty ? '添加标题' : draft;
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppConstants.blockPaddingHorizontal,
                    vertical: AppConstants.blockPaddingVerticalTiny,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.blockTitleSmall.copyWith(
                        color: draft.isEmpty
                            ? tokens.axisLabel
                            : tokens.blockTitle,
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
