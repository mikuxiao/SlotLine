import 'package:calendar_view/calendar_view.dart' as cv;
import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/utils/overlap_utils.dart';
import '../../../core/utils/time_utils.dart';
import '../../../data/models/event_model.dart';
import 'event_block.dart';

typedef LibEvent = cv.CalendarEventData<Event>;
typedef LibOrganizedEvent = cv.OrganizedCalendarEventData<Event>;

/// 库的 CalendarEventData ⇄ 我们的 Event（§五 唯一转换入口）。
///
/// 库的 endDate 包含末日，而领域区间是 [start, end)。精确午夜终点在传输层
/// 退 1µs，既排除次日，又避免 00:00–24:00 被库归入全天栏。
/// 原始 Event 不变；排版从领域终点计算，不能因此丢掉最后一分钟。
LibEvent toLibEvent(Event e) {
  final end = e.endTime;
  final libEnd = end == TimeUtils.dayStartOf(end) && end.isAfter(e.startTime)
      ? end.subtract(const Duration(microseconds: 1))
      : end;
  return LibEvent(
    date: e.startTime,
    endDate: libEnd,
    startTime: e.startTime,
    endTime: libEnd,
    title: e.title,
    color: Color(e.color),
    description: e.notes,
    event: e,
  );
}

List<LibEvent> toLibEvents(List<Event> events) =>
    events.map(toLibEvent).toList(growable: false);

Event? domainOf(LibEvent libEvent) => libEvent.event;

/// 并排布局：传递合并分组（§11.4）＋ 列数＝最大并发（上限 3，D11）。
/// OrganizedCalendarEventData 的 bottom/right 是距远边的内缩量。
class DayOverlapArranger extends cv.EventArranger<Event> {
  const DayOverlapArranger();

  @override
  List<LibOrganizedEvent> arrange({
    required List<LibEvent> events,
    required double height,
    required double width,
    required double heightPerMinute,
    required int startHour,
    required DateTime calendarViewDate,
  }) {
    final day = TimeUtils.dayStartOf(calendarViewDate);
    final dayEnd = DateTime(day.year, day.month, day.day + 1);
    final viewStart = DateTime(day.year, day.month, day.day, startHour);
    final visible = <({LibEvent lib, Event clipped})>[];
    for (final lib in events) {
      final domain = domainOf(lib);
      if (domain == null) continue;
      final start = domain.startTime.isBefore(viewStart)
          ? viewStart
          : domain.startTime;
      final end = domain.endTime.isAfter(dayEnd) ? dayEnd : domain.endTime;
      if (!end.isAfter(start)) continue;
      visible.add((
        lib: lib,
        clipped: domain.copyWith(
          startTime: start,
          endTime: end,
          updatedAt: domain.updatedAt,
        ),
      ));
    }

    // 裁剪后的区间才参与并发计算；相同时段按 id 排序，输入顺序不影响列位。
    visible.sort((a, b) {
      final byStart = a.clipped.startTime.compareTo(b.clipped.startTime);
      if (byStart != 0) return byStart;
      final byEnd = a.clipped.endTime.compareTo(b.clipped.endTime);
      return byEnd != 0 ? byEnd : a.clipped.id.compareTo(b.clipped.id);
    });
    final groups = buildOverlapGroups(visible.map((e) => e.clipped).toList());
    final placement = <String, _Placement>{};
    for (final group in groups) {
      for (final entry in group.columnOf.entries) {
        // 超过三列的成员叠在末列，不让 right 变负、块溢出画布。
        placement[entry.key] = _Placement(
          entry.value.clamp(0, group.columns - 1),
          group.columns,
        );
      }
    }

    return visible
        .map((entry) {
          final event = entry.clipped;
          final p = placement[event.id]!;
          final startMinute =
              event.startTime.hour * 60 + event.startTime.minute;
          final endMinute = event.endTime == dayEnd
              ? AppConstants.minutesPerDay
              : event.endTime.hour * 60 + event.endTime.minute;
          final top = (startMinute - startHour * 60) * heightPerMinute;
          final endY = (endMinute - startHour * 60) * heightPerMinute;
          return LibOrganizedEvent(
            events: [entry.lib],
            calendarViewDate: calendarViewDate,
            startDuration: event.startTime,
            endDuration: event.endTime,
            top: top.clamp(0.0, height),
            bottom: (height - endY).clamp(0.0, height),
            left: width * p.column / p.columns,
            right: width - width * (p.column + 1) / p.columns,
          );
        })
        .toList(growable: false);
  }
}

class _Placement {
  const _Placement(this.column, this.columns);

  final int column;
  final int columns;
}

/// 记录块层：把库的 Event 还原成我们的 Event 再渲染（T9／T57）。
/// 碎片色带（T54）的收起态不经过这里，见 `layoutDay` 的合成事件。
Widget buildEventBlock(
  LibEvent libEvent,
  double height,
  double width,
  double heightPerMinute, {
  VoidCallback? onTap,
}) {
  final event = domainOf(libEvent);
  if (event == null) return const SizedBox.shrink();
  const hPad = AppConstants.blockHorizontalGap / 2;
  return RepaintBoundary(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: hPad),
      child: EventBlock(
        event: event,
        // 相邻块纵向间距 2dp，并排块横向间距 4dp
        height: (height - AppConstants.blockGap).clamp(1.0, double.infinity),
        width: (width - AppConstants.blockHorizontalGap).clamp(
          1.0,
          double.infinity,
        ),
        heightPerMinute: heightPerMinute,
        // 无回调的 TapGestureRecognizer 不竞逐手势，会穿透到空白创建。
        onTap: onTap ?? () {},
      ),
    ),
  );
}
