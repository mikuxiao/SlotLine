import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/app_constants.dart';
import '../core/utils/overlap_utils.dart';
import '../core/utils/snap_time.dart';
import '../core/utils/time_utils.dart';
import '../data/models/event_model.dart';
import 'providers.dart';
import 'settings_provider.dart';

/// 当前日期唯一来源（§6.5：禁止组件里再放 _currentDate）
final currentDateProvider = StateProvider.autoDispose<DateTime>(
    (ref) => TimeUtils.dayStartOf(DateTime.now()));

/// 缩放级别：出厂 1.17 ≈70dp/时（D44）
final zoomLevelProvider = StateProvider.autoDispose<double>(
    (ref) => AppConstants.defaultZoom);

final hourHeightProvider = Provider.autoDispose<double>(
    (ref) => TimeUtils.hourHeightOf(ref.watch(zoomLevelProvider)));

/// 高度／分钟，与库的单位对齐（§11.1）
final heightPerMinuteProvider = Provider.autoDispose<double>(
    (ref) => ref.watch(hourHeightProvider) / 60);

/// 吸附粒度（§8.3）
final snapMinutesProvider = Provider.autoDispose<int>((ref) => resolveSnapMinutes(
      ref.watch(zoomLevelProvider),
      ref.watch(settingsProvider),
    ));

/// 事件单一数据源＝Drift watch()
final eventsProvider = StreamProvider.autoDispose.family<List<Event>, DateTime>(
  (ref, date) {
    final day = TimeUtils.dayStartOf(date);
    return ref.watch(eventRepositoryProvider).watchEventsForDate(day);
  },
);

/// 重叠分组纯计算（§11.4）
final overlapGroupProvider = Provider.autoDispose.family<List<OverlapGroup>, DateTime>(
  (ref, date) {
    final events = ref.watch(eventsProvider(date)).value ?? const <Event>[];
    return buildOverlapGroups(events);
  },
);

/// 色带展开态（D41）：仅内存态，换日/换密度即清空，不落库。M2/T54 实装。
final expandedBandsProvider =
    StateProvider.autoDispose.family<Set<String>, DateTime>(
        (ref, date) => <String>{});
