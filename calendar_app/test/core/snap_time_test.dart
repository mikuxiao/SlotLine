import 'package:calendar_app/core/utils/snap_time.dart';
import 'package:calendar_app/data/models/settings_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// T12：吸附粒度随缩放走（§8.3／§11.2）。
/// 设置页切档属 M5，这里先锁算法口径：≤1.0x→30、≤1.5x→15、>1.5x→5。
void main() {
  const fixed = AppSettings(snapGranularity: 'fixed', fixedSnapMinutes: 30);
  const byZoom = AppSettings(snapGranularity: 'zoom_based');

  test('固定档：吸附粒度不随缩放变化', () {
    for (final zoom in <double>[0.5, 1.17, 2.5]) {
      expect(resolveSnapMinutes(zoom, fixed), 30);
    }
  });

  test('跟随缩放：三档边界', () {
    expect(resolveSnapMinutes(0.8, byZoom), 30);
    expect(resolveSnapMinutes(1.0, byZoom), 30);
    expect(resolveSnapMinutes(1.2, byZoom), 15);
    expect(resolveSnapMinutes(1.5, byZoom), 15);
    expect(resolveSnapMinutes(1.8, byZoom), 5);
    expect(resolveSnapMinutes(2.5, byZoom), 5);
  });
}
