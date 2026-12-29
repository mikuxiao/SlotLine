import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/inline_input_provider.dart';
import 'event_block.dart';

/// 统一复用的原位编辑卡片壳：用于刻度时间轴新建选区、刻度时间轴选中事件编辑，以及时段视图内联输入。
/// 保留左侧 3dp 色条与焦点外环高亮，确保全应用编辑体验一致。
class InlineEventCardFrame extends StatelessWidget {
  const InlineEventCardFrame({
    super.key,
    required this.baseColor,
    required this.controller,
    required this.focusNode,
    this.fieldKey,
    this.hintText = '添加标题',
    this.onSubmitted,
    this.borderRadius,
    this.focusRingColor,
    this.leading,
    this.trailing,
    this.contentPadding,
    this.expand = true,
    this.minHeight,
    this.showStripe = true,
    this.fillColor,
    this.borderWidth,
  });

  final Color baseColor;
  final TextEditingController controller;
  final FocusNode focusNode;
  final Key? fieldKey;
  final String hintText;
  final ValueChanged<String>? onSubmitted;
  final double? borderRadius;
  final Color? focusRingColor;
  final Widget? leading;
  final Widget? trailing;
  final EdgeInsetsGeometry? contentPadding;
  final bool expand;
  final double? minHeight;
  final bool showStripe;
  final Color? fillColor;
  final double? borderWidth;

  @override
  Widget build(BuildContext context) {
    final tokens = context.timelineTokens;
    final dark = context.isDark;
    final radius = borderRadius ?? AppConstants.blockRadius;
    final ringColor =
        focusRingColor ?? EventBlockStyle.selectedBorder(baseColor, dark: dark);

    return LayoutBuilder(
      builder: (context, constraints) {
        final boundedHeight = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : (minHeight ?? double.infinity);
        final compact = boundedHeight < AppConstants.blockRangeHeight;
        final textStyle =
            (compact ? AppTextStyles.blockTitleSmall : AppTextStyles.blockTitle)
                .copyWith(color: tokens.blockTitle);

        Widget fieldRow = Row(
          children: <Widget>[
            ?leading,
            Expanded(
              child: TextField(
                key: fieldKey,
                controller: controller,
                focusNode: focusNode,
                maxLines: 1,
                minLines: 1,
                textAlignVertical: TextAlignVertical.center,
                textInputAction: TextInputAction.done,
                onSubmitted: onSubmitted,
                cursorColor: ringColor,
                style: textStyle,
                decoration: InputDecoration(
                  hintText: hintText,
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
            ?trailing,
          ],
        );

        fieldRow = Padding(
          padding:
              contentPadding ??
              EdgeInsets.symmetric(
                horizontal: AppConstants.blockPaddingHorizontal,
                vertical: compact ? 0 : AppConstants.blockPaddingVerticalTiny,
              ),
          child: Align(alignment: Alignment.centerLeft, child: fieldRow),
        );

        if (expand) {
          fieldRow = SizedBox.expand(child: fieldRow);
        } else if (minHeight != null) {
          fieldRow = ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight!),
            child: fieldRow,
          );
        }

        return Container(
          decoration: BoxDecoration(
            color: fillColor ?? EventBlockStyle.fill(baseColor, dark: dark),
            borderRadius: BorderRadius.circular(radius),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: ringColor,
              width: borderWidth ?? AppConstants.selectedBorderWidth,
            ),
          ),
          clipBehavior: showStripe ? Clip.antiAlias : Clip.none,
          child: showStripe
              ? Stack(
                  children: <Widget>[
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: AppConstants.blockStripeWidth,
                      child: ColoredBox(
                        color: EventBlockStyle.stripe(baseColor, dark: dark),
                      ),
                    ),
                    fieldRow,
                  ],
                )
              : fieldRow,
        );
      },
    );
  }
}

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
    _text.text = ref.read(inlineInputProvider.notifier).draft;
    _text.addListener(_pushDraft);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant InlineInputCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode == null && widget.focusNode != null) {
      if (_ownedFocusNode?.hasFocus == true) _ownedFocusNode!.unfocus();
      _ownedFocusNode?.dispose();
      _ownedFocusNode = null;
    }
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
    return InlineEventCardFrame(
      fieldKey: const Key('inlineTitleField'),
      baseColor: const Color(Event.defaultColorArgb),
      controller: _text,
      focusNode: _focusNode,
      hintText: '添加标题',
      onSubmitted: (_) => _submit(),
    );
  }
}
