import 'dart:convert';

import '../../core/constants/app_constants.dart';
import '../../core/constants/colors.dart';

/// 主界面时间轴呈现模式：精简为「清单（统一节点流）」与「刻度轴」两大互补视图，共用同一份本地日程数据。
enum TimelineViewMode {
  timeline('timeline', '刻度轴', '精确排程与拖拽调时'),
  period('period', '清单', '时段与触发器'),
  chain('chain', '清单', '时段与触发器');

  const TimelineViewMode(this.storageKey, this.label, this.subtitle);

  final String storageKey;
  final String label;
  final String subtitle;

  bool get isChecklist => this != TimelineViewMode.timeline;

  static TimelineViewMode fromStorageKey(String? raw) => values.firstWhere(
    (m) => m.storageKey == raw,
    orElse: () => TimelineViewMode.timeline,
  );
}

final RegExp _inheritedTriggerPrefixRegex = RegExp(r'^inh:\d{4}-\d{2}-\d{2}:');

/// 剥离跨日继承触发器 ID 的日期前缀（`inh:YYYY-MM-DD:`），用于统一混排键持久化。
String stripInheritedTriggerPrefix(String id) =>
    id.replaceFirst(_inheritedTriggerPrefixRegex, '');

/// 统一节点流中的只读节点视图：时间段 = 带时间范围的节点，触发器 = 无时间段的节点。
class UnifiedFlowNode {
  const UnifiedFlowNode.period(PeriodSlot this.periodSlot)
    : triggerNode = null;

  const UnifiedFlowNode.trigger(TriggerNode this.triggerNode)
    : periodSlot = null;

  final PeriodSlot? periodSlot;
  final TriggerNode? triggerNode;

  bool get isPeriod => periodSlot != null;
  bool get isTrigger => triggerNode != null;

  /// 用于列表聚焦与编辑器关联的当期唯一键。
  String get nodeKey =>
      isPeriod ? 'p:${periodSlot!.id}' : 't:${triggerNode!.id}';

  /// 用于跨日持久化排序的稳定键（剥离继承前缀）。
  String get orderKey => isPeriod
      ? 'p:${periodSlot!.id}'
      : 't:${stripInheritedTriggerPrefix(triggerNode!.id)}';

  String get id => isPeriod ? periodSlot!.id : triggerNode!.id;

  String get title => isPeriod ? periodSlot!.label : triggerNode!.title;

  String? get rangeLabel => isPeriod ? periodSlot!.rangeLabel : null;

  int get colorArgb =>
      isPeriod ? periodSlot!.colorArgb : (triggerNode!.colorArgb ?? 0xFF4A90D9);

  int get iconIndex =>
      isPeriod ? periodSlot!.iconIndex : triggerNode!.iconIndex;

  bool get archived =>
      isPeriod ? periodSlot!.archived : triggerNode!.archived;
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
  static const int defaultIconIndex = 2;

  const TriggerNode({
    required this.id,
    required this.title,
    this.collapsed = false,
    this.colorArgb,
    this.iconIndex = defaultIconIndex,
    this.periodSlotId,
    this.archived = false,
    this.eventIds = const <String>[],
  });

  final String id;
  final String title;
  final bool collapsed;
  final int? colorArgb;
  final int iconIndex;
  final String? periodSlotId;
  final bool archived;
  final List<String> eventIds;

  TriggerNode copyWith({
    String? id,
    String? title,
    bool? collapsed,
    int? colorArgb,
    int? iconIndex,
    String? periodSlotId,
    bool clearPeriodSlotId = false,
    bool? archived,
    List<String>? eventIds,
  }) => TriggerNode(
    id: id ?? this.id,
    title: title ?? this.title,
    collapsed: collapsed ?? this.collapsed,
    colorArgb: colorArgb ?? this.colorArgb,
    iconIndex: iconIndex ?? this.iconIndex,
    periodSlotId: clearPeriodSlotId
        ? null
        : (periodSlotId ?? this.periodSlotId),
    archived: archived ?? this.archived,
    eventIds: eventIds ?? this.eventIds,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'title': title,
    'collapsed': collapsed,
    if (colorArgb != null) 'colorArgb': colorArgb,
    'iconIndex': iconIndex,
    if (periodSlotId != null && periodSlotId!.isNotEmpty)
      'periodSlotId': periodSlotId,
    'archived': archived,
    'eventIds': eventIds,
  };

