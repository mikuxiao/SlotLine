import 'package:flutter/material.dart';
import 'package:infinite_calendar_view/infinite_calendar_view.dart' as icv;

import '../../../core/constants/app_constants.dart';
import '../../../core/utils/overlap_utils.dart';
import '../../../core/utils/time_utils.dart';
import '../../../data/models/event_model.dart';
import 'event_block.dart';

typedef LibEvent = icv.Event;
typedef LibOrganizedEvent = icv.OrganizedEvent;

/// 库的 Event ⇄ 我们的 Event（§五 与库之间只在这一处转换）
LibEvent toLibEvent(Event e) => LibEvent(
      startTime: e.startTime,
      endTime: e.endTime,
      title: e.title,
      color: Color(e.color),
      description: e.notes,
      data: e,
    );

List<LibEvent> toLibEvents(List<Event> events) =>
    events.map(toLibEvent).toList(growable: false);

Event? domainOf(LibEvent libEvent) {
  final data = libEvent.data;
  return data is Event ? data : null;
}

/// 并排布局：传递合并分组（§11.4）＋ 列数＝最大并发（上限 3，D11）。
/// OrganizedEvent 的 bottom/right 是「距远边的内缩量」，不是矩形（附录 A V9）。
class DayOverlapArranger extends icv.EventArranger {
  const DayOverlapArranger();

  @override
  List<LibOrganizedEvent> arrange({
    required List<LibEvent> events,
    required double height,
    required double width,
    required double heightPerMinute,
  }) {
    final domains = events.map(domainOf).whereType<Event>().toList();
    final groups = buildOverlapGroups(domains);
    if (groups.isEmpty) {
      return events
          .map((e) => _organize(e, height, width, heightPerMinute, 0, 1))
          .toList();
    }

    final placement = <String, _Placement>{};
    for (final group in groups) {
      for (final entry in group.columnOf.entries) {
        placement[entry.key] = _Placement(entry.value, group.columns);
      }
    }

    return events.map((lib) {
      final domain = domainOf(lib);
      final p = domain == null ? null : placement[domain.id];
      return _organize(lib, height, width, heightPerMinute,
          p?.column ?? 0, p?.columns ?? 1);
    }).toList();
  }

  LibOrganizedEvent _organize(LibEvent lib, double height, double width,
          double heightPerMinute, int column, int columns) =>
      LibOrganizedEvent(
        event: lib,
        startDuration: lib.startTime,
        endDuration: lib.endTime ?? lib.startTime,
        top: TimeUtils.minutesOfDay(lib.startTime) * heightPerMinute,
        bottom: height -
            TimeUtils.minutesOfDay(lib.endTime ?? lib.startTime)
                    .clamp(0, AppConstants.minutesPerDay) *
                heightPerMinute,
        left: width * column / columns,
        right: width - width * (column + 1) / columns,
      );
}

class _Placement {
  const _Placement(this.column, this.columns);

  final int column;
  final int columns;
}

/// 记录块层：把库的 Event 还原成我们的 Event 再渲染（T9／T57）。
/// 碎片色带（T54）在 M2 接进这一层。
Widget buildEventBlock(LibEvent libEvent, double height, double width,
    double heightPerMinute) {
  final event = domainOf(libEvent);
  if (event == null) return const SizedBox.shrink();
  return RepaintBoundary(
    child: EventBlock(
      event: event,
      // 块间距 2dp（§9.2）
      height: (height - AppConstants.blockGap).clamp(1.0, double.infinity),
      width: width,
      // 库把 onSlotTap 挂在整天的父层 GestureDetector 上（day_widget.dart），
      // 块上必须有个真实 onTap 才能赢下手势竞技场，否则点块＝点空档＝出创建界面。
      // 点块本身目前无事可做（详情／编辑到 M4）。
      onTap: () {},
    ),
  );
}
