import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/event_model.dart';
import 'event_axis_provider.dart';
import 'providers.dart';
import 'settings_provider.dart';

class SlotSelection {
  const SlotSelection({
    required this.startDateTime,
    required this.durationInMinutes,
  });

  final DateTime startDateTime;
  final int durationInMinutes;

  @override
  bool operator ==(Object other) =>
      other is SlotSelection &&
      other.startDateTime == startDateTime &&
      other.durationInMinutes == durationInMinutes;

  @override
  int get hashCode => Object.hash(startDateTime, durationInMinutes);
}

class InlineInputState {
  const InlineInputState({required this.selection, required this.draft});

  final SlotSelection selection;
  final String draft;

  DateTime get start => selection.startDateTime;
  DateTime get end => start.add(Duration(minutes: selection.durationInMinutes));
}

class InlineInputNotifier extends AutoDisposeNotifier<InlineInputState?> {
  /// 将草稿文本保存在 Notifier 内部字段而非每次按键替换 `state`，
  /// 彻底避免每输入 1 个字符广播整棵时间轴与 `InlineInputBar` 重建。
  String _draft = '';

  @override
  InlineInputState? build() {
    _draft = '';
    return null;
  }

  /// 页面在库开出选区时调用：开或更新。
  void syncSelection(SlotSelection selection) {
    final current = state;
    if (current != null && current.selection == selection) return;
    if (current == null) _draft = '';
    state = InlineInputState(selection: selection, draft: _draft);
  }

  /// 提交后尚未结束的手势不能重新打开输入态。
  void updateSelection(SlotSelection selection) {
    if (state == null) return;
    syncSelection(selection);
  }

  /// 当前草稿只读访问器（供卡片重建时恢复输入文本，零广播开销）。
  String get draft => _draft;

  /// 零广播更新当前草稿，提交时由 [take] 一并带出。
  void setDraft(String draft) {
    if (state == null || _draft == draft) return;
    _draft = draft;
  }

  /// 取走并关闭。提交与取消都走这里，第二次调用拿到 null，故不会重复写库。
  InlineInputState? take() {
    final current = state;
    if (current == null) return null;
    final takenDraft = _draft;
    _draft = '';
    state = null;
    return InlineInputState(selection: current.selection, draft: takenDraft);
  }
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
  final defaultColor = ref.read(settingsProvider).defaultEventColor;
  final event = Event.create(
    title: title,
    startTime: taken.start,
    endTime: taken.end,
    color: defaultColor,
  );
  await repo.createEvent(event);
  axis.registerExplicitTimedEvent(event.id, taken.selection.durationInMinutes);
  return event;
}