  factory TriggerNode.fromJson(Map<String, Object?> json) {
    final rawIds = json['eventIds'];
    final rawPeriodId = json['periodSlotId'] as String?;
    return TriggerNode(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      collapsed: (json['collapsed'] as bool?) ?? false,
      colorArgb: (json['colorArgb'] as num?)?.toInt(),
      iconIndex: (json['iconIndex'] as num?)?.toInt() ?? defaultIconIndex,
      periodSlotId: (rawPeriodId != null && rawPeriodId.isNotEmpty)
          ? rawPeriodId
          : null,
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

  static final Expando<List<TriggerNode>> _activeCache =
      Expando<List<TriggerNode>>('chainDayActiveNodes');
  static final Expando<List<TriggerNode>> _archivedCache =
      Expando<List<TriggerNode>>('chainDayArchivedNodes');

  final String dateKey;
  final String? inheritedFromDateKey;
  final List<TriggerNode> nodes;

  List<TriggerNode> get activeNodes =>
      _activeCache[this] ??
      (_activeCache[this] = List<TriggerNode>.unmodifiable(
        nodes.where((n) => !n.archived),
      ));

  List<TriggerNode> get archivedNodes =>
      _archivedCache[this] ??
      (_archivedCache[this] = List<TriggerNode>.unmodifiable(
        nodes.where((n) => n.archived),
      ));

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

/// 行为链模板中的结构化节点（包含配色、简约线条图标与可选时间段）。
class ChainTemplateNode {
  const ChainTemplateNode({
    required this.title,
    this.colorArgb = 0xFF4A90D9,
    this.iconIndex = TriggerNode.defaultIconIndex,
    this.startMinutes,
    this.endMinutes,
  });

  final String title;
  final int colorArgb;
  final int iconIndex;
  final int? startMinutes;
  final int? endMinutes;

  bool get hasTimeRange => startMinutes != null && endMinutes != null;

  String? get rangeLabel => hasTimeRange
      ? '${PeriodSlot.formatMinutes(startMinutes!)}–${PeriodSlot.formatMinutes(endMinutes!)}'
      : null;

  /// 根据旧版纯标题文本推断合理的默认线条图标索引（0..11）。
  static int inferDefaultIconIndex(String title, int fallbackIndex) {
    final t = title.trim();
    if (t.contains('起床') || t.contains('晨') || t.contains('早饭')) return 0;
    if (t.contains('晴') || t.contains('自然醒') || t.contains('早午')) return 1;
    if (t.contains('夜间') ||
        t.contains('睡') ||
        t.contains('复盘') ||
        t.contains('晚饭') ||
        t.contains('回家')) {
      return 3;
    }
    if (t.contains('咖啡') ||
        t.contains('午休') ||
        t.contains('午饭') ||
        t.contains('午后') ||
        t.contains('茶')) {
      return 4;
    }
    if (t.contains('工位') ||
        t.contains('专注') ||
        t.contains('深潜') ||
        t.contains('电脑')) {
      return 5;
    }
    if (t.contains('运动') || t.contains('跑') || t.contains('健身')) return 6;
    if (t.contains('阅读') || t.contains('读书') || t.contains('学')) return 7;
    if (t.contains('散步') || t.contains('逛') || t.contains('户外')) return 8;
    if (t.contains('书房') || t.contains('目标') || t.contains('进入')) return 9;
    if (t.contains('歌') || t.contains('音乐') || t.contains('听')) return 10;
    if (t.contains('创作') || t.contains('输出') || t.contains('灵感')) return 11;
    return fallbackIndex.abs() % 12;
  }

  /// 将老版本纯字符串触发器标题转为多彩结构化模板节点。
  factory ChainTemplateNode.fromLegacyTitle(String title, int index) {
    final safeIndex = index < 0 ? 0 : index;
    final palette = AppColors.nodePaletteArgb;
    return ChainTemplateNode(
      title: title.trim(),
      colorArgb: palette[safeIndex % palette.length],
      iconIndex: inferDefaultIconIndex(title, safeIndex),
    );
  }

  ChainTemplateNode copyWith({
    String? title,
    int? colorArgb,
    int? iconIndex,
    int? startMinutes,
    int? endMinutes,
    bool clearTimeRange = false,
  }) => ChainTemplateNode(
    title: title ?? this.title,
    colorArgb: colorArgb ?? this.colorArgb,
    iconIndex: iconIndex ?? this.iconIndex,
    startMinutes: clearTimeRange ? null : (startMinutes ?? this.startMinutes),
    endMinutes: clearTimeRange ? null : (endMinutes ?? this.endMinutes),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'title': title,
    'colorArgb': colorArgb,
    'iconIndex': iconIndex,
    if (hasTimeRange) 'startMinutes': startMinutes,
    if (hasTimeRange) 'endMinutes': endMinutes,
  };

  factory ChainTemplateNode.fromJson(
    Map<String, Object?> json, {
    int fallbackIndex = 0,
  }) {
    final rawTitle = ((json['title'] as String?) ?? '').trim();
    final rawStartNum = json['startMinutes'] as num?;
    final rawEndNum = json['endMinutes'] as num?;
    int? startMinutes;
    int? endMinutes;
    if (rawStartNum != null && rawEndNum != null) {
      startMinutes = rawStartNum.toInt().clamp(
        0,
        AppConstants.minutesPerDay - 30,
      );
      endMinutes = rawEndNum.toInt().clamp(
        startMinutes + 30,
        AppConstants.minutesPerDay,
      );
    }
    final palette = AppColors.nodePaletteArgb;
    final defaultColor =
        palette[(fallbackIndex < 0 ? 0 : fallbackIndex) % palette.length];
    return ChainTemplateNode(
      title: rawTitle,
      colorArgb: (json['colorArgb'] as num?)?.toInt() ?? defaultColor,
      iconIndex: ((json['iconIndex'] as num?)?.toInt() ??
              inferDefaultIconIndex(rawTitle, fallbackIndex))
          .clamp(0, 11),
      startMinutes: startMinutes,
      endMinutes: endMinutes,
    );
  }
}

/// 行为链触发点模板（支持备注与多彩结构化节点流，向后兼容旧版 `triggers`）。
class ChainTemplate {
  const ChainTemplate({
    required this.id,
    required this.name,
    this.note = '',
    this.builtin = false,
    List<ChainTemplateNode> nodes = const <ChainTemplateNode>[],
    List<String> triggers = const <String>[],
  }) : _storedNodes = nodes,
       _storedTriggers = triggers;

  final String id;
  final String name;
  final String note;
  final bool builtin;
  final List<ChainTemplateNode> _storedNodes;
  final List<String> _storedTriggers;

  /// 结构化节点列表；若仅以旧版 `triggers` 构造则自动派生多彩结构化节点。
  List<ChainTemplateNode> get nodes {
    if (_storedNodes.isNotEmpty) return _storedNodes;
    if (_storedTriggers.isEmpty) return const <ChainTemplateNode>[];
    return <ChainTemplateNode>[
      for (int i = 0; i < _storedTriggers.length; i++)
        ChainTemplateNode.fromLegacyTitle(_storedTriggers[i], i),
    ];
  }

  /// 向后兼容既有对 `triggers` 字符串列表的读取。
  List<String> get triggers => _storedNodes.isNotEmpty
      ? _storedNodes.map((n) => n.title).toList(growable: false)
      : _storedTriggers;

  ChainTemplate copyWith({
    String? id,
    String? name,
    String? note,
    bool? builtin,
    List<ChainTemplateNode>? nodes,
    List<String>? triggers,
  }) {
    final resolvedNodes = nodes ??
        (triggers != null
            ? <ChainTemplateNode>[
                for (int i = 0; i < triggers.length; i++)
                  ChainTemplateNode.fromLegacyTitle(triggers[i], i),
              ]
            : this.nodes);
    return ChainTemplate(
      id: id ?? this.id,
      name: name ?? this.name,
      note: note ?? this.note,
      builtin: builtin ?? this.builtin,
      nodes: resolvedNodes,
    );
  }

  Map<String, Object?> toJson() {
    final resolvedNodes = nodes;
    return <String, Object?>{
      'id': id,
      'name': name,
      'note': note,
      'builtin': builtin,
      'nodes': resolvedNodes.map((n) => n.toJson()).toList(growable: false),
    };
  }

  factory ChainTemplate.fromJson(Map<String, Object?> json) {
    final rawNodes = json['nodes'];
    final rawTriggers = json['triggers'];
    final List<ChainTemplateNode> parsedNodes;
    if (rawNodes is List) {
      var idx = 0;
      parsedNodes = <ChainTemplateNode>[
        for (final item in rawNodes)
          if (item is Map)
            ChainTemplateNode.fromJson(
              item.cast<String, Object?>(),
              fallbackIndex: idx++,
            ),
      ].where((n) => n.title.isNotEmpty).toList(growable: false);
    } else if (rawTriggers is List) {
      final legacyTitles = rawTriggers
          .whereType<String>()
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty)
          .toList(growable: false);
      parsedNodes = <ChainTemplateNode>[
        for (int i = 0; i < legacyTitles.length; i++)
          ChainTemplateNode.fromLegacyTitle(legacyTitles[i], i),
      ];
    } else {
      parsedNodes = const <ChainTemplateNode>[];
    }

    return ChainTemplate(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      note: (json['note'] as String?) ?? '',
      builtin: (json['builtin'] as bool?) ?? false,
      nodes: parsedNodes,
    );
  }
}

/// 模板修改历史记录条目（保存该步修改前的全量模板快照，支持一键撤回）。
class TemplateHistoryEntry {
  const TemplateHistoryEntry({
    required this.id,
    required this.timestampMs,
    required this.summary,
    required this.snapshot,
  });

  final String id;
  final int timestampMs;
  final String summary;
  final List<ChainTemplate> snapshot;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'timestampMs': timestampMs,
    'summary': summary,
    'snapshot': snapshot.map((t) => t.toJson()).toList(growable: false),
  };

  factory TemplateHistoryEntry.fromJson(Map<String, Object?> json) {
    final rawSnapshot = json['snapshot'];
    final snapshot = rawSnapshot is List
        ? rawSnapshot
              .whereType<Map>()
              .map((m) => ChainTemplate.fromJson(m.cast<String, Object?>()))
              .where((t) => t.id.isNotEmpty && t.name.trim().isNotEmpty)
              .toList(growable: false)
        : const <ChainTemplate>[];
    return TemplateHistoryEntry(
      id: (json['id'] as String?) ?? '',
      timestampMs: (json['timestampMs'] as num?)?.toInt() ?? 0,
      summary: (json['summary'] as String?) ?? '',
      snapshot: snapshot,
    );
  }
}

/// 事件轴扩展状态（完成态 + 显式时刻/时长白名单 + 动态时段 + 节点分类 + 触发点骨架 + 模板库），
/// 存 SharedPreferences，零破坏既有 Drift 表结构。
class EventAxisState {
  const EventAxisState({
    this.doneEventIds = const <String>{},
    this.doneEventTimestampsMs = const <String, int>{},
    this.explicitTimedEventIds = const <String>{},
    this.explicitDurationMinutes = const <String, int>{},
    this.periodSlots = defaultPeriodSlots,
    this.nodeCategories = const <NodeCategory>[],
    this.eventCategoryIds = const <String, String>{},
    this.chainDays = const <String, ChainDayData>{},
    this.templates = const <ChainTemplate>[],
    this.templateHistory = const <TemplateHistoryEntry>[],
    this.skipTemplateApplyConfirm = false,
    this.unifiedNodeOrder = const <String>[],
    this.collapsedPeriodSlotIds = const <String>{},
    this.usedNodeTitles = const <String>[],
  });

