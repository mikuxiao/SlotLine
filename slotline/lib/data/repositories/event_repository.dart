import '../models/event_model.dart';

/// 事件数据唯一入口（§5.5）。写操作在实现里包 transaction，读走 watch 推流。
abstract class EventRepository {
  /// 与当日有交集，按 startTime 升序
  Stream<List<Event>> watchEventsForDate(DateTime date);

  /// 日期区间内每天的事件条数（缺失的日不出现），供周条记录密度条（D36）
  Stream<Map<DateTime, int>> watchEventCountByDay(DateTime from, DateTime to);

  Future<List<Event>> getEventsForDate(DateTime date);

  Future<Event?> getById(String id);

  Future<void> createEvent(Event event);

  Future<void> updateEvent(Event event);

  Future<void> deleteEvent(String id);

  /// 拖拽保存，单事务
  Future<void> reschedule(String id, DateTime start, DateTime end);

  /// 撤销＝再写一次库
  Future<void> restore(Event before);

  /// P0 导出
  Future<String> exportJson();

  /// P1：importJson（id 冲突保留库版本并汇报跳过数）、deleteAll
}
