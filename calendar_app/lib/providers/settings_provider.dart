import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/settings_model.dart';
import 'providers.dart';

/// 全局常驻；改了即生效并立即回写，不防抖（§7.2 / §6.4）
class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => AppSettings.load(ref.watch(sharedPreferencesProvider));

  Future<void> update(void Function(AppSettingsBuilder s) mutate) async {
    final builder = AppSettingsBuilder(state);
    mutate(builder);
    final next = builder.build();
    if (next == state) return;
    state = next;
    await next.save(ref.read(sharedPreferencesProvider));
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

/// 可变构造器，避免每个设置项写一遍 copyWith。
/// 不用 copyWith 传 null：那里的 `??` 分不开「不改」与「清空」。
class AppSettingsBuilder {
  AppSettingsBuilder(this._next);

  AppSettings _next;

  AppSettings build() => _next;

  void setDefaultDurationMinutes(int v) =>
      _next = _next.copyWith(defaultDurationMinutes: v);

  void setSnapGranularity(String v) =>
      _next = _next.copyWith(snapGranularity: v);

  void setFixedSnapMinutes(int v) =>
      _next = _next.copyWith(fixedSnapMinutes: v);

  void setTimelineRange(String v) => _next = _next.copyWith(timelineRange: v);

  void setCustomStartHour(int? v) => _next = AppSettings(
    defaultDurationMinutes: _next.defaultDurationMinutes,
    snapGranularity: _next.snapGranularity,
    fixedSnapMinutes: _next.fixedSnapMinutes,
    timelineRange: _next.timelineRange,
    customStartHour: v,
    customEndHour: _next.customEndHour,
    firstDayOfWeek: _next.firstDayOfWeek,
    themeMode: _next.themeMode,
    defaultEventColor: _next.defaultEventColor,
    zoomLevel: _next.zoomLevel,
    blockIconMode: _next.blockIconMode,
    deckColorStyle: _next.deckColorStyle,
    timelineSwipeDayEnabled: _next.timelineSwipeDayEnabled,
    textScaleMode: _next.textScaleMode,
    checkinStatsEnabled: _next.checkinStatsEnabled,
  );

  void setCustomEndHour(int? v) => _next = AppSettings(
    defaultDurationMinutes: _next.defaultDurationMinutes,
    snapGranularity: _next.snapGranularity,
    fixedSnapMinutes: _next.fixedSnapMinutes,
    timelineRange: _next.timelineRange,
    customStartHour: _next.customStartHour,
    customEndHour: v,
    firstDayOfWeek: _next.firstDayOfWeek,
    themeMode: _next.themeMode,
    defaultEventColor: _next.defaultEventColor,
    zoomLevel: _next.zoomLevel,
    blockIconMode: _next.blockIconMode,
    deckColorStyle: _next.deckColorStyle,
    timelineSwipeDayEnabled: _next.timelineSwipeDayEnabled,
    textScaleMode: _next.textScaleMode,
    checkinStatsEnabled: _next.checkinStatsEnabled,
  );

  void setThemeMode(String v) => _next = _next.copyWith(themeMode: v);

  void setDefaultEventColor(int v) =>
      _next = _next.copyWith(defaultEventColor: v);

  void setZoomLevel(double v) => _next = _next.copyWith(zoomLevel: v);

  void setDeckColorStyle(String v) =>
      _next = _next.copyWith(deckColorStyle: v);

  void setTimelineSwipeDayEnabled(bool v) =>
      _next = _next.copyWith(timelineSwipeDayEnabled: v);

  void setTextScaleMode(String v) =>
      _next = _next.copyWith(textScaleMode: v);

  void setCheckinStatsEnabled(bool v) =>
      _next = _next.copyWith(checkinStatsEnabled: v);
}
