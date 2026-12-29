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

  /// 批量更新多条事件：单事务提交，仅触发 1 次流推送。
  Future<void> updateEvents(List<Event> events);

  Future<void> deleteEvent(String id);

  /// 批量删除多条事件：单事务提交，仅触发 1 次流推送。
  Future<void> deleteEvents(List<String> ids);

  /// 拖拽保存，单事务
  Future<void> reschedule(String id, DateTime start, DateTime end);

  /// 批量调整多条事件起止时间：单事务提交，仅触发 1 次流推送。
  Future<void> rescheduleBatch(
    Map<String, ({DateTime start, DateTime end})> updates,
  );

  /// 撤销＝再写一次库
  Future<void> restore(Event before);

  /// 读取库内全部事件（按 startTime 升序），供完整备份与外部格式导出使用。
  Future<List<Event>> getAllEvents();

  /// 单事务全量替换全部事件（备份完全覆盖恢复 / 回滚使用），返回写入条数。
  Future<int> replaceAllEvents(List<Event> events);

  /// 单事务增量合并事件：已存在同 ID 事件默认保留库版本并计入 skipped，返回导入/跳过统计。
  Future<({int imported, int skipped})> mergeEvents(
    List<Event> events, {
    bool overwriteExisting = false,
  });

  /// 单事务清空全部事件，返回删除条数。
  Future<int> deleteAllEvents();

  /// P0 导出
  Future<String> exportJson();
}
