import '../../data/models/event_model.dart';
import '../constants/app_constants.dart';

/// 碎片色带（D41／§11.4b）：连续短记录合并成一条无文字分段色带。
///
/// 合并只看分钟数（`fragMergeMinutes`），与密度无关，故 70dp／23dp 两档结果一致。
class FragmentBand {
  FragmentBand(List<Event> events)
    : events = List<Event>.unmodifiable(events),
      id = _idOf(events);

  static String _idOf(List<Event> events) =>
      'frag:${events.map((e) => e.id).join('|')}';

  /// 按 startTime 升序的成员
  final List<Event> events;

  /// 稳定标识＝合成布局事件的 id，也是展开态集合的键
  final String id;

  DateTime get startTime => events.first.startTime;

  DateTime get endTime =>
      events.map((e) => e.endTime).reduce((a, b) => a.isAfter(b) ? a : b);

  /// 合成布局事件：参与 §11.4 重叠分组，让色带与旁块同样并排
  Event toLayoutEvent() => Event(
    id: id,
    title: '',
    startTime: startTime,
    endTime: endTime,
    color: events.first.color,
    createdAt: events.first.createdAt,
    updatedAt: events.first.updatedAt,
  );
}

/// 相邻 ≥2 条、每条 <[mergeMinutes] 分钟才并；端点相接即算连续（§11.4b）。
List<FragmentBand> buildFragmentBands(
  List<Event> dayEvents, {
  int mergeMinutes = AppConstants.fragMergeMinutes,
}) {
  final sorted = <Event>[...dayEvents]
    ..sort((a, b) {
      final byStart = a.startTime.compareTo(b.startTime);
      return byStart != 0 ? byStart : a.endTime.compareTo(b.endTime);
    });

  final bands = <FragmentBand>[];
  final run = <Event>[];
  void flush() {
    if (run.length >= 2) bands.add(FragmentBand(List<Event>.of(run)));
    run.clear();
  }

  for (final event in sorted) {
    final short = event.duration.inMinutes < mergeMinutes;
    final adjacent =
        run.isNotEmpty && !event.startTime.isAfter(run.last.endTime);
    if (!short || !adjacent) {
      flush();
      if (short) run.add(event);
    } else {
      run.add(event);
    }
  }
  flush();
  return bands;
}

/// 当日交给布局层的事件：收起中的色带换成一个合成事件，
/// 已展开的色带按逐条原样返回（§11.4b④，展开态与重叠分组共用同一套算法）。
class DayLayout {
  const DayLayout({
    required this.events,
    required this.bands,
    required this.expandedOwner,
  });

  final List<Event> events;

  /// 合成 id → 收起中的色带（dayEventBuilder 据此画色带而不是记录块）
  final Map<String, FragmentBand> bands;

  /// 已展开成员 id → 色带 id（点块收起用）
  final Map<String, String> expandedOwner;
}

DayLayout layoutDay(List<Event> events, {required Set<String> expanded}) {
  final all = buildFragmentBands(events);
  if (all.isEmpty) {
    return DayLayout(
      events: events,
      bands: const <String, FragmentBand>{},
      expandedOwner: const <String, String>{},
    );
  }

  final collapsed = <FragmentBand>[];
  final bands = <String, FragmentBand>{};
  final expandedOwner = <String, String>{};
  for (final band in all) {
    if (expanded.contains(band.id)) {
      for (final e in band.events) {
        expandedOwner[e.id] = band.id;
      }
    } else {
      collapsed.add(band);
      bands[band.id] = band;
    }
  }
  if (collapsed.isEmpty) {
    return DayLayout(
      events: events,
      bands: bands,
      expandedOwner: expandedOwner,
    );
  }

  final hidden = <String>{
    for (final band in collapsed) ...band.events.map((e) => e.id),
  };
  return DayLayout(
    events: <Event>[
      ...events.where((e) => !hidden.contains(e.id)),
      ...collapsed.map((band) => band.toLayoutEvent()),
    ],
    bands: bands,
    expandedOwner: expandedOwner,
  );
}
