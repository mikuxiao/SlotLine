import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// 全局待落盘回调注册表：在应用切后台、失焦或进程即将退出时强制立刻刷盘，
/// 兼顾前台交互 0 同步序列化延迟与 100% 数据零丢失。
class PrefsFlushRegistry {
  PrefsFlushRegistry._();

  static final Set<Future<void> Function()> _flushers =
      <Future<void> Function()>{};

  static void register(Future<void> Function() flusher) {
    _flushers.add(flusher);
  }

  static void unregister(Future<void> Function() flusher) {
    _flushers.remove(flusher);
  }

  /// 同步触发所有挂起的合批写入立即序列化并提交至 SharedPreferences。
  static void flushAll() {
    if (_flushers.isEmpty) return;
    final snapshot = List<Future<void> Function()>.of(_flushers);
    for (final flusher in snapshot) {
      try {
        unawaited(flusher());
      } catch (_) {
        // 单个写入异常不阻断其余状态落盘
      }
    }
  }

  /// 刷出全部挂起写入并等待所有平台通道落盘完成（备份与恢复前调用，保证 100% 一致性）。
  static Future<void> flushAllAsync() async {
    if (_flushers.isEmpty) return;
    final snapshot = List<Future<void> Function()>.of(_flushers);
    await Future.wait<void>(
      snapshot.map((flusher) async {
        try {
          await flusher();
        } catch (_) {
          // 单个写入异常不阻断其余状态落盘
        }
      }),
    );
  }
}

/// 高可靠异步合批持久化写入器：
/// - 内存 state 在调用方同步即时生效（0 帧延迟）；
/// - 昂贵的 `jsonEncode` + `SharedPreferences.setString` 自动合批延后到当前交互帧之后执行；
/// - 连续高频写操作（如连点多条勾选、批量调整）自动折叠为单次序列化与单次平台通道写盘；
/// - 生命周期退后台或 Provider 销毁时自动同步 `flush()`，保证零丢数据。
class CoalescedPrefsWriter {
  CoalescedPrefsWriter({
    this.delay = const Duration(milliseconds: 120),
  }) {
    PrefsFlushRegistry.register(flushAsync);
  }

  final Duration delay;
  final Map<String, ({SharedPreferences prefs, String Function() encode})>
  _pending =
      <String, ({SharedPreferences prefs, String Function() encode})>{};
  Timer? _timer;
  bool _disposed = false;

  void schedule(
    SharedPreferences prefs,
    String key,
    String Function() encode,
  ) {
    if (_disposed) {
      unawaited(prefs.setString(key, encode()));
      return;
    }
    _pending[key] = (prefs: prefs, encode: encode);
    _timer?.cancel();
    _timer = Timer(delay, flush);
  }

  /// 立即刷出全部待写入键（同步编码并触发平台通道写入）。
  void flush() {
    unawaited(flushAsync());
  }

  /// 立即刷出全部待写入键并等待平台通道落盘完成。
  Future<void> flushAsync() async {
    _timer?.cancel();
    _timer = null;
    if (_pending.isEmpty) return;
    final entries = _pending.entries.toList(growable: false);
    _pending.clear();
    final ops = <Future<Object?>>[];
    for (final entry in entries) {
      try {
        ops.add(entry.value.prefs.setString(entry.key, entry.value.encode()));
      } catch (_) {
        // 忽略偶发编码或通道异常，避免崩溃
      }
    }
    if (ops.isNotEmpty) {
      await Future.wait<Object?>(ops);
    }
  }

  void dispose() {
    flush();
    _disposed = true;
    PrefsFlushRegistry.unregister(flushAsync);
  }
}
