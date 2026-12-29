import '../../core/constants/app_version.dart';
import '../../core/utils/time_utils.dart';
import 'event_model.dart';

/// §5.4：时间一律无时区本地墙钟串，读回按设备本地时区解释。
class EventJsonCodec {
  const EventJsonCodec._();

  static const schemaVersion = 1;
  static const appVersion = AppVersion.versionName;

  static Map<String, Object> eventToJson(Event e) => <String, Object>{
    'id': e.id,
    'title': e.title,
    'start': TimeUtils.wallClockIso(e.startTime),
    'end': TimeUtils.wallClockIso(e.endTime),
    'color': '0x${e.color.toRadixString(16).padLeft(8, '0').toUpperCase()}',
    'allDay': e.isAllDay,
    'createdAt': TimeUtils.wallClockIso(e.createdAt),
    'updatedAt': TimeUtils.wallClockIso(e.updatedAt),
    // 空值字段直接省略不写 null
    if (e.location != null) 'location': e.location!,
    if (e.notes != null) 'notes': e.notes!,
  };

  static Event eventFromJson(Map<String, Object?> json) {
    int parseColor(Object? raw) {
      if (raw is int) return raw;
      if (raw is String) {
        return int.parse(raw.replaceFirst('0x', ''), radix: 16);
      }
      return Event.defaultColorArgb;
    }

    return Event(
      id: json['id']! as String,
      title: (json['title'] ?? '') as String,
      startTime: TimeUtils.parseWallClock(json['start']! as String),
      endTime: TimeUtils.parseWallClock(json['end']! as String),
      color: parseColor(json['color']),
      isAllDay: (json['allDay'] ?? false) as bool,
      location: json['location'] as String?,
      notes: json['notes'] as String?,
      createdAt: json['createdAt'] == null
          ? TimeUtils.parseWallClock(json['start']! as String)
          : TimeUtils.parseWallClock(json['createdAt']! as String),
      updatedAt: json['updatedAt'] == null
          ? TimeUtils.parseWallClock(json['start']! as String)
          : TimeUtils.parseWallClock(json['updatedAt']! as String),
    );
  }

  static String exportFileName(DateTime now) =>
      'slotline-export-${now.year}-${_two(now.month)}-${_two(now.day)}.json';

  static String _two(int v) => v.toString().padLeft(2, '0');
}
