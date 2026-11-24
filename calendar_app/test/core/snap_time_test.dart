import 'package:calendar_app/core/utils/snap_time.dart';
import 'package:calendar_app/data/models/settings_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// T12 / D76：吸附与时间轴颗粒度随缩放走（2 小时 → 1 小时 → 30 分钟 → 10 分钟）。
void main() {
  const fixed = AppSettings(snapGranularity: 'fixed', fixedSnapMinutes: 30);
  const byZoom = AppSettings(snapGranularity: 'zoom_based');

  test('固定档：吸附粒度不随缩放变化', () {
    for (final zoom in <double>[0.38, 1.17, 2.5]) {
      expect(resolveSnapMinutes(zoom, fixed), 30);
    }
  });

  test('跟随缩放：四档边界（120 / 60 / 30 / 10 分钟）', () {
    expect(resolveSnapMinutes(0.38, byZoom), 120); // ~22.8 dp/h < 32
    expect(resolveSnapMinutes(0.5, byZoom), 120); // 30 dp/h < 32
    expect(resolveSnapMinutes(0.6, byZoom), 60); // 36 dp/h in [32, 58)
    expect(resolveSnapMinutes(0.95, byZoom), 60); // 57 dp/h < 58
    expect(resolveSnapMinutes(1.0, byZoom), 30); // 60 dp/h in [58, 120)
    expect(resolveSnapMinutes(1.17, byZoom), 30); // 默认 ~70.2 dp/h
    expect(resolveSnapMinutes(2.0, byZoom), 10); // 120 dp/h >= 120
    expect(resolveSnapMinutes(3.5, byZoom), 10); // 210 dp/h
  });
}
