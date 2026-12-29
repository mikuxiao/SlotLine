import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/overlap_utils.dart';
import '../core/utils/snap_time.dart';
import '../core/utils/time_utils.dart';
import '../data/models/event_model.dart';
import 'providers.dart';
import 'settings_provider.dart';

/// 当前日期唯一来源（§6.5：禁止组件里再放 _currentDate）
final currentDateProvider = StateProvider.autoDispose<DateTime>(
  (ref) => TimeUtils.dayStartOf(DateTime.now()),
);

/// 缩放级别：默认从设置恢复（出厂 1.17 ≈70dp/时，D44）
final zoomLevelProvider = StateProvider.autoDispose<double>(
  (ref) => ref.read(settingsProvider).zoomLevel,
);

final hourHeightProvider = Provider.autoDispose<double>(
  (ref) => TimeUtils.hourHeightOf(ref.watch(zoomLevelProvider)),
);

/// 高度／分钟，与库的单位对齐（§11.1）
final heightPerMinuteProvider = Provider.autoDispose<double>(
  (ref) => ref.watch(hourHeightProvider) / 60,
);

/// 吸附粒度（§8.3）
final snapMinutesProvider = Provider.autoDispose<int>(
  (ref) => resolveSnapMinutes(
    ref.watch(zoomLevelProvider),
    ref.watch(settingsProvider),
  ),
);

/// 将任意 [DateTime] 归一化为整型日期键 `YYYYMMDD`，从根源杜绝携带时分秒的
/// DateTime 穿透 Riverpod family 缓存与破坏 LRU 保活池。
int dayCacheKeyOf(DateTime date) =>
    date.year * 10000 + date.month * 100 + date.day;

DateTime _dateFromCacheKey(int key) {
  final year = key ~/ 10000;
  final month = (key % 10000) ~/ 100;
  final day = key % 100;
  return DateTime(year, month, day);
}

/// 按日事件流的无 Timer 同步 LRU 保活池：
/// - 保留最近访问/预热的若干天（默认 15 天，足以覆盖周条一屏 7 天及连续跨周翻页缓冲）；
/// - 底层仍为 Drift `watch()` 实时流，任何增删改均即时推送；
/// - 随 ProviderContainer 释放自动清理全部 KeepAliveLink，不留悬挂 Timer。
class _EventsKeepAlivePool {
  static const int maxCachedDays = 15;

  final LinkedHashMap<int, KeepAliveLink> _links =
      LinkedHashMap<int, KeepAliveLink>();

  KeepAliveLink retain(int dayKey, Ref ref) {
    final existing = _links.remove(dayKey);
    if (existing != null) {
      _links[dayKey] = existing;
      return existing;
    }
    final link = ref.keepAlive();
    _links[dayKey] = link;
    while (_links.length > maxCachedDays) {
      final oldestKey = _links.keys.first;
      _links.remove(oldestKey)?.close();
    }
    return link;
  }

  void touch(int dayKey) {
    final existing = _links.remove(dayKey);
    if (existing != null) {
      _links[dayKey] = existing;
    }
  }

  void release(int dayKey, KeepAliveLink link) {
    if (identical(_links[dayKey], link)) {
      _links.remove(dayKey);
    }
  }

  void dispose() {
    final snapshot = _links.values.toList(growable: false);
    _links.clear();
    for (final link in snapshot) {
      link.close();
    }
  }
}

final _eventsKeepAlivePoolProvider = Provider<_EventsKeepAlivePool>((ref) {
  final pool = _EventsKeepAlivePool();
  ref.onDispose(pool.dispose);
  return pool;
});

/// 底层按整型日期键去重的唯一真实 Drift 事件流（100% 免疫带时分秒的 DateTime 穿透）。
final _eventsByDayKeyProvider =
    StreamProvider.autoDispose.family<List<Event>, int>((ref, dayKey) {
      final day = _dateFromCacheKey(dayKey);
      final pool = ref.read(_eventsKeepAlivePoolProvider);
      final link = pool.retain(dayKey, ref);
      ref.onDispose(() => pool.release(dayKey, link));
      return ref.watch(eventRepositoryProvider).watchEventsForDate(day);
    });

/// 静默预热指定日期左右各 [radius] 天的事件流，使切天首帧即同步命中内存数据，
/// 消除异步 SQLite 首次查询导致的空态闪白与布局二次跳变。
void prefetchEventsAroundDay(
  WidgetRef ref,
  DateTime centerDay, {
  int radius = 3,
}) {
  final base = TimeUtils.dayStartOf(centerDay);
  final pool = ref.read(_eventsKeepAlivePoolProvider);
  // 从外圈到中心依次预热/触碰，使中心与紧邻日位于 LRU 队尾（最不易被淘汰）。
  final offsets = <int>[];
  for (int step = radius; step >= 1; step--) {
    offsets
      ..add(-step)
      ..add(step);
  }
  offsets.add(0);
  for (final delta in offsets) {
    final target = DateTime(base.year, base.month, base.day + delta);
    final key = dayCacheKeyOf(target);
    pool.touch(key);
    ref.read(_eventsByDayKeyProvider(key));
  }
}

/// 事件单一数据源＝Drift watch()（底层按整型日期键归一并结合 LRU 邻日保活，
/// 即使误传含时分秒的 DateTime 也 100% 共享同一条 SQLite 流）。
final eventsProvider = Provider.autoDispose
    .family<AsyncValue<List<Event>>, DateTime>((ref, date) {
      final key = dayCacheKeyOf(date);
      ref.read(_eventsKeepAlivePoolProvider).touch(key);
      return ref.watch(_eventsByDayKeyProvider(key));
    });

/// 重叠分组纯计算（§11.4），按日键复用。
final _overlapGroupByDayKeyProvider = Provider.autoDispose
    .family<List<OverlapGroup>, int>((ref, dayKey) {
      final events =
          ref.watch(_eventsByDayKeyProvider(dayKey)).valueOrNull ??
          const <Event>[];
      return buildOverlapGroups(events);
    });

final overlapGroupProvider = Provider.autoDispose
    .family<List<OverlapGroup>, DateTime>((ref, date) {
      return ref.watch(_overlapGroupByDayKeyProvider(dayCacheKeyOf(date)));
    });

/// 色带展开态（D41）：仅内存态，换日/换密度即清空，不落库。M2/T54 实装。
final expandedBandsProvider = StateProvider.autoDispose
    .family<Set<String>, DateTime>((ref, date) => <String>{});