  static const int maxUsedNodeTitles = 16;
  static const int maxTemplateHistory = 30;
  static const durationStepDeltas = <int>[-20, -5, -1, 1, 5, 20];

  static const defaultPeriodSlots = <PeriodSlot>[
    PeriodSlot(
      id: 'period-morning',
      label: '上午',
      startMinutes: 360,
      endMinutes: 720,
      colorArgb: 0xFFF5A623,
      iconIndex: 0,
    ),
    PeriodSlot(
      id: 'period-afternoon',
      label: '下午',
      startMinutes: 720,
      endMinutes: 1080,
      colorArgb: 0xFFE74C3C,
      iconIndex: 1,
    ),
    PeriodSlot(
      id: 'period-evening',
      label: '晚上',
      startMinutes: 1080,
      endMinutes: 1440,
      colorArgb: 0xFF34495E,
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
      name: '工作日高效节律',
      note: '适合有固定专注块的工作日，晨间到晚间完整闭环',
      builtin: true,
      nodes: <ChainTemplateNode>[
        ChainTemplateNode(title: '起床喝水', colorArgb: 0xFFF5A623, iconIndex: 0),
        ChainTemplateNode(
          title: '上午深潜',
          colorArgb: 0xFF4A90D9,
          iconIndex: 5,
          startMinutes: 540,
          endMinutes: 720,
        ),
        ChainTemplateNode(
          title: '午后轻任务',
          colorArgb: 0xFF50C878,
          iconIndex: 4,
          startMinutes: 840,
          endMinutes: 1020,
        ),
        ChainTemplateNode(title: '下班运动', colorArgb: 0xFFE67E22, iconIndex: 6),
        ChainTemplateNode(title: '睡前复盘', colorArgb: 0xFF9B59B6, iconIndex: 3),
      ],
    ),
    ChainTemplate(
      id: 'tpl-create',
      name: '深度创作冲刺',
      note: '写稿与设计日专用，上午全块专注输出',
      builtin: true,
      nodes: <ChainTemplateNode>[
        ChainTemplateNode(title: '进入书房', colorArgb: 0xFF34495E, iconIndex: 9),
        ChainTemplateNode(
          title: '核心输出',
          colorArgb: 0xFF4A90D9,
          iconIndex: 11,
          startMinutes: 540,
          endMinutes: 720,
        ),
        ChainTemplateNode(title: '午休恢复', colorArgb: 0xFF50C878, iconIndex: 4),
        ChainTemplateNode(title: '复盘收尾', colorArgb: 0xFF9B59B6, iconIndex: 3),
      ],
    ),
    ChainTemplate(
      id: 'tpl-weekend',
      name: '周末松弛恢复流',
      note: '不设时间压力，按心情推进散步、阅读与休息',
      builtin: true,
      nodes: <ChainTemplateNode>[
        ChainTemplateNode(title: '自然醒后', colorArgb: 0xFFF5A623, iconIndex: 1),
        ChainTemplateNode(title: '户外散步', colorArgb: 0xFF1ABC9C, iconIndex: 8),
        ChainTemplateNode(title: '阅读灵感', colorArgb: 0xFFE74C3C, iconIndex: 7),
        ChainTemplateNode(title: '晚间听歌', colorArgb: 0xFF9B59B6, iconIndex: 10),
      ],
    ),
  ];

