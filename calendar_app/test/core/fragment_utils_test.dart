import 'package:calendar_app/core/utils/fragment_utils.dart';
import 'package:calendar_app/data/models/event_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// T54／§11.4b：连续短记录合并（碎片色带）的纯算法验收。
void main() {
  final day = DateTime(2026, 11, 18);
  DateTime at(int h, int m) => day.add(Duration(hours: h, minutes: m));

  Event ev(String id, DateTime start, int minutes) => Event(
    id: id,
    title: id,
    startTime: start,
    endTime: start.add(Duration(minutes: minutes)),
    color: 0xFF4A90D9,
    createdAt: start,
    updatedAt: start,
  );

  test('相邻 ≥2 条、每条 <20 分钟才并成色带', () {
    final bands = buildFragmentBands(<Event>[
      ev('a', at(10, 0), 10),
      ev('b', at(10, 10), 7),
      ev('c', at(10, 17), 13),
    ]);

    expect(bands, hasLength(1));
    expect(bands.single.events.map((e) => e.id), <String>['a', 'b', 'c']);
    expect(bands.single.startTime, at(10, 0));
    expect(bands.single.endTime, at(10, 30));
  });

  test('孤立短记录不并；长记录打断连续段', () {
    expect(buildFragmentBands(<Event>[ev('a', at(9, 0), 10)]), isEmpty);

    final bands = buildFragmentBands(<Event>[
      ev('a', at(9, 0), 10),
      ev('b', at(9, 10), 10),
      ev('long', at(9, 20), 60),
      ev('c', at(10, 20), 10),
    ]);
    expect(bands, hasLength(1));
    expect(bands.single.events.map((e) => e.id), <String>['a', 'b']);
  });

  test('端点相接算连续，隔一分钟就断开', () {
    expect(
      buildFragmentBands(<Event>[
        ev('a', at(9, 0), 10),
        ev('b', at(9, 10), 10),
      ]),
      hasLength(1),
    );
    expect(
      buildFragmentBands(<Event>[
        ev('a', at(9, 0), 10),
        ev('b', at(9, 11), 10),
      ]),
      isEmpty,
    );
  });

  test('阈值严格小于 20 分钟：正好 20 分钟不参与合并', () {
    expect(
      buildFragmentBands(<Event>[
        ev('a', at(9, 0), 20),
        ev('b', at(9, 20), 20),
      ]),
      isEmpty,
    );
    expect(
      buildFragmentBands(<Event>[
        ev('a', at(9, 0), 19),
        ev('b', at(9, 19), 19),
      ]),
      hasLength(1),
    );
  });

  test('输入乱序也按 startTime 排序后合并', () {
    final bands = buildFragmentBands(<Event>[
      ev('c', at(9, 20), 10),
      ev('a', at(9, 0), 10),
      ev('b', at(9, 10), 10),
    ]);
    expect(bands.single.events.map((e) => e.id), <String>['a', 'b', 'c']);
  });

  test('收起态＝成员换成一条合成事件（id 稳定、起止＝整段、取首条颜色）', () {
    final layout = layoutDay(<Event>[
      ev('a', at(9, 0), 10),
      ev('b', at(9, 10), 10),
      ev('c', at(9, 20), 10),
      ev('long', at(11, 0), 60),
    ], expanded: const <String>{});

    final band = layout.bands.values.single;
    expect(band.id, startsWith('frag:'));
    expect(layout.bands.containsKey(band.id), isTrue);
    expect(layout.expandedOwner, isEmpty);

    // 成员不进布局，合成事件在
    expect(layout.events.map((e) => e.id), isNot(contains('a')));
    expect(layout.events.map((e) => e.id), contains(band.id));
    expect(layout.events.map((e) => e.id), contains('long'));
    final synth = layout.events.firstWhere((e) => e.id == band.id);
    expect(synth.startTime, at(9, 0));
    expect(synth.endTime, at(9, 30));
    expect(synth.color, 0xFF4A90D9);
  });

  test('展开态＝原样逐条，并记住成员→色带的归属（点块收起）', () {
    final events = <Event>[ev('a', at(9, 0), 10), ev('b', at(9, 10), 10)];
    final collapsed = layoutDay(events, expanded: const <String>{});
    final bandId = collapsed.bands.keys.single;

    final expanded = layoutDay(events, expanded: <String>{bandId});
    expect(expanded.bands, isEmpty);
    expect(expanded.events.map((e) => e.id), <String>['a', 'b']);
    expect(expanded.expandedOwner, <String, String>{'a': bandId, 'b': bandId});
  });

  test('合成事件 id 与成员集合绑定：换一批记录就换 id，展开态不会串日', () {
    final one = FragmentBand(<Event>[
      ev('a', at(9, 0), 10),
      ev('b', at(9, 10), 10),
    ]);
    final other = FragmentBand(<Event>[
      ev('c', at(9, 0), 10),
      ev('d', at(9, 10), 10),
    ]);
    expect(one.id, isNot(other.id));
    expect(
      FragmentBand(<Event>[ev('a', at(9, 0), 10), ev('b', at(9, 10), 10)]).id,
      one.id,
    );
  });
}
