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

/// 动态可编辑的时段节点模型（默认包含 上午 / 下午 / 晚上，支持右滑面板增删改、排序、归档与上色）。
class PeriodSlot {
  const PeriodSlot({
    required this.id,
    required this.label,
    required this.startMinutes,
    required this.endMinutes,
    required this.colorArgb,
    this.iconIndex = 0,
    this.archived = false,
  });

  final String id;
  final String label;
  final int startMinutes;
  final int endMinutes;
  final int colorArgb;
  final int iconIndex;
  final bool archived;

  static String formatMinutes(int minutes) {
    final safe = minutes.clamp(0, AppConstants.minutesPerDay);
    if (safe == AppConstants.minutesPerDay) return '24:00';
    final h = (safe ~/ 60).toString().padLeft(2, '0');
    final m = (safe % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  String get rangeLabel =>
      '${formatMinutes(startMinutes)} – ${formatMinutes(endMinutes)}';

  int get defaultHour =>
      ((startMinutes + endMinutes) ~/ 120).clamp(0, 23);

  PeriodSlot copyWith({
    String? id,
    String? label,
    int? startMinutes,
    int? endMinutes,
    int? colorArgb,
    int? iconIndex,
    bool? archived,
  }) => PeriodSlot(
    id: id ?? this.id,
    label: label ?? this.label,
    startMinutes: startMinutes ?? this.startMinutes,
    endMinutes: endMinutes ?? this.endMinutes,
    colorArgb: colorArgb ?? this.colorArgb,
    iconIndex: iconIndex ?? this.iconIndex,
    archived: archived ?? this.archived,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'label': label,
    'startMinutes': startMinutes,
    'endMinutes': endMinutes,
    'colorArgb': colorArgb,
    'iconIndex': iconIndex,
    'archived': archived,
  };

  factory PeriodSlot.fromJson(Map<String, Object?> json) {
    final rawStart = ((json['startMinutes'] as num?)?.toInt() ?? 360)
        .clamp(0, AppConstants.minutesPerDay - 30);
    final rawEnd = ((json['endMinutes'] as num?)?.toInt() ?? 720)
        .clamp(rawStart + 30, AppConstants.minutesPerDay);
    return PeriodSlot(
      id: (json['id'] as String?) ?? '',
      label: (json['label'] as String?) ?? '',
      startMinutes: rawStart,
      endMinutes: rawEnd,
      colorArgb: (json['colorArgb'] as num?)?.toInt() ?? 0xFF4A90D9,
      iconIndex: (json['iconIndex'] as num?)?.toInt() ?? 0,
      archived: (json['archived'] as bool?) ?? false,
    );
  }
}

/// 节点分类模型（保留兼容旧数据字段）。
class NodeCategory {
  const NodeCategory({
    required this.id,
    required this.name,
    required this.colorArgb,
    this.iconIndex = 0,
  });

  static const uncategorizedId = '__uncategorized__';

  final String id;
  final String name;
  final int colorArgb;
  final int iconIndex;

  NodeCategory copyWith({
    String? id,
    String? name,
    int? colorArgb,
    int? iconIndex,
  }) => NodeCategory(
    id: id ?? this.id,
    name: name ?? this.name,
    colorArgb: colorArgb ?? this.colorArgb,
    iconIndex: iconIndex ?? this.iconIndex,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'colorArgb': colorArgb,
    'iconIndex': iconIndex,
  };

  factory NodeCategory.fromJson(Map<String, Object?> json) => NodeCategory(
    id: (json['id'] as String?) ?? '',
    name: (json['name'] as String?) ?? '',
    colorArgb: (json['colorArgb'] as num?)?.toInt() ?? 0xFF4A90D9,
    iconIndex: (json['iconIndex'] as num?)?.toInt() ?? 0,
  );
}

/// 行为链触发点节点：骨架按日存储，事件实体仍由 Drift `Events` 表管理。
class TriggerNode {
  const TriggerNode({
    required this.id,
    required this.title,
    this.collapsed = false,
    this.colorArgb,
    this.archived = false,
    this.eventIds = const <String>[],
  });

  final String id;
  final String title;
  final bool collapsed;
  final int? colorArgb;
  final bool archived;
  final List<String> eventIds;

  TriggerNode copyWith({
    String? id,
    String? title,
    bool? collapsed,
    int? colorArgb,
    bool? archived,
    List<String>? eventIds,
  }) => TriggerNode(
    id: id ?? this.id,
    title: title ?? this.title,
    collapsed: collapsed ?? this.collapsed,
    colorArgb: colorArgb ?? this.colorArgb,
    archived: archived ?? this.archived,
    eventIds: eventIds ?? this.eventIds,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'title': title,
    'collapsed': collapsed,
    if (colorArgb != null) 'colorArgb': colorArgb,
    'archived': archived,
    'eventIds': eventIds,
  };

  factory TriggerNode.fromJson(Map<String, Object?> json) {
    final rawIds = json['eventIds'];
    return TriggerNode(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      collapsed: (json['collapsed'] as bool?) ?? false,
      colorArgb: (json['colorArgb'] as num?)?.toInt(),
      archived: (json['archived'] as bool?) ?? false,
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

  List<TriggerNode> get activeNodes =>
      nodes.where((n) => !n.archived).toList(growable: false);

  List<TriggerNode> get archivedNodes =>
      nodes.where((n) => n.archived).toList(growable: false);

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

/// 事件轴扩展状态（完成态 + 显式时刻/时长白名单 + 动态时段 + 节点分类 + 触发点骨架 + 模板库），
/// 存 SharedPreferences，零破坏既有 Drift 表结构。
class EventAxisState {
  const EventAxisState({
    this.doneEventIds = const <String>{},
    this.explicitTimedEventIds = const <String>{},
    this.explicitDurationMinutes = const <String, int>{},
    this.periodSlots = defaultPeriodSlots,
    this.nodeCategories = const <NodeCategory>[],
    this.eventCategoryIds = const <String, String>{},
    this.chainDays = const <String, ChainDayData>{},
    this.templates = const <ChainTemplate>[],
  });

  static const durationStepDeltas = <int>[-20, -5, -1, 1, 5, 20];

  static const defaultPeriodSlots = <PeriodSlot>[
    PeriodSlot(
      id: 'period-morning',
      label: '上午',
      startMinutes: 360,
      endMinutes: 720,
      colorArgb: 0xFF4A90D9,
      iconIndex: 0,
    ),
    PeriodSlot(
      id: 'period-afternoon',
      label: '下午',
      startMinutes: 720,
      endMinutes: 1080,
      colorArgb: 0xFF4A90D9,
      iconIndex: 1,
    ),
    PeriodSlot(
      id: 'period-evening',
      label: '晚上',
      startMinutes: 1080,
      endMinutes: 1440,
      colorArgb: 0xFF4A90D9,
      iconIndex: 3,
    ),
  ];

  static const defaultNodeCategories = <NodeCategory>[
    NodeCategory(
      id: 'cat-note',
      name: '随记',
      colorArgb: 0xFFE74C3C,
      iconIndex: 1,
    ),
    NodeCategory(
      id: 'cat-work',
      name: '工作',
      colorArgb: 0xFF50C878,
      iconIndex: 2,
    ),
    NodeCategory(
      id: 'cat-study',
      name: '学习',
      colorArgb: 0xFF9B59B6,
      iconIndex: 3,
    ),
  ];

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

  factory EventAxisState.initial() => const EventAxisState(
    periodSlots: defaultPeriodSlots,
    nodeCategories: defaultNodeCategories,
    templates: builtinTemplates,
  );

  final Set<String> doneEventIds;
  final Set<String> explicitTimedEventIds;
  final Map<String, int> explicitDurationMinutes;
  final List<PeriodSlot> periodSlots;
  final List<NodeCategory> nodeCategories;
  final Map<String, String> eventCategoryIds;
  final Map<String, ChainDayData> chainDays;
  final List<ChainTemplate> templates;

  List<PeriodSlot> get activePeriodSlots {
    final active = periodSlots.where((p) => !p.archived).toList(growable: false);
    return active.isEmpty ? defaultPeriodSlots : active;
  }

  List<PeriodSlot> get archivedPeriodSlots =>
      periodSlots.where((p) => p.archived).toList(growable: false);

  EventAxisState copyWith({
    Set<String>? doneEventIds,
    Set<String>? explicitTimedEventIds,
    Map<String, int>? explicitDurationMinutes,
    List<PeriodSlot>? periodSlots,
    List<NodeCategory>? nodeCategories,
    Map<String, String>? eventCategoryIds,
    Map<String, ChainDayData>? chainDays,
    List<ChainTemplate>? templates,
  }) => EventAxisState(
    doneEventIds: doneEventIds ?? this.doneEventIds,
    explicitTimedEventIds:
        explicitTimedEventIds ?? this.explicitTimedEventIds,
    explicitDurationMinutes:
        explicitDurationMinutes ?? this.explicitDurationMinutes,
    periodSlots: periodSlots ?? this.periodSlots,
    nodeCategories: nodeCategories ?? this.nodeCategories,
    eventCategoryIds: eventCategoryIds ?? this.eventCategoryIds,
    chainDays: chainDays ?? this.chainDays,
    templates: templates ?? this.templates,
  );

  String toJsonString() => jsonEncode(<String, Object?>{
    'doneEventIds': doneEventIds.toList(growable: false),
    'explicitTimedEventIds': explicitTimedEventIds.toList(growable: false),
    'explicitDurationMinutes': explicitDurationMinutes,
    'periodSlots': periodSlots
        .map((p) => p.toJson())
        .toList(growable: false),
    'nodeCategories': nodeCategories
        .map((c) => c.toJson())
        .toList(growable: false),
    'eventCategoryIds': eventCategoryIds,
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

      final rawTimed = map['explicitTimedEventIds'];
      final timed = rawTimed is List
          ? rawTimed.whereType<String>().toSet()
          : const <String>{};

      final rawDurations = map['explicitDurationMinutes'];
      final durations = <String, int>{};
      if (rawDurations is Map) {
        for (final entry in rawDurations.entries) {
          final k = entry.key;
          final v = entry.value;
          if (k is String && v is num && v.toInt() > 0) {
            durations[k] = v.toInt();
          }
        }
      }

      final rawPeriods = map['periodSlots'];
      var periods = rawPeriods is List
          ? rawPeriods
                .whereType<Map>()
                .map((m) => PeriodSlot.fromJson(m.cast<String, Object?>()))
                .where((p) => p.id.isNotEmpty && p.label.trim().isNotEmpty)
                .toList(growable: false)
          : defaultPeriodSlots;
      if (periods.isNotEmpty && periods.every((p) => p.archived)) {
        periods = <PeriodSlot>[
          periods.first.copyWith(archived: false),
          ...periods.skip(1),
        ];
      }

      final rawCategories = map['nodeCategories'];
      final categories = rawCategories is List
          ? rawCategories
                .whereType<Map>()
                .map((m) => NodeCategory.fromJson(m.cast<String, Object?>()))
                .where((c) => c.id.isNotEmpty && c.name.trim().isNotEmpty)
                .toList(growable: false)
          : defaultNodeCategories;

      final rawEventCats = map['eventCategoryIds'];
      final eventCats = <String, String>{};
      if (rawEventCats is Map) {
        for (final entry in rawEventCats.entries) {
          if (entry.key is String && entry.value is String) {
            eventCats[entry.key as String] = entry.value as String;
          }
        }
      }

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
        explicitTimedEventIds: timed,
        explicitDurationMinutes: durations,
        periodSlots: periods.isEmpty ? defaultPeriodSlots : periods,
        nodeCategories: categories,
        eventCategoryIds: eventCats,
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
