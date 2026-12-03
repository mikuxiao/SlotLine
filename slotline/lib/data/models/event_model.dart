import 'package:uuid/uuid.dart';

import '../../core/constants/app_constants.dart';

/// 事件模型（§5.1，Demo 锁 11 字段不加列）。
/// 时间一律本地墙钟，业务层不出现 UTC。
class Event {
  Event({
    required this.id,
    required this.title,
    required this.startTime,
    required this.endTime,
    required this.color,
    this.location,
    this.notes,
    this.isAllDay = false,
    this.calendarId,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Event.create({
    required String title,
    required DateTime startTime,
    required DateTime endTime,
    int color = defaultColorArgb,
    String? location,
    String? notes,
  }) {
    final now = DateTime.now();
    return Event(
      id: const Uuid().v4(),
      title: title,
      startTime: startTime,
      endTime: endTime,
      color: color,
      location: location,
      notes: notes,
      createdAt: now,
      updatedAt: now,
    );
  }

  static const defaultColorArgb = 0xFF4A90D9;

  final String id;
  final String title;
  final DateTime startTime;
  final DateTime endTime;
  final int color;
  final String? location;
  final String? notes;
  final bool isAllDay;
  final String? calendarId;
  final DateTime createdAt;
  final DateTime updatedAt;

  Duration get duration => endTime.difference(startTime);

  Event copyWith({
    String? title,
    DateTime? startTime,
    DateTime? endTime,
    int? color,
    String? location,
    bool clearLocation = false,
    String? notes,
    bool clearNotes = false,
    bool? isAllDay,
    String? calendarId,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => Event(
    id: id,
    title: title ?? this.title,
    startTime: startTime ?? this.startTime,
    endTime: endTime ?? this.endTime,
    color: color ?? this.color,
    location: clearLocation ? null : (location ?? this.location),
    notes: clearNotes ? null : (notes ?? this.notes),
    isAllDay: isAllDay ?? this.isAllDay,
    calendarId: calendarId ?? this.calendarId,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? DateTime.now(),
  );

  @override
  bool operator ==(Object other) =>
      other is Event &&
      other.id == id &&
      other.title == title &&
      other.startTime == startTime &&
      other.endTime == endTime &&
      other.color == color &&
      other.location == location &&
      other.notes == notes &&
      other.isAllDay == isAllDay &&
      other.calendarId == calendarId;

  @override
  int get hashCode => Object.hash(
    id,
    title,
    startTime,
    endTime,
    color,
    location,
    notes,
    isAllDay,
    calendarId,
  );

  @override
  String toString() => 'Event($id, $title, $startTime→$endTime)';
}

/// 最小时长校验在 Repository 入口做（§5.5），模型只提供语义。
bool isValidEventRange(DateTime start, DateTime end) =>
    end.difference(start).inMinutes >= AppConstants.minEventMinutes;
