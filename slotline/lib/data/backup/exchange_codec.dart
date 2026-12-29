import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/time_utils.dart';
import '../models/event_axis_models.dart';
import '../models/event_json.dart';
import '../models/event_model.dart';
import '../models/file_shelf_models.dart';
import '../models/item_meta_model.dart';
import '../models/settings_model.dart';

/// 外部格式编解码器支持的能力方向。
enum ExchangeCapability {
  importOnly('仅导入'),
  exportOnly('仅导出'),
  bidirectional('导入与导出');

  const ExchangeCapability(this.label);

  final String label;

  bool get canImport => this == importOnly || this == bidirectional;
  bool get canExport => this == exportOnly || this == bidirectional;
}

/// 供 `ExchangeCodec` 导出使用的只读数据快照（隔离底层存储实现，供第三方插件安全读取）。
@immutable
class ExchangeExportSnapshot {
  const ExchangeExportSnapshot({
    required this.events,
    required this.axisState,
    required this.fileShelf,
    required this.itemMeta,
    required this.settings,
    required this.exportedAt,
  });

  final List<Event> events;
  final EventAxisState axisState;
  final FileShelfState fileShelf;
  final ItemMetaState itemMeta;
  final AppSettings settings;
  final DateTime exportedAt;
}

/// 外部格式导出产出。
@immutable
class ExchangeExportOutput {
  const ExchangeExportOutput({
    required this.bytes,
    required this.suggestedFileName,
    required this.mimeType,
    required this.itemCount,
    this.textPreview,
  });

  final Uint8List bytes;
  final String suggestedFileName;
  final String mimeType;
  final int itemCount;
  final String? textPreview;
}

/// 外部格式解析后的待导入草稿（由核心仓储统一校验与落库，插件不直接写数据库）。
@immutable
class ExchangeImportDraft {
  const ExchangeImportDraft({
    this.events = const <Event>[],
    this.doneEventIds = const <String>{},
    this.explicitTimedEventIds = const <String>{},
    this.itemMetaByRef = const <String, ItemMeta>{},
    this.shelfFolders = const <ShelfFolder>[],
    this.shelfTodos = const <ShelfTodo>[],
    this.importedSettings,
    this.warnings = const <String>[],
  });

  final List<Event> events;
  final Set<String> doneEventIds;
  final Set<String> explicitTimedEventIds;
  final Map<String, ItemMeta> itemMetaByRef;
  final List<ShelfFolder> shelfFolders;
  final List<ShelfTodo> shelfTodos;
  final AppSettings? importedSettings;
  final List<String> warnings;

  int get totalItems => events.length + shelfTodos.length;
}

/// 外部格式导入前预览摘要。
@immutable
class ExchangeImportPreview {
  const ExchangeImportPreview({
    required this.codecId,
    required this.codecName,
    required this.draft,
    required this.newEventCount,
    required this.conflictingEventCount,
    required this.newShelfTodoCount,
  });

  final String codecId;
  final String codecName;
  final ExchangeImportDraft draft;
  final int newEventCount;
  final int conflictingEventCount;
  final int newShelfTodoCount;
}

/// 外部格式导入导出扩展契约（ExchangeCodec，§4.2）：
/// - 内置 iCalendar (`.ics`) 与开放 JSON (v2) 实现此接口；
/// - 插件市场安装的外部格式插件（如 Markdown / Obsidian / CSV / 第三方日历迁移器）注册后自动出现在「数据管理 → 其他导入导出」。
abstract class ExchangeCodec {
  String get codecId;

  String get displayName;

  String get subtitle;

  List<String> get fileExtensions;

  List<String> get mimeTypes;

  ExchangeCapability get capability;

  bool get isBuiltin => false;

  /// 探测字节流或文件名是否属于本编解码器支持的格式。
  bool probe(Uint8List bytes, {String? fileName});

  /// 从核心只读快照导出目标格式。
  Future<ExchangeExportOutput> exportSnapshot(ExchangeExportSnapshot snapshot);

