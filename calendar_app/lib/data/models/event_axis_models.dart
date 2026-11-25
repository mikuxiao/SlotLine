import 'dart:convert';

import '../../core/constants/app_constants.dart';

/// 主界面时间轴呈现模式：通过底部「更多」面板切换，三者共享同一套日程数据。
enum TimelineViewMode {
  timeline('timeline', '刻度时间轴', '24小时精确刻度与拖拽排程'),
  period('period', '时段', '上午 / 下午 / 晚上 横线速记'),
  chain('chain', '行为链', '触发点事件轴与模板库');

  const TimelineViewMode(this.storageKey, this.label, this.subtitle);

  final String storageKey;
  final String label;
  final String subtitle;

  static TimelineViewMode fromStorageKey(String? raw) => values.firstWhere(
    (m) => m.storageKey == raw,
    orElse: () => TimelineViewMode.timeline,
  );
}

/// 时段视图的三段划分：上午 / 下午 / 晚上。
enum DayPeriod {
  morning('morning', '上午', '06:00 – 12:00', 9, <int>[7, 9, 10]),
  afternoon('afternoon', '下午', '12:00 – 18:00', 14, <int>[13, 15, 16]),
  evening('evening', '晚上', '18:00 – 24:00', 20, <int>[19, 21, 22]);

  const DayPeriod(
    this.id,
    this.label,
    this.rangeLabel,
    this.defaultHour,
    this.quickHours,
  );

  final String id;
  final String label;
  final String rangeLabel;
  final int defaultHour;
  final List<int> quickHours;

  static DayPeriod fromTime(DateTime t) {
    if (t.hour < 12) return DayPeriod.morning;
    if (t.hour < 18) return DayPeriod.afternoon;
    return DayPeriod.evening;
  }
}

/// 行为链触发点节点：骨架按日存储，事件实体仍由 Drift `Events` 表管理。
class TriggerNode {
  const TriggerNode({
    required this.id,
    required this.title,
    this.collapsed = false,
    this.eventIds = const <String>[],
  });

  final String id;
  final String title;
  final bool collapsed;
  final List<String> eventIds;

  TriggerNode copyWith({
    String? id,
    String? title,
    bool? collapsed,
    List<String>? eventIds,
  }) => TriggerNode(
    id: id ?? this.id,
    title: title ?? this.title,
    collapsed: collapsed ?? this.collapsed,
    eventIds: eventIds ?? this.eventIds,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'title': title,
    'collapsed': collapsed,
    'eventIds': eventIds,
  };

  factory TriggerNode.fromJson(Map<String, Object?> json) {
    final rawIds = json['eventIds'];
    return TriggerNode(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      collapsed: (json['collapsed'] as bool?) ?? false,
      eventIds: rawIds is List
          ? rawIds.whereType<String>().toList(growable: false)
          : const <String>[],
    );
  }
}

/// 单日行为链骨架数据。
class ChainDayData {
  const ChainDayData({
    required this.dateKey,
    this.inheritedFromDateKey,
    this.nodes = const <TriggerNode>[],
  });

  final String dateKey;
  final String? inheritedFromDateKey;
  final List<TriggerNode> nodes;

  ChainDayData copyWith({
    String? dateKey,
    String? inheritedFromDateKey,
    bool clearInheritedFrom = false,
    List<TriggerNode>? nodes,
  }) => ChainDayData(
    dateKey: dateKey ?? this.dateKey,
    inheritedFromDateKey: clearInheritedFrom
        ? null
        : (inheritedFromDateKey ?? this.inheritedFromDateKey),
    nodes: nodes ?? this.nodes,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'dateKey': dateKey,
    'inheritedFromDateKey': inheritedFromDateKey,
    'nodes': nodes.map((n) => n.toJson()).toList(growable: false),
  };

  factory ChainDayData.fromJson(Map<String, Object?> json) {
    final rawNodes = json['nodes'];
    return ChainDayData(
      dateKey: (json['dateKey'] as String?) ?? '',
      inheritedFromDateKey: json['inheritedFromDateKey'] as String?,
      nodes: rawNodes is List
          ? rawNodes
                .whereType<Map>()
                .map((m) => TriggerNode.fromJson(m.cast<String, Object?>()))
                .toList(growable: false)
          : const <TriggerNode>[],
    );
  }
}

/// 行为链触发点模板。
class ChainTemplate {
  const ChainTemplate({
    required this.id,
    required this.name,
    this.builtin = false,
    this.triggers = const <String>[],
  });

  final String id;
  final String name;
  final bool builtin;
  final List<String> triggers;

  ChainTemplate copyWith({
    String? id,
    String? name,
    bool? builtin,
    List<String>? triggers,
  }) => ChainTemplate(
    id: id ?? this.id,
    name: name ?? this.name,
    builtin: builtin ?? this.builtin,
    triggers: triggers ?? this.triggers,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'builtin': builtin,
    'triggers': triggers,
  };

  factory ChainTemplate.fromJson(Map<String, Object?> json) {
    final rawTriggers = json['triggers'];
    return ChainTemplate(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      builtin: (json['builtin'] as bool?) ?? false,
      triggers: rawTriggers is List
          ? rawTriggers.whereType<String>().toList(growable: false)
          : const <String>[],
    );
  }
}

