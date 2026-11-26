import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/event_axis_models.dart';
import '../data/models/event_model.dart';
import 'event_axis_provider.dart';
import 'providers.dart';

class SlotSelection {
  const SlotSelection({
    required this.startDateTime,
    required this.durationInMinutes,
  });

  final DateTime startDateTime;
  final int durationInMinutes;
}

class InlineInputState {
  const InlineInputState({required this.selection, required this.draft});

  final SlotSelection selection;
  final String draft;

  DateTime get start => selection.startDateTime;
  DateTime get end => start.add(Duration(minutes: selection.durationInMinutes));
}

class InlineInputNotifier extends AutoDisposeNotifier<InlineInputState?> {
  @override
  InlineInputState? build() => null;

  /// 页面在库开出选区时调用：开或更新。
  void syncSelection(SlotSelection selection) {
    final current = state;
    if (current != null && _same(current.selection, selection)) return;
    state = InlineInputState(selection: selection, draft: current?.draft ?? '');
  }

  /// 提交后尚未结束的手势不能重新打开输入态。
  void updateSelection(SlotSelection selection) {
    if (state == null) return;
    syncSelection(selection);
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

  static bool _same(SlotSelection a, SlotSelection b) =>
      a.startDateTime == b.startDateTime &&
      a.durationInMinutes == b.durationInMinutes;
}

final inlineInputProvider =
    NotifierProvider.autoDispose<InlineInputNotifier, InlineInputState?>(
      InlineInputNotifier.new,
    );

/// 点框外／Enter 的共同出口：有草稿就落库并立即渲染，空草稿＝取消不创建。
Future<Event?> submitInlineInput(WidgetRef ref) async {
  final taken = ref.read(inlineInputProvider.notifier).take();
  if (taken == null) return null;
  final title = taken.draft.trim();
  if (title.isEmpty) return null;
  if (!isValidEventRange(taken.start, taken.end)) return null;

  final repo = ref.read(eventRepositoryProvider);
  final axis = ref.read(eventAxisProvider.notifier);
  final activeCatId = ref.read(activeNodeCategoryProvider);
  final activeCat = activeCatId == null ||
          activeCatId == NodeCategory.uncategorizedId
      ? null
      : ref
            .read(eventAxisProvider)
            .nodeCategories
            .where((c) => c.id == activeCatId)
            .firstOrNull;
  final event = Event.create(
    title: title,
    startTime: taken.start,
    endTime: taken.end,
    color: activeCat?.colorArgb ?? Event.defaultColorArgb,
  );
  await repo.createEvent(event);
  axis.setExplicitTime(event.id, true);
  axis.setExplicitDuration(event.id, taken.selection.durationInMinutes);
  if (activeCat != null) {
    axis.setEventCategory(event.id, activeCat.id);
  }
  return event;
}