  /// 将外部字节流解析为待校验导入草稿。
  Future<ExchangeImportDraft> parseImport(Uint8List bytes);
}

/// 外部格式编解码器注册表（内置 + 第三方插件市场扩展）。
class ExchangeCodecRegistry {
  final Map<String, ExchangeCodec> _codecs = <String, ExchangeCodec>{};

  void register(ExchangeCodec codec) {
    _codecs[codec.codecId] = codec;
  }

  void unregister(String codecId) => _codecs.remove(codecId);

  List<ExchangeCodec> get all => List<ExchangeCodec>.unmodifiable(_codecs.values);

  List<ExchangeCodec> get builtinCodecs =>
      _codecs.values.where((c) => c.isBuiltin).toList(growable: false);

  List<ExchangeCodec> get pluginCodecs =>
      _codecs.values.where((c) => !c.isBuiltin).toList(growable: false);

  ExchangeCodec? find(String codecId) => _codecs[codecId];

  ExchangeCodec? detect(Uint8List bytes, {String? fileName}) {
    for (final codec in _codecs.values) {
      if (codec.capability.canImport && codec.probe(bytes, fileName: fileName)) {
        return codec;
      }
    }
    return null;
  }
}

/// 内置标准日历编解码器：RFC 5545 iCalendar (`.ics`) + `X-SLOTLINE-*` 扩展属性无损保留。
class IcsExchangeCodec extends ExchangeCodec {
  static const Uuid _uuid = Uuid();

  @override
  String get codecId => 'builtin.icalendar';

  @override
  String get displayName => '标准日历（.ics）';

  @override
  String get subtitle => '兼容苹果/谷歌日历、Outlook、滴答清单等 RFC 5545 工具';

  @override
  List<String> get fileExtensions => const <String>['.ics'];

  @override
  List<String> get mimeTypes => const <String>['text/calendar', 'text/plain'];

  @override
  ExchangeCapability get capability => ExchangeCapability.bidirectional;

  @override
  bool get isBuiltin => true;

  @override
  bool probe(Uint8List bytes, {String? fileName}) {
    if (fileName != null && fileName.toLowerCase().endsWith('.ics')) {
      return true;
    }
    final head = utf8.decode(
      bytes.length > 512 ? bytes.sublist(0, 512) : bytes,
      allowMalformed: true,
    );
    return head.contains('BEGIN:VCALENDAR');
  }