  factory EventAxisState.initial() => const EventAxisState(
    periodSlots: defaultPeriodSlots,
    nodeCategories: defaultNodeCategories,
    templates: builtinTemplates,
    usedNodeTitles: quickTriggers,
  );

  /// 规范化历史节点名称列表：去空白、保序去重、截断至 [maxUsedNodeTitles] 条。
  static List<String> normalizeUsedNodeTitles(Iterable<String> raw) {
    final seen = <String>{};
    final result = <String>[];
    for (final item in raw) {
      final trimmed = item.trim();
      if (trimmed.isEmpty || !seen.add(trimmed)) continue;
      result.add(trimmed);
      if (result.length >= maxUsedNodeTitles) break;
    }
    return List<String>.unmodifiable(result);
  }

  static final Expando<List<PeriodSlot>> _activePeriodsCache =
      Expando<List<PeriodSlot>>('axisActivePeriods');
  static final Expando<List<PeriodSlot>> _archivedPeriodsCache =
      Expando<List<PeriodSlot>>('axisArchivedPeriods');

  final Set<String> doneEventIds;
  final Map<String, int> doneEventTimestampsMs;
  final Set<String> explicitTimedEventIds;
  final Map<String, int> explicitDurationMinutes;
  final List<PeriodSlot> periodSlots;
  final List<NodeCategory> nodeCategories;
  final Map<String, String> eventCategoryIds;
  final Map<String, ChainDayData> chainDays;
  final List<ChainTemplate> templates;
  final List<TemplateHistoryEntry> templateHistory;
  final bool skipTemplateApplyConfirm;
  final List<String> unifiedNodeOrder;
  final Set<String> collapsedPeriodSlotIds;
  final List<String> usedNodeTitles;

