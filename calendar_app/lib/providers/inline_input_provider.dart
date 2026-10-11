import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:infinite_calendar_view/infinite_calendar_view.dart' as icv;

import '../data/models/event_model.dart';
import 'providers.dart';

/// 内联输入状态（§7.1／§8.1）。选区手势全交给库，这里只存
/// 「最近一次选区 ＋ 草稿文本」，所以点框外销毁输入块时草稿不丢。
class InlineInputState {
  const InlineInputState({required this.selection, required this.draft});

  final icv.SlotSelection selection;
  final String draft;

  DateTime get start => selection.startDateTime;
  DateTime get end =>
      start.add(Duration(minutes: selection.durationInMinutes));
}

class InlineInputNotifier extends AutoDisposeNotifier<InlineInputState?> {
  @override
  InlineInputState? build() => null;

  /// 卡片每帧把库的选区同步进来（长按拖选／拉伸会改 start 与 duration）。
  void syncSelection(icv.SlotSelection selection) {
    final current = state;
    if (current != null && _same(current.selection, selection)) return;
    state = InlineInputState(selection: selection, draft: current?.draft ?? '');
  }

  void setDraft(String draft) {
    final current = state;
    if (current == null || current.draft == draft) return;
    state = InlineInputState(selection: current.selection, draft: draft);
  }

  /// 取走并关闭。提交与取消都走这里，第二次调用拿到 null，故不会重复写库。
  InlineInputState? take() {
    final current = state;
    state = null;
    return current;
  }

  static bool _same(icv.SlotSelection a, icv.SlotSelection b) =>
      a.columnIndex == b.columnIndex &&
      a.startDateTime == b.startDateTime &&
      a.durationInMinutes == b.durationInMinutes;
}

final inlineInputProvider =
    NotifierProvider.autoDispose<InlineInputNotifier, InlineInputState?>(
        InlineInputNotifier.new);

/// 标准时长档：改库选区的 duration，块随之长／缩，提交仍以选区为准。
void setInlineInputDuration(
  WidgetRef ref,
  icv.EventsController controller,
  int minutes,
) {
  final selection = ref.read(inlineInputProvider)?.selection;
  if (selection == null || selection.durationInMinutes == minutes) return;
  controller.changeSlotSelection(icv.SlotSelection(
    selection.columnIndex,
    selection.initialStartDateTime,
    selection.startDateTime,
    minutes,
  ));
}

/// 点框外／Enter 的共同出口：有草稿就落库并立即渲染，空草稿＝取消不创建。
Future<Event?> submitInlineInput(WidgetRef ref) async {
  final taken = ref.read(inlineInputProvider.notifier).take();
  if (taken == null) return null;
  final title = taken.draft.trim();
  if (title.isEmpty) return null;
  if (!isValidEventRange(taken.start, taken.end)) return null;

  final event = Event.create(
    title: title,
    startTime: taken.start,
    endTime: taken.end,
  );
  await ref.read(eventRepositoryProvider).createEvent(event);
  return event;
}