  @override
  Future<ExchangeExportOutput> exportSnapshot(
    ExchangeExportSnapshot snapshot,
  ) async {
    final buf = StringBuffer()
      ..write('BEGIN:VCALENDAR\r\n')
      ..write('VERSION:2.0\r\n')
      ..write('PRODID:-//SlotLine//Calendar ${EventJsonCodec.appVersion}//ZH\r\n')
      ..write('CALSCALE:GREGORIAN\r\n')
      ..write('X-WR-CALNAME:轻刻日程\r\n');

    final dtStamp = _formatUtcDateTime(snapshot.exportedAt.toUtc());
    final sorted = List<Event>.from(snapshot.events)
      ..sort((a, b) => a.startTime.compareTo(b.startTime));

    for (final event in sorted) {
      final isDone = snapshot.axisState.doneEventIds.contains(event.id);
      final hasExplicitTime = snapshot.axisState.explicitTimedEventIds.contains(
        event.id,
      );
      final meta = snapshot.itemMeta.metaFor(ItemRef.forEvent(event.id));

      buf.write('BEGIN:VEVENT\r\n');
      _writeFolded(buf, 'UID:${_escapeText(event.id)}');
      _writeFolded(buf, 'DTSTAMP:$dtStamp');
      if (event.isAllDay) {
        final startDate = TimeUtils.dayStartOf(event.startTime);
        final endDate = TimeUtils.dayStartOf(event.endTime);
        final exclusiveEnd = endDate.isAfter(startDate)
            ? endDate
            : startDate.add(const Duration(days: 1));
        _writeFolded(buf, 'DTSTART;VALUE=DATE:${_formatDate(startDate)}');
        _writeFolded(buf, 'DTEND;VALUE=DATE:${_formatDate(exclusiveEnd)}');
      } else {
        _writeFolded(buf, 'DTSTART:${_formatLocalDateTime(event.startTime)}');
        _writeFolded(buf, 'DTEND:${_formatLocalDateTime(event.endTime)}');
      }
      _writeFolded(buf, 'SUMMARY:${_escapeText(event.title)}');
      if (event.location != null && event.location!.trim().isNotEmpty) {
        _writeFolded(buf, 'LOCATION:${_escapeText(event.location!.trim())}');
      }
      if (event.notes != null && event.notes!.trim().isNotEmpty) {
        _writeFolded(buf, 'DESCRIPTION:${_escapeText(event.notes!.trim())}');
      }
      if (meta.tags.isNotEmpty) {
        _writeFolded(
          buf,
          'CATEGORIES:${meta.tags.map(_escapeText).join(',')}',
        );
      }
      if (meta.priority == ItemPriority.high) {
        _writeFolded(buf, 'PRIORITY:1');
      } else if (meta.priority == ItemPriority.medium) {
        _writeFolded(buf, 'PRIORITY:5');
      }
      final rrule = _repeatToRrule(meta.repeatRule);
      if (rrule != null) {
        _writeFolded(buf, 'RRULE:$rrule');
      }
      if (isDone) {
        _writeFolded(buf, 'STATUS:COMPLETED');
      }
      _writeFolded(
        buf,
        'X-SLOTLINE-COLOR:0x${event.color.toRadixString(16).padLeft(8, '0').toUpperCase()}',
      );
      if (isDone) {
        _writeFolded(buf, 'X-SLOTLINE-DONE:1');
      }
      if (hasExplicitTime) {
        _writeFolded(buf, 'X-SLOTLINE-EXPLICIT-TIME:1');
      }
      final alarmTrigger = _reminderToTrigger(meta.reminder);
      if (alarmTrigger != null) {
        buf.write('BEGIN:VALARM\r\n');
        buf.write('ACTION:DISPLAY\r\n');
        _writeFolded(buf, 'TRIGGER:$alarmTrigger');
        _writeFolded(buf, 'DESCRIPTION:${_escapeText(event.title)}');
        buf.write('END:VALARM\r\n');
      }
      buf.write('END:VEVENT\r\n');
    }

    buf.write('END:VCALENDAR\r\n');
    final text = buf.toString();
    final t = snapshot.exportedAt;
    final name =
        'slotline-${t.year}-${TimeUtils.twoDigit(t.month)}-${TimeUtils.twoDigit(t.day)}.ics';
    return ExchangeExportOutput(
      bytes: Uint8List.fromList(utf8.encode(text)),
      suggestedFileName: name,
      mimeType: 'text/calendar',
      itemCount: sorted.length,
      textPreview: text,
    );
  }

