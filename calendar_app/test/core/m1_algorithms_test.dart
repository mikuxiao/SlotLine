import 'package:calendar_app/core/constants/app_constants.dart';
import 'package:calendar_app/core/utils/overlap_utils.dart';
import 'package:calendar_app/core/utils/snap_time.dart';
import 'package:calendar_app/core/utils/time_utils.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/data/models/settings_model.dart';
import 'package:flutter_test/flutter_test.dart';

final _day = DateTime(2026, 10, 9);

/// 当天墙钟 (hour:minute) 起、时长 [durationMinutes] 的事件
Event ev(String id, int hour, int minute, int durationMinutes) => Event(
      id: id,
      title: id,
      startTime: DateTime(_day.year, _day.month, _day.day, hour, minute),
      endTime: DateTime(_day.year, _day.month, _day.day, hour, minute)
          .add(Duration(minutes: durationMinutes)),
      color: Event.defaultColorArgb,
      createdAt: _day,
      updatedAt: _day,
    );

void main() {
  group('§11.1 时间 ⇄ 坐标', () {
    test('timeToY／yToTime 以当天 0 点为原点互逆', () {
      const hourHeight = 70.0; // 默认密度档（D44）
      final t = DateTime(2026, 10, 9, 14, 30);
      expect(TimeUtils.timeToY(t, hourHeight, _day), 1015.0); // 14.5 × 70
      expect(TimeUtils.yToTime(1015.0, hourHeight, _day), t);
    });

    test('zoomLevel 与 heightPerMinute 对齐：1.17 ⇒ 70.2dp/时', () {
      expect(TimeUtils.hourHeightOf(AppConstants.defaultZoom), closeTo(70.2, .001));
      expect(
          TimeUtils.heightPerMinuteOf(AppConstants.defaultZoom), closeTo(1.17, .001));
      expect(TimeUtils.heightPerMinuteOf(AppConstants.denseZoom), closeTo(.38, .001));
    });
  });

  group('§11.2 吸附', () {
    test('fixed 模式取设置粒度，zoom_based 按密度四档（D76）', () {
      expect(resolveSnapMinutes(1.17, const AppSettings()), 30); // 出厂 zoom_based 默认 70dp/h → 30
      const fixed = AppSettings(snapGranularity: 'fixed', fixedSnapMinutes: 15);
      expect(resolveSnapMinutes(2.4, fixed), 15);
      const byZoom = AppSettings(snapGranularity: 'zoom_based');
      expect(resolveSnapMinutes(0.38, byZoom), 120);
      expect(resolveSnapMinutes(0.8, byZoom), 60);
      expect(resolveSnapMinutes(1.17, byZoom), 30);
      expect(resolveSnapMinutes(2.4, byZoom), 10);
    });

    test('snapTime 四舍五入到整格，1440 分自动进位次日', () {
      expect(
          snapTime(DateTime(2026, 10, 9, 14, 46), 30), DateTime(2026, 10, 9, 15, 0));
      expect(
          snapTime(DateTime(2026, 10, 9, 14, 44), 30), DateTime(2026, 10, 9, 14, 30));
      expect(
          snapTime(DateTime(2026, 10, 9, 23, 46), 30), DateTime(2026, 10, 10, 0, 0));
    });

    test('clampSnap 先吸附再钳制（顺序反了会钳出非整粒度）', () {
      final min = DateTime(2026, 10, 9, 6, 0);
      final max = DateTime(2026, 10, 9, 23, 55);
      expect(clampSnap(DateTime(2026, 10, 9, 5, 10), min, max, 30), min);
      expect(clampSnap(DateTime(2026, 10, 10, 1, 0), min, max, 30),
          DateTime(2026, 10, 10)); // 越界钳到 max 的整格＝次日 00:00
      expect(dayStartLimit(_day), DateTime(2026, 10, 9, 23, 55));
    });
  });

  group('§11.4 重叠分组', () {
    test('端点接触不算重叠', () {
      final groups = buildOverlapGroups([
        ev('a', 14, 0, 60),
        ev('b', 15, 0, 60),
      ]);
      expect(groups.length, 2);
      expect(groups.first.columns, 1);
    });

    test('传递合并：桥接事件把两段并成一组（旧「只并第一命中组」会漏）', () {
      final groups = buildOverlapGroups([
        ev('a', 9, 0, 60), // 9:00–10:00
        ev('c', 10, 30, 90), // 10:30–12:00
        ev('b', 9, 45, 60), // 9:45–10:45，同时压住 a 与 c
      ]);
      expect(groups.length, 1);
      expect(groups.single.events.length, 3);
    });

    test('列数＝最大并发而非总数，上限 3（D11）', () {
      final two = buildOverlapGroups([
        ev('a', 9, 0, 60), // 9:00–10:00
        ev('b', 9, 30, 60), // 9:30–10:30
      ]);
      expect(two.single.maxConcurrency, 2);
      expect(two.single.columns, 2);

      final four = buildOverlapGroups([
        ev('a', 9, 0, 180),
        ev('b', 9, 0, 180),
        ev('c', 9, 0, 180),
        ev('d', 9, 0, 180),
      ]);
      expect(four.single.maxConcurrency, 4);
      expect(four.single.columns, AppConstants.maxOverlapColumns);
    });

    test('列号落在 0..columns-1，端点接触后可复用首列', () {
      final groups = buildOverlapGroups([
        ev('a', 9, 0, 60), // 9:00–10:00
        ev('b', 9, 30, 60), // 9:30–10:30
        ev('c', 10, 0, 30), // 10:00–10:30，与 a 只是端点接触
      ]);
      final g = groups.single;
      expect(g.columns, 2);
      expect(g.columnOf.values.every((c) => c >= 0 && c < g.columns), isTrue);
      expect(g.columnOf['c'], 0);
      expect(columnOfEvent(groups, 'c'), 0);
    });
  });
}