  List<PeriodSlot> get activePeriodSlots =>
      _activePeriodsCache[this] ??
      (_activePeriodsCache[this] = List<PeriodSlot>.unmodifiable(
        periodSlots.where((p) => !p.archived),
      ));

  List<PeriodSlot> get archivedPeriodSlots =>
      _archivedPeriodsCache[this] ??
      (_archivedPeriodsCache[this] = List<PeriodSlot>.unmodifiable(
        periodSlots.where((p) => p.archived),
      ));

  EventAxisState copyWith({
    Set<String>? doneEventIds,
    Map<String, int>? doneEventTimestampsMs,
    Set<String>? explicitTimedEventIds,
    Map<String, int>? explicitDurationMinutes,
    List<PeriodSlot>? periodSlots,
    List<NodeCategory>? nodeCategories,
    Map<String, String>? eventCategoryIds,
    Map<String, ChainDayData>? chainDays,
    List<ChainTemplate>? templates,
    List<TemplateHistoryEntry>? templateHistory,
    bool? skipTemplateApplyConfirm,
    List<String>? unifiedNodeOrder,
    Set<String>? collapsedPeriodSlotIds,
    List<String>? usedNodeTitles,
  }) => EventAxisState(
    doneEventIds: doneEventIds ?? this.doneEventIds,
    doneEventTimestampsMs:
        doneEventTimestampsMs ?? this.doneEventTimestampsMs,
    explicitTimedEventIds:
        explicitTimedEventIds ?? this.explicitTimedEventIds,
    explicitDurationMinutes:
        explicitDurationMinutes ?? this.explicitDurationMinutes,
    periodSlots: periodSlots ?? this.periodSlots,
    nodeCategories: nodeCategories ?? this.nodeCategories,
    eventCategoryIds: eventCategoryIds ?? this.eventCategoryIds,
    chainDays: chainDays ?? this.chainDays,
    templates: templates ?? this.templates,
    templateHistory: templateHistory ?? this.templateHistory,
    skipTemplateApplyConfirm:
        skipTemplateApplyConfirm ?? this.skipTemplateApplyConfirm,
    unifiedNodeOrder: unifiedNodeOrder ?? this.unifiedNodeOrder,
    collapsedPeriodSlotIds:
        collapsedPeriodSlotIds ?? this.collapsedPeriodSlotIds,
    usedNodeTitles: usedNodeTitles ?? this.usedNodeTitles,
  );