  @override
  Future<ExchangeImportDraft> parseImport(Uint8List bytes) async {
    final content = utf8.decode(bytes, allowMalformed: true);
    final rawLines = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    // RFC 5545 折行展开：以空格或制表符开头的行拼接到上一行末尾
    final lines = <String>[];
    for (final line in rawLines) {
      if (line.isEmpty) continue;
      if ((line.startsWith(' ') || line.startsWith('\t')) && lines.isNotEmpty) {
        lines[lines.length - 1] = '${lines.last}${line.substring(1)}';
      } else {
        lines.add(line);
      }
    }

    final events = <Event>[];
    final doneIds = <String>{};
    final explicitIds = <String>{};
    final metaByRef = <String, ItemMeta>{};
    final warnings = <String>[];

    var inEvent = false;
    var inAlarm = false;
    var props = <String, ({String params, String value})>{};
    String? alarmTrigger;

    void flushEvent() {
      final dtStartProp = props['DTSTART'];
      if (dtStartProp == null) {
        warnings.add('跳过 1 条缺少开始时间（DTSTART）的日历项');
        return;
      }
      final parsedStart = _parseIcsDate(dtStartProp.value, dtStartProp.params);
      if (parsedStart == null) {
        warnings.add('跳过 1 条时间格式无法识别的日历项：${dtStartProp.value}');
        return;
      }
      final start = parsedStart.dateTime;
      final isAllDay = parsedStart.isDateOnly;

      DateTime end;
      final dtEndProp = props['DTEND'];
      final durProp = props['DURATION'];
      if (dtEndProp != null) {
        final parsedEnd = _parseIcsDate(dtEndProp.value, dtEndProp.params);
        if (parsedEnd != null && parsedEnd.dateTime.isAfter(start)) {
          end = parsedEnd.dateTime;
        } else {
          end = start.add(
            isAllDay ? const Duration(hours: 23, minutes: 55) : const Duration(hours: 1),
          );
        }
      } else if (durProp != null) {
        final dur = _parseIcsDuration(durProp.value);
        end = start.add(
          dur != null && dur.inMinutes >= 5 ? dur : const Duration(hours: 1),
        );
      } else {
        end = start.add(
          isAllDay ? const Duration(hours: 23, minutes: 55) : const Duration(hours: 1),
        );
      }
      if (end.difference(start).inMinutes < 5) {
        end = start.add(const Duration(minutes: 15));
      }

      final rawUid = props['UID']?.value.trim() ?? '';
      final id = rawUid.isNotEmpty ? _unescapeText(rawUid) : _uuid.v4();
      final title = _unescapeText(props['SUMMARY']?.value ?? '').trim();
      final location = _unescapeText(props['LOCATION']?.value ?? '').trim();
      final notes = _unescapeText(props['DESCRIPTION']?.value ?? '').trim();
      final colorRaw = props['X-SLOTLINE-COLOR']?.value.trim();
      final color = colorRaw != null
          ? (int.tryParse(colorRaw.replaceFirst('0x', ''), radix: 16) ??
                Event.defaultColorArgb)
          : Event.defaultColorArgb;
      final now = DateTime.now();

      events.add(
        Event(
          id: id,
          title: title.isEmpty ? '导入日程' : title,
          startTime: start,
          endTime: end,
          color: color,
          location: location.isEmpty ? null : location,
          notes: notes.isEmpty ? null : notes,
          isAllDay: isAllDay,
          createdAt: now,
          updatedAt: now,
        ),
      );

      final isDone =
          props['X-SLOTLINE-DONE']?.value.trim() == '1' ||
          props['STATUS']?.value.trim().toUpperCase() == 'COMPLETED';
      if (isDone) doneIds.add(id);

      final explicitRaw = props['X-SLOTLINE-EXPLICIT-TIME']?.value.trim();
      if (explicitRaw == '1' || (!isAllDay && explicitRaw == null)) {
        explicitIds.add(id);
      }

      // 解析元数据（标签、优先级、重复、提醒）
      final rawCats = props['CATEGORIES']?.value ?? '';
      final tags = rawCats
          .split(',')
          .map((t) => _unescapeText(t).trim())
          .where((t) => t.isNotEmpty)
          .toList(growable: false);
      final priorityNum = int.tryParse(props['PRIORITY']?.value.trim() ?? '');
      final priority = priorityNum == null || priorityNum == 0
          ? ItemPriority.none
          : (priorityNum <= 3 ? ItemPriority.high : ItemPriority.medium);
      final repeat = _rruleToRepeat(props['RRULE']?.value);
      final reminder = _triggerToReminder(alarmTrigger);

      final meta = ItemMeta(
        priority: priority,
        repeatRule: repeat,
        reminder: reminder,
        tags: tags,
      );
      if (!meta.isEmpty) {
        metaByRef[ItemRef.forEvent(id)] = meta;
      }
    }

    for (final line in lines) {
      final upper = line.toUpperCase();
      if (upper == 'BEGIN:VEVENT') {
        inEvent = true;
        inAlarm = false;
        props = <String, ({String params, String value})>{};
        alarmTrigger = null;
        continue;
      }
      if (upper == 'END:VEVENT') {
        if (inEvent) flushEvent();
        inEvent = false;
        inAlarm = false;
        continue;
      }
      if (!inEvent) continue;
      if (upper == 'BEGIN:VALARM') {
        inAlarm = true;
        continue;
      }
      if (upper == 'END:VALARM') {
        inAlarm = false;
        continue;
      }
      final colonIdx = line.indexOf(':');
      if (colonIdx <= 0) continue;
      final head = line.substring(0, colonIdx);
      final value = line.substring(colonIdx + 1);
      final semiIdx = head.indexOf(';');
      final name = (semiIdx >= 0 ? head.substring(0, semiIdx) : head)
          .trim()
          .toUpperCase();
      final params = semiIdx >= 0 ? head.substring(semiIdx + 1).toUpperCase() : '';
      if (inAlarm) {
        if (name == 'TRIGGER') alarmTrigger ??= value.trim();
      } else {
        props[name] = (params: params, value: value);
      }
    }

    return ExchangeImportDraft(
      events: events,
      doneEventIds: doneIds,
      explicitTimedEventIds: explicitIds,
      itemMetaByRef: metaByRef,
      warnings: warnings,
    );
  }

