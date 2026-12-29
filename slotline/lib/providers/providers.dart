import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/database/app_database.dart';
import '../data/models/event_model.dart';
import '../data/repositories/event_repository.dart';
import '../data/repositories/event_repository_impl.dart';
import 'settings_provider.dart';

/// 全局常驻：SharedPreferences（main 同步预加载后 override，§7.2）
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('main 里必须 override'),
);

/// 组合根；测试/预览用 override 换内存库
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase.open();
  ref.onDispose(db.close);
  return db;
});

/// 事件库写变更版本号（轻量递增，用于触发本地自动备份脏标记，无循环依赖）。
final eventMutationRevisionProvider = StateProvider<int>((ref) => 0);

final eventRepositoryProvider = Provider<EventRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  // settings 仅在导出 JSON 时按需读取；严禁 ref.watch(settingsProvider)，
  // 否则修改主题、缩放或任何设置项都会销毁重建全部 SQLite 实时 watch() 流。
  return DriftEventRepository(
    db,
    settingsReader: () => ref.read(settingsProvider),
    onMutated: () {
      ref.read(eventMutationRevisionProvider.notifier).state++;
    },
  );
});

/// 撤销动作（§7.2）：撤销＝恢复 before 再写一次库
class UndoAction {
  const UndoAction({required this.before, this.after});

  final Event before;
  final Event? after;
}

class UndoStackNotifier extends Notifier<List<UndoAction>> {
  static const _limit = 20;

  @override
  List<UndoAction> build() => const <UndoAction>[];

  void push(UndoAction action) {
    state = <UndoAction>[
      ...state,
      action,
    ].skip(state.length + 1 > _limit ? 1 : 0).toList(growable: false);
  }

  UndoAction? peekLast() => state.isEmpty ? null : state.last;

  /// 弹出并返回，供撤销按钮用
  UndoAction? popLast() {
    if (state.isEmpty) return null;
    final action = state.last;
    state = state.sublist(0, state.length - 1);
    return action;
  }

  void clear() => state = const <UndoAction>[];
}

final undoStackProvider = NotifierProvider<UndoStackNotifier, List<UndoAction>>(
  UndoStackNotifier.new,
);

/// 撤销一步：写回 before。只由 UI 触发（Snackbar 的撤销按钮），故收 WidgetRef。
Future<Event?> performUndo(WidgetRef ref) async {
  final action = ref.read(undoStackProvider.notifier).popLast();
  if (action == null) return null;
  await ref.read(eventRepositoryProvider).restore(action.before);
  return action.before;
}

/// UI 单向事件总线（§7.2）
sealed class UiEvent {
  const UiEvent();
}

class ShowSnackEvent extends UiEvent {
  const ShowSnackEvent({required this.message, this.canUndo = false});

  final String message;
  final bool canUndo;
}

class UiEventBus {
  final _controller = StreamController<UiEvent>.broadcast();

  Stream<UiEvent> get stream => _controller.stream;

  void emit(UiEvent event) {
    if (!_controller.isClosed) _controller.add(event);
  }

  void dispose() => _controller.close();
}

final uiEventBusProvider = Provider<UiEventBus>((ref) {
  final bus = UiEventBus();
  ref.onDispose(bus.dispose);
  return bus;
});

final uiEventsProvider = StreamProvider<UiEvent>(
  (ref) => ref.watch(uiEventBusProvider).stream,
);

/// 每分钟一个心跳，供当前时间线与药丸刷新（§6.3 / §7.1）。
/// 无监听时经 `onCancel` 自动停表省电，恢复监听时经 `onResume` 立即刷新并重启。
final currentTimeProvider = NotifierProvider<CurrentTimeNotifier, DateTime>(
  CurrentTimeNotifier.new,
);

class CurrentTimeNotifier extends Notifier<DateTime> {
  Timer? _timer;

  void _start() {
    _timer ??= Timer.periodic(
      const Duration(minutes: 1),
      (_) => state = DateTime.now(),
    );
  }

  void _onResume() {
    _start();
    Future<void>.microtask(() {
      if (_timer != null) state = DateTime.now();
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  DateTime build() {
    _start();
    ref.onCancel(_stop);
    ref.onResume(_onResume);
    ref.onDispose(_stop);
    return DateTime.now();
  }
}