  String toJsonString({bool includeTemplateHistory = true}) =>
      jsonEncode(<String, Object?>{
        'doneEventIds': doneEventIds.toList(growable: false),
        'doneEventTimestampsMs': doneEventTimestampsMs,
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
        if (includeTemplateHistory)
          'templateHistory': templateHistory
              .map((h) => h.toJson())
              .toList(growable: false),
        'skipTemplateApplyConfirm': skipTemplateApplyConfirm,
        'unifiedNodeOrder': unifiedNodeOrder,
        'collapsedPeriodSlotIds': collapsedPeriodSlotIds.toList(
          growable: false,
        ),
        'usedNodeTitles': usedNodeTitles,
      });

  static String encodeTemplateHistory(List<TemplateHistoryEntry> history) =>
      jsonEncode(history.map((h) => h.toJson()).toList(growable: false));

  static List<TemplateHistoryEntry> decodeTemplateHistory(String? raw) {
    if (raw == null || raw.isEmpty) return const <TemplateHistoryEntry>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <TemplateHistoryEntry>[];
      return decoded
          .whereType<Map>()
          .map((m) => TemplateHistoryEntry.fromJson(m.cast<String, Object?>()))
          .where((h) => h.id.isNotEmpty)
          .take(maxTemplateHistory)
          .toList(growable: false);
    } catch (_) {
      return const <TemplateHistoryEntry>[];
    }
  }