  static void _writeFolded(StringBuffer buf, String line) {
    final bytes = utf8.encode(line);
    if (bytes.length <= 75) {
      buf
        ..write(line)
        ..write('\r\n');
      return;
    }
    var current = StringBuffer();
    var currentBytes = 0;
    var firstLine = true;
    for (final rune in line.runes) {
      final ch = String.fromCharCode(rune);
      final chBytes = utf8.encode(ch).length;
      final limit = firstLine ? 75 : 74;
      if (currentBytes + chBytes > limit && currentBytes > 0) {
        buf
          ..write(current)
          ..write('\r\n ');
        current = StringBuffer();
        currentBytes = 0;
        firstLine = false;
      }
      current.write(ch);
      currentBytes += chBytes;
    }
    buf
      ..write(current)
      ..write('\r\n');
  }

  static String _escapeText(String raw) => raw
      .replaceAll('\\', '\\\\')
      .replaceAll('\r\n', r'\n')
      .replaceAll('\n', r'\n')
      .replaceAll(';', r'\;')
      .replaceAll(',', r'\,');

  static String _unescapeText(String raw) => raw
      .replaceAll(r'\n', '\n')
      .replaceAll(r'\N', '\n')
      .replaceAll(r'\,', ',')
      .replaceAll(r'\;', ';')
      .replaceAll(r'\\', '\\');

