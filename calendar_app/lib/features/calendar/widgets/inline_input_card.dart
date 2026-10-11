import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:infinite_calendar_view/infinite_calendar_view.dart' as icv;

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/inline_input_provider.dart';
import 'event_block.dart';

/// 内联输入块（§8.1／T8）：点空档后库托管的时间块里只有标题输入框，
/// 不弹对话框。时间提示与标准时长档在页面层的 `InlineInputBar`，
/// 因为块高等于选区高（30 分钟档＝35dp），放不下第二行。
class InlineInputCard extends ConsumerStatefulWidget {
  const InlineInputCard({
    super.key,
    required this.selection,
    required this.controller,
  });

  final icv.SlotSelection selection;
  final icv.EventsController controller;

  @override
  ConsumerState<InlineInputCard> createState() => _InlineInputCardState();
}

class _InlineInputCardState extends ConsumerState<InlineInputCard> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(_pushDraft);
    // 首次可见即抢焦点弹键盘（§9.3）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ready = true;
      _pushSelection();
      _focusNode.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant InlineInputCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_ready) return;
    // 长按拖选／边缘拉伸会直接改写库的选区，跟一帧同步到 provider
    WidgetsBinding.instance
        .addPostFrameCallback((_) => mounted ? _pushSelection() : null);
  }

  void _pushSelection() =>
      ref.read(inlineInputProvider.notifier).syncSelection(widget.selection);

  void _pushDraft() =>
      ref.read(inlineInputProvider.notifier).setDraft(_text.value.text);

  Future<void> _submit() async {
    _focusNode.unfocus();
    await submitInlineInput(ref);
    widget.controller.changeSlotSelection(null);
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
          Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppConstants.blockPaddingHorizontal,
                vertical: AppConstants.blockPaddingVerticalTiny),
            child: TextField(
              key: const Key('inlineTitleField'),
              controller: _text,
              focusNode: _focusNode,
              maxLines: 1,
              minLines: 1,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              cursorColor: AppColors.primary,
              style: AppTextStyles.blockTitle.copyWith(color: tokens.blockTitle),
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
        ],
      ),
    );
  }
}