  factory EventAxisState.fromJsonString(
    String? raw, {
    String? templateHistoryRaw,
  }) {
    if (raw == null || raw.isEmpty) return EventAxisState.initial();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return EventAxisState.initial();
      final map = decoded.cast<String, Object?>();

      final rawDone = map['doneEventIds'];
      final done = rawDone is List
          ? rawDone.whereType<String>().toSet()
          : const <String>{};

      final rawDoneTs = map['doneEventTimestampsMs'];
      final doneTs = <String, int>{};
      if (rawDoneTs is Map) {
        for (final entry in rawDoneTs.entries) {
          final k = entry.key;
          final v = entry.value;
          if (k is String && v is num && v.toInt() > 0) {
            doneTs[k] = v.toInt();
          }
        }
      }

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
      final periods = rawPeriods is List
          ? rawPeriods
                .whereType<Map>()
                .map((m) => PeriodSlot.fromJson(m.cast<String, Object?>()))
                .where((p) => p.id.isNotEmpty && p.label.trim().isNotEmpty)
                .toList(growable: false)
          : defaultPeriodSlots;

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
                .where((t) => t.id.isNotEmpty && t.name.trim().isNotEmpty)
                .toList(growable: false)
          : builtinTemplates;

      final rawHistory = map['templateHistory'];
      final List<TemplateHistoryEntry> templateHistory;
      if (templateHistoryRaw != null && templateHistoryRaw.isNotEmpty) {
        templateHistory = decodeTemplateHistory(templateHistoryRaw);
      } else {
        templateHistory = rawHistory is List
            ? rawHistory
                  .whereType<Map>()
                  .map(
                    (m) =>
                        TemplateHistoryEntry.fromJson(m.cast<String, Object?>()),
                  )
                  .where((h) => h.id.isNotEmpty)
                  .take(maxTemplateHistory)
                  .toList(growable: false)
            : const <TemplateHistoryEntry>[];
      }

      final skipTemplateApplyConfirm =
          (map['skipTemplateApplyConfirm'] as bool?) ?? false;

      final rawOrder = map['unifiedNodeOrder'];
      final unifiedOrder = rawOrder is List
          ? rawOrder.whereType<String>().toList(growable: false)
          : const <String>[];

      final rawCollapsedPeriods = map['collapsedPeriodSlotIds'];
      final collapsedPeriods = rawCollapsedPeriods is List
          ? rawCollapsedPeriods.whereType<String>().toSet()
          : const <String>{};

      final rawUsedTitles = map['usedNodeTitles'];
      final usedTitles = rawUsedTitles is List
          ? normalizeUsedNodeTitles(rawUsedTitles.whereType<String>())
          : quickTriggers;

      return EventAxisState(
        doneEventIds: done,
        doneEventTimestampsMs: doneTs,
        explicitTimedEventIds: timed,
        explicitDurationMinutes: durations,
        periodSlots: periods,
        nodeCategories: categories,
        eventCategoryIds: eventCats,
        chainDays: days,
        templates: templates,
        templateHistory: templateHistory,
        skipTemplateApplyConfirm: skipTemplateApplyConfirm,
        unifiedNodeOrder: unifiedOrder,
        collapsedPeriodSlotIds: collapsedPeriods,
        usedNodeTitles: usedTitles,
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