  static String _formatDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}${TimeUtils.twoDigit(d.month)}${TimeUtils.twoDigit(d.day)}';

  static String _formatLocalDateTime(DateTime d) =>
      '${_formatDate(d)}T${TimeUtils.twoDigit(d.hour)}${TimeUtils.twoDigit(d.minute)}${TimeUtils.twoDigit(d.second)}';

  static String _formatUtcDateTime(DateTime d) => '${_formatLocalDateTime(d)}Z';

  static ({DateTime dateTime, bool isDateOnly})? _parseIcsDate(
    String raw,
    String params,
  ) {
    final v = raw.trim();
    if (params.contains('VALUE=DATE') || RegExp(r'^\d{8}$').hasMatch(v)) {
      if (v.length < 8) return null;
      final y = int.tryParse(v.substring(0, 4));
      final m = int.tryParse(v.substring(4, 6));
      final d = int.tryParse(v.substring(6, 8));
      if (y == null || m == null || d == null) return null;
      return (dateTime: DateTime(y, m, d), isDateOnly: true);
    }
    final match = RegExp(
      r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(Z?)$',
    ).firstMatch(v);
    if (match == null) return null;
    final y = int.parse(match.group(1)!);
    final mo = int.parse(match.group(2)!);
    final da = int.parse(match.group(3)!);
    final h = int.parse(match.group(4)!);
    final mi = int.parse(match.group(5)!);
    final s = int.parse(match.group(6)!);
    final isUtc = match.group(7) == 'Z';
    final dt = isUtc
        ? DateTime.utc(y, mo, da, h, mi, s).toLocal()
        : DateTime(y, mo, da, h, mi, s);
    return (dateTime: dt, isDateOnly: false);
  }

  static Duration? _parseIcsDuration(String raw) {
    final match = RegExp(
      r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$',
    ).firstMatch(raw.trim().toUpperCase());
    if (match == null) return null;
    final days = int.tryParse(match.group(1) ?? '') ?? 0;
    final hours = int.tryParse(match.group(2) ?? '') ?? 0;
    final mins = int.tryParse(match.group(3) ?? '') ?? 0;
    final secs = int.tryParse(match.group(4) ?? '') ?? 0;
    return Duration(days: days, hours: hours, minutes: mins, seconds: secs);
  }

  static String? _repeatToRrule(RepeatRule rule) => switch (rule) {
    RepeatRule.none => null,
    RepeatRule.daily => 'FREQ=DAILY',
    RepeatRule.weekdays => 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
    RepeatRule.weekly => 'FREQ=WEEKLY',
    RepeatRule.monthly => 'FREQ=MONTHLY',
    RepeatRule.yearly => 'FREQ=YEARLY',
  };

  static RepeatRule _rruleToRepeat(String? raw) {
    if (raw == null || raw.isEmpty) return RepeatRule.none;
    final upper = raw.toUpperCase();
    if (upper.contains('BYDAY=MO,TU,WE,TH,FR')) return RepeatRule.weekdays;
    if (upper.contains('FREQ=DAILY')) return RepeatRule.daily;
    if (upper.contains('FREQ=WEEKLY')) return RepeatRule.weekly;
    if (upper.contains('FREQ=MONTHLY')) return RepeatRule.monthly;
    if (upper.contains('FREQ=YEARLY')) return RepeatRule.yearly;
    return RepeatRule.none;
  }

  static String? _reminderToTrigger(ReminderOption option) => switch (option) {
    ReminderOption.none => null,
    ReminderOption.atTime => 'PT0S',
    ReminderOption.before5m => '-PT5M',
    ReminderOption.before15m => '-PT15M',
    ReminderOption.before30m => '-PT30M',
    ReminderOption.before1h => '-PT1H',
    ReminderOption.before1d => '-P1D',
  };

  static ReminderOption _triggerToReminder(String? raw) {
    if (raw == null || raw.isEmpty) return ReminderOption.none;
    final upper = raw.toUpperCase().trim();
    if (upper == 'PT0S' || upper == '-PT0S' || upper == 'PT0M') {
      return ReminderOption.atTime;
    }
    if (upper.contains('5M')) return ReminderOption.before5m;
    if (upper.contains('15M')) return ReminderOption.before15m;
    if (upper.contains('30M')) return ReminderOption.before30m;
    if (upper.contains('1H')) return ReminderOption.before1h;
    if (upper.contains('1D')) return ReminderOption.before1d;
    return ReminderOption.none;
  }
}

/// 内置开放 JSON v2 编解码器（面向脚本、自动化工具与跨版本兼容，向后兼容旧版 JSON v1 导入）。
class OpenJsonV2ExchangeCodec extends ExchangeCodec {
  @override
  String get codecId => 'builtin.open_json_v2';

  @override
  String get displayName => '开放 JSON（v2）';

  @override
  String get subtitle => '人类可读结构化 JSON，含全部日程、文件栏与设置（兼容 v1 导入）';

  @override
  List<String> get fileExtensions => const <String>['.json'];

  @override
  List<String> get mimeTypes => const <String>[
    'application/json',
    'text/plain',
  ];

  @override
  ExchangeCapability get capability => ExchangeCapability.bidirectional;

  @override
  bool get isBuiltin => true;

  @override
  bool probe(Uint8List bytes, {String? fileName}) {
    if (fileName != null && fileName.toLowerCase().endsWith('.json')) {
      return true;
    }
    final head = utf8
        .decode(bytes.length > 256 ? bytes.sublist(0, 256) : bytes, allowMalformed: true)
        .trimLeft();
    return head.startsWith('{');
  }