/// 事件轴扩展状态（完成态 + 无具体时刻标记 + 触发点骨架 + 模板库），存 SharedPreferences，零破坏既有 Drift 表结构。
class EventAxisState {
  const EventAxisState({
    this.doneEventIds = const <String>{},
    this.untimedEventIds = const <String>{},
    this.chainDays = const <String, ChainDayData>{},
    this.templates = const <ChainTemplate>[],
  });

  static const periodDurationOptions = <int>[15, 30, 45, 60, 90, 120];

  static const quickTriggers = <String>[
    '起床后',
    '吃完早饭',
    '到工位后',
    '午饭后',
    '回家后',
    '洗澡后',
    '睡前',
  ];

  static const builtinTemplates = <ChainTemplate>[
    ChainTemplate(
      id: 'tpl-work',
      name: '工作日标准流',
      builtin: true,
      triggers: <String>['起床后', '吃完早饭', '到工位后', '午饭后', '回家后', '睡前'],
    ),
    ChainTemplate(
      id: 'tpl-weekend',
      name: '周末松弛流',
      builtin: true,
      triggers: <String>['自然醒后', '早午餐后', '出门逛逛后', '晚饭后', '睡前'],
    ),
    ChainTemplate(
      id: 'tpl-create',
      name: '深度创作流',
      builtin: true,
      triggers: <String>['进入书房后', '上午深潜后', '午休恢复后', '复盘收尾后'],
    ),
  ];

  factory EventAxisState.initial() =>
      const EventAxisState(templates: builtinTemplates);

  final Set<String> doneEventIds;
  final Set<String> untimedEventIds;
  final Map<String, ChainDayData> chainDays;
  final List<ChainTemplate> templates;

  EventAxisState copyWith({
    Set<String>? doneEventIds,
    Set<String>? untimedEventIds,
    Map<String, ChainDayData>? chainDays,
    List<ChainTemplate>? templates,
  }) => EventAxisState(
    doneEventIds: doneEventIds ?? this.doneEventIds,
    untimedEventIds: untimedEventIds ?? this.untimedEventIds,
    chainDays: chainDays ?? this.chainDays,
    templates: templates ?? this.templates,
  );

  String toJsonString() => jsonEncode(<String, Object?>{
    'doneEventIds': doneEventIds.toList(growable: false),
    'untimedEventIds': untimedEventIds.toList(growable: false),
    'chainDays': chainDays.map((k, v) => MapEntry(k, v.toJson())),
    'templates': templates.map((t) => t.toJson()).toList(growable: false),
  });

  factory EventAxisState.fromJsonString(String? raw) {
    if (raw == null || raw.isEmpty) return EventAxisState.initial();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return EventAxisState.initial();
      final map = decoded.cast<String, Object?>();

      final rawDone = map['doneEventIds'];
      final done = rawDone is List
          ? rawDone.whereType<String>().toSet()
          : const <String>{};

      final rawUntimed = map['untimedEventIds'];
      final untimed = rawUntimed is List
          ? rawUntimed.whereType<String>().toSet()
          : const <String>{};

      final rawDays = map['chainDays'];
      final days = <String, ChainDayData>{};
      if (rawDays is Map) {
        for (final entry in rawDays.entries) {
          if (entry.key is String && entry.value is Map) {
            days[entry.key as String] = ChainDayData.fromJson(
              (entry.value as Map).cast<String, Object?>(),
            );
          }
        }
      }

      final rawTemplates = map['templates'];
      final templates = rawTemplates is List
          ? rawTemplates
                .whereType<Map>()
                .map((m) => ChainTemplate.fromJson(m.cast<String, Object?>()))
                .toList(growable: false)
          : builtinTemplates;

      return EventAxisState(
        doneEventIds: done,
        untimedEventIds: untimed,
        chainDays: days,
        templates: templates.isEmpty ? builtinTemplates : templates,
      );
    } catch (_) {
      return EventAxisState.initial();
    }
  }
}

/// 格式化 `YYYY-MM-DD` 日期键。
String formatAxisDateKey(DateTime day) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${day.year}-${two(day.month)}-${two(day.day)}';
}

/// 将 `YYYY-MM-DD` 转为简短中文日期（`M月D日`）。
String formatAxisDateLabel(String dateKey) {
  final parts = dateKey.split('-');
  if (parts.length != 3) return dateKey;
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (month == null || day == null) return dateKey;
  return '$month月$day日';
}

/// 约束新建事件落在同一日内，且满足最小时长校验（>= minEventMinutes）。
({DateTime start, DateTime end}) clampSameDayRange(
  DateTime day,
  int startHour,
  int startMinute,
  int durationMinutes,
) {
  final safeDuration = durationMinutes < AppConstants.minEventMinutes
      ? AppConstants.minEventMinutes
      : durationMinutes;
  final dayStart = DateTime(day.year, day.month, day.day);
  final maxStartMinute =
      AppConstants.minutesPerDay - 1 - AppConstants.minEventMinutes;
  final rawStartMin = (startHour * 60 + startMinute).clamp(0, maxStartMinute);
  final rawEndMin = (rawStartMin + safeDuration).clamp(
    rawStartMin + AppConstants.minEventMinutes,
    AppConstants.minutesPerDay - 1,
  );
  return (
    start: dayStart.add(Duration(minutes: rawStartMin)),
    end: dayStart.add(Duration(minutes: rawEndMin)),
  );
}