  @override
  Future<ExchangeExportOutput> exportSnapshot(
    ExchangeExportSnapshot snapshot,
  ) async {
    final sorted = List<Event>.from(snapshot.events)
      ..sort((a, b) => a.startTime.compareTo(b.startTime));
    final payload = <String, Object?>{
      'format': 'slotline-open-json',
      'schemaVersion': 2,
      'appVersion': EventJsonCodec.appVersion,
      'exportedAt': TimeUtils.wallClockIso(snapshot.exportedAt),
      'timeZone': snapshot.exportedAt.timeZoneName,
      'settings': snapshot.settings.toJsonMap(),
      'events': sorted
          .map((e) {
            final meta = snapshot.itemMeta.metaFor(ItemRef.forEvent(e.id));
            return <String, Object?>{
              ...EventJsonCodec.eventToJson(e),
              'done': snapshot.axisState.doneEventIds.contains(e.id),
              'hasExplicitTime': snapshot.axisState.explicitTimedEventIds
                  .contains(e.id),
              if (!meta.isEmpty) 'meta': meta.toJson(),
            };
          })
          .toList(growable: false),
      'fileShelf': <String, Object?>{
        'folders': snapshot.fileShelf.folders
            .map((f) => f.toJson())
            .toList(growable: false),
        'todos': snapshot.fileShelf.todos
            .map((t) => t.toJson())
            .toList(growable: false),
      },
    };
    final text = const JsonEncoder.withIndent('  ').convert(payload);
    final t = snapshot.exportedAt;
    final name =
        'slotline-open-${t.year}-${TimeUtils.twoDigit(t.month)}-${TimeUtils.twoDigit(t.day)}.json';
    return ExchangeExportOutput(
      bytes: Uint8List.fromList(utf8.encode(text)),
      suggestedFileName: name,
      mimeType: 'application/json',
      itemCount: sorted.length + snapshot.fileShelf.todos.length,
      textPreview: text,
    );
  }

  @override
  Future<ExchangeImportDraft> parseImport(Uint8List bytes) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } catch (e) {
      throw FormatException('JSON 解析失败：$e');
    }
    if (decoded is! Map) {
      throw const FormatException('JSON 根节点必须是对象');
    }
    final root = decoded.cast<String, Object?>();
    final events = <Event>[];
    final doneIds = <String>{};
    final explicitIds = <String>{};
    final metaByRef = <String, ItemMeta>{};
    final warnings = <String>[];

    final rawEvents = root['events'];
    if (rawEvents is List) {
      for (final raw in rawEvents) {
        if (raw is! Map) continue;
        try {
          final map = raw.cast<String, Object?>();
          final event = EventJsonCodec.eventFromJson(map);
          events.add(event);
          if (map['done'] == true) doneIds.add(event.id);
          if (map['hasExplicitTime'] == true) explicitIds.add(event.id);
          final metaRaw = map['meta'];
          if (metaRaw is Map) {
            final parsedMeta = ItemMeta.fromJson(
              metaRaw.cast<String, Object?>(),
            );
            if (!parsedMeta.isEmpty) {
              metaByRef[ItemRef.forEvent(event.id)] = parsedMeta;
            }
          }
        } catch (e) {
          warnings.add('跳过 1 条无效日程记录：$e');
        }
      }
    }

    var folders = const <ShelfFolder>[];
    var todos = const <ShelfTodo>[];
    final shelfRaw = root['fileShelf'];
    if (shelfRaw is Map) {
      final shelf = FileShelfState.fromJsonString(jsonEncode(shelfRaw));
      folders = shelf.folders;
      todos = shelf.todos;
    }

    AppSettings? settings;
    final settingsRaw = root['settings'];
    if (settingsRaw is Map) {
      settings = AppSettings.fromJsonMap(settingsRaw.cast<String, Object?>());
    }

    return ExchangeImportDraft(
      events: events,
      doneEventIds: doneIds,
      explicitTimedEventIds: explicitIds,
      itemMetaByRef: metaByRef,
      shelfFolders: folders,
      shelfTodos: todos,
      importedSettings: settings,
      warnings: warnings,
    );
  }
}
