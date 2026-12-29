import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/media_picker.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_date_time_picker.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/swipe_right_back_scope.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../data/models/event_model.dart';
import '../../../data/models/file_shelf_models.dart';
import '../../../data/models/item_meta_model.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/file_shelf_provider.dart';
import '../../../providers/item_meta_provider.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import '../widgets/node_category_deck.dart';
import '../widgets/node_editor_sheet.dart';

/// 方案 4：统一独立全屏编辑页（日程与文件栏待办共用）。
///
/// - 吸顶固定顶栏：取消 / 标题 / 复制 / 保存；
/// - 页面任意非横滚区域向右滑（左→右）达到阈值即自动保存并直接返回；
/// - 四层内聚分类卡片（内容与标识 / 时间、分类与重复提醒 / 属性与关联 / 附件与删除），
///   支持日程 ↔ 文件栏双向流转与统一节点一步快选及就地新建。
Future<void> showEventEditorPage(BuildContext context, Event event) async {
  await Navigator.of(context).push<void>(
    SwipeBackPageRoute<void>(
      swipeAreaKey: const Key('itemEditorSwipeArea'),
      builder: (_) => ItemEditorPage.event(event: event),
    ),
  );
}

/// 打开文件栏待办的统一独立全屏编辑页。
Future<void> showTodoEditorPage(BuildContext context, ShelfTodo todo) async {
  await Navigator.of(context).push<void>(
    SwipeBackPageRoute<void>(
      swipeAreaKey: const Key('itemEditorSwipeArea'),
      builder: (_) => ItemEditorPage.todo(todo: todo),
    ),
  );
}

enum _EditorTargetKind { event, todo }

class ItemEditorPage extends ConsumerStatefulWidget {
  const ItemEditorPage.event({super.key, required Event this.event})
    : _kind = _EditorTargetKind.event,
      todo = null;

  const ItemEditorPage.todo({super.key, required ShelfTodo this.todo})
    : _kind = _EditorTargetKind.todo,
      event = null;

  final _EditorTargetKind _kind;
  final Event? event;
  final ShelfTodo? todo;

  @override
  ConsumerState<ItemEditorPage> createState() => _ItemEditorPageState();
}

class _ItemEditorPageState extends ConsumerState<ItemEditorPage> {
  static const _quickDurations = <int>[15, 30, 60, 120];
  static const _minuteNudgeDeltas = <int>[-30, -5, -1, 1, 5, 30];
  static const _dayNudgeDeltas = <int>[-7, -1, 1, 7];
  static const _tagPreviewLimit = 5;
  static const _weekdayShortNames = <String>[
    '周一',
    '周二',
    '周三',
    '周四',
    '周五',
    '周六',
    '周日',
  ];

  static final RegExp _leadingHashRegex = RegExp(r'^#+');
  static final RegExp _pathSepRegex = RegExp(r'[\\/]');

  late final TextEditingController _titleCtrl;
  late final TextEditingController _locationCtrl;
  late final TextEditingController _notesCtrl;
  final TextEditingController _tagCtrl = TextEditingController();
  final FocusNode _tagFocusNode = FocusNode();
  late final Listenable _tagInputListenable = Listenable.merge(<Listenable>[
    _tagCtrl,
    _tagFocusNode,
  ]);
  final TextEditingController _linkUrlCtrl = TextEditingController();
  final TextEditingController _linkTitleCtrl = TextEditingController();

  late DateTime _start;
  late DateTime _end;
  late bool _isAllDay;
  late bool _hasExplicitTime;
  late bool _todoScheduleEnabled;
  late int _colorArgb;
  String? _folderId;
  String? _triggerNodeId;

  late ItemMeta _initialMeta;
  late ItemPriority _priority;
  late RepeatRule _repeatRule;
  late ReminderOption _reminder;
  late List<String> _tags;
  late List<String> _predecessors;
  late List<String> _successors;
  late List<ItemLink> _links;
  late List<String> _imagePaths;

  Event? _linkedEvent;

  bool _colorPaletteOpen = false;
  late bool _locationExpanded;
  bool _timeAccordionOpen = false;
  bool _tagHistoryExpanded = false;
  final List<String> _sessionTagHistory = <String>[];
  bool _addingLink = false;
  bool _saving = false;
  String? _error;
  SwipeBackPageRoute<dynamic>? _swipeRoute;

  bool get _isEvent => widget._kind == _EditorTargetKind.event;
  String get _refKey => _isEvent
      ? ItemRef.forEvent(widget.event!.id)
      : ItemRef.forTodo(widget.todo!.id);

  @override
  void initState() {
    super.initState();
    final meta = ref.read(itemMetaProvider).metaFor(_refKey);
    _initialMeta = meta;
    _priority = meta.priority;
    _repeatRule = meta.repeatRule;
    _reminder = meta.reminder;
    _tags = List<String>.from(meta.tags);
    _predecessors = List<String>.from(meta.predecessorRefs);
    _successors = List<String>.from(meta.successorRefs);
    _links = List<ItemLink>.from(meta.links);
    _imagePaths = List<String>.from(meta.imagePaths);

    if (_isEvent) {
      final ev = widget.event!;
      _titleCtrl = TextEditingController(text: ev.title);
      _locationCtrl = TextEditingController(text: ev.location ?? '');
      _notesCtrl = TextEditingController(text: ev.notes ?? '');
      _locationExpanded = (ev.location ?? '').trim().isNotEmpty;
      _start = ev.startTime;
      _end = ev.endTime;
      _isAllDay = ev.isAllDay;
      _colorArgb = ev.color;
      final axisNotifier = ref.read(eventAxisProvider.notifier);
      _hasExplicitTime = axisNotifier.hasExplicitTime(ev.id);
      final dayData = axisNotifier.resolveDay(ev.startTime);
      _triggerNodeId = EventAxisNotifier.findTriggerNodeForEvent(
        ev.id,
        dayData,
      )?.id;
      _todoScheduleEnabled = true;
    } else {
      final todo = widget.todo!;
      _titleCtrl = TextEditingController(text: todo.title);
      _locationCtrl = TextEditingController(text: todo.location ?? '');
      _notesCtrl = TextEditingController(text: todo.notes ?? '');
      _locationExpanded = (todo.location ?? '').trim().isNotEmpty;
      _colorArgb = todo.colorArgb;
      _folderId = todo.folderId;
      _isAllDay = false;
      _hasExplicitTime = false;
      _todoScheduleEnabled =
          meta.plannedStart != null || meta.dueDate != null;
      final now = DateTime.now();
      final defaultStart = DateTime(now.year, now.month, now.day, 9, 0);
      _start = meta.plannedStart ?? defaultStart;
      _end =
          meta.dueDate ??
          _start.add(
            Duration(minutes: ref.read(settingsProvider).defaultDurationMinutes),
          );
      final linkedId = todo.linkedEventId;
      if (linkedId != null && linkedId.isNotEmpty) {
        unawaited(_loadLinkedEvent(linkedId));
      }
    }
  }

  Future<void> _loadLinkedEvent(String eventId) async {
    final ev = await ref.read(eventRepositoryProvider).getById(eventId);
    if (!mounted || ev == null) return;
    setState(() => _linkedEvent = ev);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextRoute = SwipeBackPageRoute.maybeOf(context);
    if (!identical(_swipeRoute, nextRoute)) {
      _swipeRoute?.clearSwipeBackHandler();
      _swipeRoute = nextRoute;
      _swipeRoute?.setSwipeBackHandler(
        enabled: !_saving,
        onBeforeSwipePop: () => _save(fromSwipe: true, popRoute: false),
      );
    }
  }

  @override
  void dispose() {
    _swipeRoute?.clearSwipeBackHandler();
    _swipeRoute = null;
    _tagFocusNode.dispose();
    _titleCtrl.dispose();
    _locationCtrl.dispose();
    _notesCtrl.dispose();
    _tagCtrl.dispose();
    _linkUrlCtrl.dispose();
    _linkTitleCtrl.dispose();
    super.dispose();
  }

  ItemMeta _buildCurrentMeta() => ItemMeta(
    priority: _priority,
    repeatRule: _repeatRule,
    reminder: _reminder,
    plannedStart: !_isEvent && _todoScheduleEnabled ? _start : null,
    dueDate: !_isEvent && _todoScheduleEnabled ? _end : null,
    tags: List<String>.unmodifiable(_tags),
    predecessorRefs: List<String>.unmodifiable(_predecessors),
    successorRefs: List<String>.unmodifiable(_successors),
    links: List<ItemLink>.unmodifiable(_links),
    imagePaths: List<String>.unmodifiable(_imagePaths),
  );

  int _effectiveDurationMinutes() {
    final raw = _end.difference(_start).inMinutes;
    return raw >= AppConstants.minEventMinutes
        ? raw
        : ref.read(settingsProvider).defaultDurationMinutes;
  }

  String? _resolveTriggerNodeForStartChange(
    DateTime prevStart,
    DateTime nextStart,
  ) {
    if (!_isEvent ||
        _triggerNodeId == null ||
        TimeUtils.isSameDay(prevStart, nextStart)) {
      return _triggerNodeId;
    }
    final axisNotifier = ref.read(eventAxisProvider.notifier);
    final oldTitle = axisNotifier
        .resolveDay(prevStart)
        .nodes
        .where((n) => n.id == _triggerNodeId)
        .firstOrNull
        ?.title;
    if (oldTitle == null) return null;
    return axisNotifier
        .resolveDay(nextStart)
        .activeNodes
        .where((n) => n.title == oldTitle)
        .firstOrNull
        ?.id;
  }

  void _changeTime(bool isStart, DateTime value) {
    final remappedNodeId = isStart
        ? _resolveTriggerNodeForStartChange(_start, value)
        : _triggerNodeId;

    setState(() {
      if (isStart) {
        final duration = _end.difference(_start);
        _start = value;
        _end = value.add(
          duration.inMinutes >= AppConstants.minEventMinutes
              ? duration
              : const Duration(minutes: AppConstants.defaultDurationMinutes),
        );
        _triggerNodeId = remappedNodeId;
      } else {
        _end = value;
      }
      _hasExplicitTime = true;
      if (!_isEvent) _todoScheduleEnabled = true;
      _error = null;
    });
  }

  /// 快捷微调开始/结束时刻（-30 / -5 / -1 / +1 / +5 / +30 分钟）。
  ///
  /// 常规范围内独立微调单端边界（便于快速增减时长）；
  /// 开始推过结束时自动顺延结束并保留原时长，结束回退不低于最小时长。
  void _nudgeEndpoint({required bool isStart, required int deltaMinutes}) {
    if (_saving) return;
    unawaited(HapticFeedback.selectionClick());
    final prevDuration = _effectiveDurationMinutes();
    if (isStart) {
      final nextStart = _start.add(Duration(minutes: deltaMinutes));
      var nextEnd = _end;
      if (nextEnd.difference(nextStart).inMinutes <
          AppConstants.minEventMinutes) {
        nextEnd = nextStart.add(Duration(minutes: prevDuration));
      }
      final remappedNodeId = _resolveTriggerNodeForStartChange(
        _start,
        nextStart,
      );
      setState(() {
        _start = nextStart;
        _end = nextEnd;
        _triggerNodeId = remappedNodeId;
        _hasExplicitTime = true;
        if (!_isEvent) _todoScheduleEnabled = true;
        _error = null;
      });
    } else {
      final rawEnd = _end.add(Duration(minutes: deltaMinutes));
      final minEnd = _start.add(
        const Duration(minutes: AppConstants.minEventMinutes),
      );
      final nextEnd = rawEnd.isBefore(minEnd) ? minEnd : rawEnd;
      setState(() {
        _end = nextEnd;
        _hasExplicitTime = true;
        if (!_isEvent) _todoScheduleEnabled = true;
        _error = null;
      });
    }
  }

  /// 一键将开始或结束设为「现在」（按分钟取整，避免秒级误差）。
  void _setEndpointToNow({required bool isStart}) {
    if (_saving) return;
    unawaited(HapticFeedback.selectionClick());
    final rawNow = DateTime.now();
    final now = DateTime(
      rawNow.year,
      rawNow.month,
      rawNow.day,
      rawNow.hour,
      rawNow.minute,
    );
    final prevDuration = _effectiveDurationMinutes();
    if (isStart) {
      final nextStart = now;
      var nextEnd = _end;
      if (nextEnd.difference(nextStart).inMinutes <
          AppConstants.minEventMinutes) {
        nextEnd = nextStart.add(Duration(minutes: prevDuration));
      }
      final remappedNodeId = _resolveTriggerNodeForStartChange(
        _start,
        nextStart,
      );
      setState(() {
        _start = nextStart;
        _end = nextEnd;
        _triggerNodeId = remappedNodeId;
        _hasExplicitTime = true;
        if (!_isEvent) _todoScheduleEnabled = true;
        _error = null;
      });
    } else {
      final nextEnd = now;
      var nextStart = _start;
      if (nextEnd.difference(nextStart).inMinutes <
          AppConstants.minEventMinutes) {
        nextStart = nextEnd.subtract(Duration(minutes: prevDuration));
      }
      final remappedNodeId = _resolveTriggerNodeForStartChange(
        _start,
        nextStart,
      );
      setState(() {
        _start = nextStart;
        _end = nextEnd;
        _triggerNodeId = remappedNodeId;
        _hasExplicitTime = true;
        if (!_isEvent) _todoScheduleEnabled = true;
        _error = null;
      });
    }
  }

  /// 全天模式按天微调起止日期（-7天 / -1天 / +1天 / +7天）。
  void _nudgeAllDayEndpoint({required bool isStart, required int deltaDays}) {
    if (_saving) return;
    unawaited(HapticFeedback.selectionClick());
    final prevDuration = _effectiveDurationMinutes();
    if (isStart) {
      final prevSpanDays = math.max(
        0,
        TimeUtils.dayStartOf(_end)
            .difference(TimeUtils.dayStartOf(_start))
            .inDays,
      );
      final nextStart = _start.add(Duration(days: deltaDays));
      var nextEnd = _end;
      if (TimeUtils.dayStartOf(nextEnd).isBefore(
        TimeUtils.dayStartOf(nextStart),
      )) {
        nextEnd = DateTime(
          nextStart.year,
          nextStart.month,
          nextStart.day,
          _end.hour,
          _end.minute,
        ).add(Duration(days: prevSpanDays));
      }
      if (nextEnd.difference(nextStart).inMinutes <
          AppConstants.minEventMinutes) {
        nextEnd = nextStart.add(Duration(minutes: prevDuration));
      }
      final remappedNodeId = _resolveTriggerNodeForStartChange(
        _start,
        nextStart,
      );
      setState(() {
        _start = nextStart;
        _end = nextEnd;
        _triggerNodeId = remappedNodeId;
        _error = null;
      });
    } else {
      final candidate = _end.add(Duration(days: deltaDays));
      final startDay = TimeUtils.dayStartOf(_start);
      var nextEnd = TimeUtils.dayStartOf(candidate).isBefore(startDay)
          ? DateTime(
              _start.year,
              _start.month,
              _start.day,
              _end.hour,
              _end.minute,
            )
          : candidate;
      if (nextEnd.difference(_start).inMinutes < AppConstants.minEventMinutes) {
        nextEnd = _start.add(Duration(minutes: prevDuration));
      }
      setState(() {
        _end = nextEnd;
        _error = null;
      });
    }
  }

  /// 全天模式一键将开始或结束日期设为「今天」。
  void _setAllDayEndpointToday({required bool isStart}) {
    if (_saving) return;
    unawaited(HapticFeedback.selectionClick());
    final today = TimeUtils.dayStartOf(DateTime.now());
    final prevDuration = _effectiveDurationMinutes();
    if (isStart) {
      final prevSpanDays = math.max(
        0,
        TimeUtils.dayStartOf(_end)
            .difference(TimeUtils.dayStartOf(_start))
            .inDays,
      );
      final nextStart = DateTime(
        today.year,
        today.month,
        today.day,
        _start.hour,
        _start.minute,
      );
      var nextEnd = _end;
      if (TimeUtils.dayStartOf(nextEnd).isBefore(today)) {
        nextEnd = DateTime(
          today.year,
          today.month,
          today.day,
          _end.hour,
          _end.minute,
        ).add(Duration(days: prevSpanDays));
      }
      if (nextEnd.difference(nextStart).inMinutes <
          AppConstants.minEventMinutes) {
        nextEnd = nextStart.add(Duration(minutes: prevDuration));
      }
      final remappedNodeId = _resolveTriggerNodeForStartChange(
        _start,
        nextStart,
      );
      setState(() {
        _start = nextStart;
        _end = nextEnd;
        _triggerNodeId = remappedNodeId;
        _error = null;
      });
    } else {
      var nextEnd = DateTime(
        today.year,
        today.month,
        today.day,
        _end.hour,
        _end.minute,
      );
      var nextStart = _start;
      if (TimeUtils.dayStartOf(nextStart).isAfter(today)) {
        nextStart = DateTime(
          today.year,
          today.month,
          today.day,
          _start.hour,
          _start.minute,
        );
      }
      if (nextEnd.difference(nextStart).inMinutes <
          AppConstants.minEventMinutes) {
        nextEnd = nextStart.add(Duration(minutes: prevDuration));
      }
      final remappedNodeId = _resolveTriggerNodeForStartChange(
        _start,
        nextStart,
      );
      setState(() {
        _start = nextStart;
        _end = nextEnd;
        _triggerNodeId = remappedNodeId;
        _error = null;
      });
    }
  }

  /// 切换日程归属时段：复用智能槽位计算，保留原时长且不强行改动显式时刻开关。
  void _moveEventToSlot(
    PeriodSlot slot, {
    bool updateTriggerNodeId = false,
    String? triggerNodeId,
  }) {
    final keepDuration = _effectiveDurationMinutes();
    final range = EventAxisNotifier.buildSlotEventRange(
      _start,
      slot,
      keepDuration,
    );
    final dayEnd = DateTime(_start.year, _start.month, _start.day, 23, 59);
    var nextEnd = range.start.add(Duration(minutes: keepDuration));
    if (nextEnd.isAfter(dayEnd)) {
      nextEnd = dayEnd;
    }
    if (nextEnd.difference(range.start).inMinutes <
        AppConstants.minEventMinutes) {
      nextEnd = range.end;
    }
    setState(() {
      if (updateTriggerNodeId) {
        _triggerNodeId = triggerNodeId;
      }
      _start = range.start;
      _end = nextEnd;
      _error = null;
    });
  }

  /// 解析当前日程在统一节点流中归属的唯一节点键（已绑触发器优先，其次匹配时间段）。
  String? _resolveActiveUnifiedNodeKey(
    List<UnifiedFlowNode> unifiedNodes,
    PeriodSlot? matchedSlot,
  ) {
    if (_triggerNodeId != null) {
      for (final node in unifiedNodes) {
        if (node.isTrigger && node.triggerNode!.id == _triggerNodeId) {
          return node.nodeKey;
        }
      }
    }
    if (matchedSlot != null) {
      for (final node in unifiedNodes) {
        if (node.isPeriod && node.periodSlot!.id == matchedSlot.id) {
          return node.nodeKey;
        }
      }
    }
    return null;
  }

  /// 统一选择节点：带时间段节点清除触发器绑定并切换时段；无时间段节点直接绑定。
  void _selectUnifiedNode(UnifiedFlowNode node, {bool allowUnbind = false}) {
    if (node.isPeriod) {
      _moveEventToSlot(
        node.periodSlot!,
        updateTriggerNodeId: true,
        triggerNodeId: null,
      );
      return;
    }
    final trig = node.triggerNode!;
    if (allowUnbind && _triggerNodeId == trig.id) {
      _selectTriggerNode(null);
      return;
    }
    _selectTriggerNode(trig);
  }

  /// 选中触发点并在「清单模式」下自动联动对应时段归组。
  void _selectTriggerNode(TriggerNode? node) {
    final targetSlotId = node?.periodSlotId;
    if (node == null || targetSlotId == null || _hasExplicitTime) {
      setState(() => _triggerNodeId = node?.id);
      return;
    }
    final slots = ref.read(eventAxisProvider).activePeriodSlots;
    final targetSlot = slots.where((s) => s.id == targetSlotId).firstOrNull;
    final currentMatched = EventAxisNotifier.matchPeriodSlotOrNull(
      _start,
      slots,
    );
    if (targetSlot == null || currentMatched?.id == targetSlot.id) {
      setState(() => _triggerNodeId = node.id);
      return;
    }
    _moveEventToSlot(
      targetSlot,
      updateTriggerNodeId: true,
      triggerNodeId: node.id,
    );
  }

  /// 切换「设定具体时刻」：从清单排入刻度轴时主动避让当日已排程块。
  void _toggleExplicitTime(bool next) {
    if (!next || _hasExplicitTime) {
      setState(() => _hasExplicitTime = next);
      return;
    }
    final dayEvents =
        ref.read(eventsProvider(TimeUtils.dayStartOf(_start))).value ??
        const <Event>[];
    final axisState = ref.read(eventAxisProvider);
    final scheduled = EventAxisNotifier.scheduledEventsForDay(
      dayEvents,
      axisState,
    );
    final suggested = EventAxisNotifier.suggestScheduleRange(
      _start,
      widget.event!.copyWith(startTime: _start, endTime: _end),
      scheduled,
      axisState.activePeriodSlots,
      ref.read(settingsProvider).defaultDurationMinutes,
      DateTime.now(),
    );
    setState(() {
      _start = suggested.start;
      _end = suggested.end;
      _hasExplicitTime = true;
      _error = null;
    });
  }

  Future<void> _pickDate(bool isStart) async {
    final value = isStart ? _start : _end;
    final date = await showAppDatePicker(
      context: context,
      initialDate: value,
      title: isStart ? '选择开始日期' : '选择结束日期',
    );
    if (!mounted || date == null) return;
    _changeTime(
      isStart,
      DateTime(date.year, date.month, date.day, value.hour, value.minute),
    );
  }

  Future<void> _pickTime(bool isStart) async {
    final value = isStart ? _start : _end;
    final time = await showAppTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(value),
      title: isStart ? '选择开始时间' : '选择结束时间',
    );
    if (!mounted || time == null) return;
    _changeTime(
      isStart,
      DateTime(value.year, value.month, value.day, time.hour, time.minute),
    );
  }

  void _applyQuickDuration(int minutes) {
    setState(() {
      _end = _start.add(Duration(minutes: minutes));
      _hasExplicitTime = true;
      if (!_isEvent) _todoScheduleEnabled = true;
      _error = null;
    });
  }

  static String _normalizeTagInput(String raw) =>
      raw.trim().replaceFirst(_leadingHashRegex, '').trim();

  void _selectTag(String rawTag, {bool clearInput = false}) {
    final next = _normalizeTagInput(rawTag);
    if (next.isEmpty) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      if (!_tags.contains(next)) _tags.add(next);
      _sessionTagHistory.remove(next);
      _sessionTagHistory.insert(0, next);
      if (clearInput) _tagCtrl.clear();
    });
  }

  void _removeTag(String tag) {
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _tags.remove(tag);
      _sessionTagHistory.remove(tag);
      _sessionTagHistory.insert(0, tag);
    });
  }

  void _addTagFromInput() {
    final next = _normalizeTagInput(_tagCtrl.text);
    if (next.isEmpty) return;
    _selectTag(next, clearInput: true);
  }

  List<String> _mergedHistoryTags(List<String> persistedTags) {
    final seen = <String>{};
    final out = <String>[];
    for (final tag in _sessionTagHistory) {
      if (tag.isNotEmpty && seen.add(tag)) out.add(tag);
    }
    for (final tag in persistedTags) {
      if (tag.isNotEmpty && seen.add(tag)) out.add(tag);
    }
    return out;
  }

  List<String> _searchRelatedTags(
    List<String> availableHistory,
    String cleanQuery,
  ) {
    if (cleanQuery.isEmpty) return const <String>[];
    final q = cleanQuery.toLowerCase();
    final exact = <String>[];
    final prefix = <String>[];
    final contains = <String>[];
    for (final tag in availableHistory) {
      final lower = tag.toLowerCase();
      if (lower == q) {
        exact.add(tag);
      } else if (lower.startsWith(q)) {
        prefix.add(tag);
      } else if (lower.contains(q)) {
        contains.add(tag);
      }
    }
    return <String>[...exact, ...prefix, ...contains];
  }

  void _commitPendingLink() {
    final url = _linkUrlCtrl.text.trim();
    if (url.isEmpty) {
      setState(() => _addingLink = false);
      return;
    }
    final title = _linkTitleCtrl.text.trim();
    setState(() {
      _links.add(ItemLink(url: url, title: title.isEmpty ? null : title));
      _linkUrlCtrl.clear();
      _linkTitleCtrl.clear();
      _addingLink = false;
    });
  }

  Future<void> _addImage() async {
    final result = await pickLocalImagePath();
    if (!mounted) return;
    if (result.path != null) {
      setState(() {
        if (!_imagePaths.contains(result.path!)) {
          _imagePaths.add(result.path!);
        }
      });
      return;
    }
    if (result.supported) return;

    final entered = await showDialog<String>(
      context: context,
      builder: (_) => const _ManualImagePathDialog(),
    );
    if (!mounted || entered == null || entered.isEmpty) return;
    setState(() {
      if (!_imagePaths.contains(entered)) _imagePaths.add(entered);
    });
  }

  Future<void> _createNodeInline() async {
    final result = await showNodeEditorSheet(
      context: context,
      ref: ref,
      day: _start,
    );
    if (!mounted ||
        result == null ||
        result.action != NodeEditorAction.saved) {
      return;
    }
    if (result.triggerNode != null) {
      _selectTriggerNode(result.triggerNode);
    } else if (result.periodSlot != null) {
      setState(() => _triggerNodeId = null);
      _moveEventToSlot(result.periodSlot!);
    }
  }

  ShelfTodo? _findLinkedTodoForCurrentEvent(FileShelfState shelfState) {
    if (!_isEvent) return null;
    final eventId = widget.event!.id;
    return shelfState.todos
        .where((t) => t.linkedEventId == eventId)
        .firstOrNull;
  }

  String _formatFolderBreadcrumb(FileShelfState shelfState, String? folderId) {
    final path = shelfState.breadcrumbPath(folderId);
    if (path.isEmpty) return '文件栏（根目录）';
    return path.map((f) => f.name).join(' / ');
  }

  Future<void> _pickTodoFolderSheet() async {
    final picked = await _pickFolderTargetSheet(
      title: '分类（移动到文件夹）',
      initialFolderId: _folderId,
    );
    if (!mounted || picked == null) return;
    setState(() => _folderId = picked.isEmpty ? null : picked);
  }

  /// 通用文件夹树弹窗：支持层级缩进、色点区分与当前目录就地新建文件夹。
  /// 返回 `null` 表示取消；返回 `''` 表示根目录；返回非空 ID 表示选中对应文件夹。
  Future<String?> _pickFolderTargetSheet({
    required String title,
    String? initialFolderId,
  }) async {
    final target = UiScale.minTouchTargetOf(context);
    final result = await showAppFloatingPanel<String?>(
      context: context,
      barrierLabel: '关闭$title',
      maxWidth: 384,
      builder: (sheetContext) {
        final shelfState = ref.read(fileShelfProvider);
        final entries = _flattenFolders(shelfState);
        final sheetTheme = Theme.of(sheetContext);
        final sheetScheme = sheetTheme.colorScheme;
        final sheetDark = sheetContext.isDark;
        final dividerColor = _dividerColor(sheetScheme, sheetDark);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AppFloatingPanelHeader(
              icon: Icons.folder_outlined,
              title: title,
              onClose: () => Navigator.of(sheetContext).pop('__cancel__'),
            ),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Flexible(
                      child: _EditorCard(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: ListView(
                          shrinkWrap: true,
                          children: <Widget>[
                            _buildSheetChoiceTile(
                              tileKey: const Key('editorFolderTarget-root'),
                              minTarget: target,
                              selected: initialFolderId == null,
                              dark: sheetDark,
                              scheme: sheetScheme,
                              leading: _EditorRowIconBadge(
                                icon: Icons.folder_open_rounded,
                                color: sheetScheme.primary,
                                dark: sheetDark,
                              ),
                              title: '文件栏（根目录）',
                              onTap: () => Navigator.of(sheetContext).pop(''),
                            ),
                            for (final entry in entries) ...<Widget>[
                              Divider(
                                height: 1,
                                thickness: 0.8,
                                indent: 16 + entry.depth * 18.0,
                                endIndent: 16,
                                color: dividerColor,
                              ),
                              _buildSheetChoiceTile(
                                tileKey: ValueKey<String>(
                                  'editorFolderTarget-${entry.folder.id}',
                                ),
                                minTarget: target,
                                selected: initialFolderId == entry.folder.id,
                                dark: sheetDark,
                                scheme: sheetScheme,
                                leftPadding: 14 + entry.depth * 18.0,
                                leading: _EditorRowIconBadge(
                                  icon: Icons.folder_rounded,
                                  color: Color(entry.folder.colorArgb),
                                  dark: sheetDark,
                                ),
                                title: entry.folder.name,
                                onTap: () => Navigator.of(
                                  sheetContext,
                                ).pop(entry.folder.id),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _EditorSoftActionBar(
                      buttonKey: const Key('editorCreateFolderInSheetBtn'),
                      icon: Icons.create_new_folder_outlined,
                      label: initialFolderId == null
                          ? '在根目录新建文件夹'
                          : '在当前目录下新建子文件夹',
                      bgColor: sheetDark
                          ? AppColors.primaryDarkTheme.withValues(alpha: 0.20)
                          : AppColors.primaryContainer,
                      borderColor: sheetDark
                          ? AppColors.primaryDarkTheme.withValues(alpha: 0.38)
                          : const Color(0xFFD2E3FC),
                      fgColor: sheetDark
                          ? AppColors.primaryDarkTheme
                          : AppColors.onPrimaryContainer,
                      minHeight: math.max(44.0, target - 4),
                      enabled: true,
                      onTap: () =>
                          Navigator.of(sheetContext).pop('__create_folder__'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );

    if (!mounted || result == null || result == '__cancel__') return null;
    if (result != '__create_folder__') return result;

    final shelfState = ref.read(fileShelfProvider);
    final parentHint = initialFolderId == null
        ? '文件栏（根目录）'
        : _formatFolderBreadcrumb(shelfState, initialFolderId);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NewFolderDialog(parentHint: parentHint),
    );
    if (!mounted || name == null || name.trim().isEmpty) return null;

    final created = ref
        .read(fileShelfProvider.notifier)
        .addFolder(
          parentId: initialFolderId,
          name: name.trim(),
          colorArgb: _colorArgb,
        );
    return created?.id;
  }

  Future<void> _changeLinkedTodoFolder() async {
    final shelfState = ref.read(fileShelfProvider);
    final linked = _findLinkedTodoForCurrentEvent(shelfState);
    if (linked == null) return;
    final picked = await _pickFolderTargetSheet(
      title: '更改文件栏所属目录',
      initialFolderId: linked.folderId,
    );
    if (!mounted || picked == null) return;
    final nextFolderId = picked.isEmpty ? null : picked;
    ref
        .read(fileShelfProvider.notifier)
        .updateTodo(
          linked.copyWith(
            folderId: nextFolderId,
            clearFolderId: nextFolderId == null,
          ),
        );
    final nextState = ref.read(fileShelfProvider);
    ref
        .read(uiEventBusProvider)
        .emit(
          ShowSnackEvent(
            message:
                '已移至「${_formatFolderBreadcrumb(nextState, nextFolderId)}」',
          ),
        );
  }

  Future<void> _copyEventToShelf() async {
    final picked = await _pickFolderTargetSheet(title: '另存一份到文件栏');
    if (!mounted || picked == null) return;
    final targetFolderId = picked.isEmpty ? null : picked;
    final title = _titleCtrl.text.trim().isEmpty
        ? widget.event!.title
        : _titleCtrl.text.trim();
    final loc = _locationCtrl.text.trim();
    final notes = _notesCtrl.text.trim();
    final shelfNotifier = ref.read(fileShelfProvider.notifier);
    final created = shelfNotifier.addTodo(
      folderId: targetFolderId,
      title: title,
      colorArgb: _colorArgb,
      location: loc.isEmpty ? null : loc,
      notes: notes.isEmpty ? null : notes,
      linkedEventId: widget.event!.id,
    );
    if (created == null) return;
    ref
        .read(itemMetaProvider.notifier)
        .saveMeta(
          ItemRef.forTodo(created.id),
          _buildCurrentMeta().copyWith(
            plannedStart: _start,
            dueDate: _end,
            predecessorRefs: const <String>[],
            successorRefs: const <String>[],
          ),
        );
    final nextState = ref.read(fileShelfProvider);
    ref
        .read(uiEventBusProvider)
        .emit(
          ShowSnackEvent(
            message:
                '已另存到「${_formatFolderBreadcrumb(nextState, targetFolderId)}」',
          ),
        );
  }

  Future<void> _moveEventToShelf() async {
    if (_saving) return;
    final picked = await _pickFolderTargetSheet(title: '移入文件栏（转为待办）');
    if (!mounted || picked == null) return;
    final targetFolderId = picked.isEmpty ? null : picked;
    final before = widget.event!;
    final title = _titleCtrl.text.trim().isEmpty
        ? before.title
        : _titleCtrl.text.trim();
    final loc = _locationCtrl.text.trim();
    final notes = _notesCtrl.text.trim();

    setState(() => _saving = true);
    try {
      final shelfNotifier = ref.read(fileShelfProvider.notifier);
      final created = shelfNotifier.addTodo(
        folderId: targetFolderId,
        title: title,
        colorArgb: _colorArgb,
        location: loc.isEmpty ? null : loc,
        notes: notes.isEmpty ? null : notes,
      );
      final metaNotifier = ref.read(itemMetaProvider.notifier);
      if (created != null) {
        metaNotifier.saveMeta(
          ItemRef.forTodo(created.id),
          _buildCurrentMeta().copyWith(
            plannedStart: _start,
            dueDate: _end,
            predecessorRefs: const <String>[],
            successorRefs: const <String>[],
          ),
        );
      }
      metaNotifier.deleteMeta(_refKey);
      await ref.read(eventRepositoryProvider).deleteEvent(before.id);
      ref.read(eventAxisProvider.notifier).unbindEvent(before.startTime, before.id);
      ref.read(undoStackProvider.notifier).push(UndoAction(before: before));

      final nextState = ref.read(fileShelfProvider);
      ref
          .read(uiEventBusProvider)
          .emit(
            ShowSnackEvent(
              message:
                  '已移入「${_formatFolderBreadcrumb(nextState, targetFolderId)}」',
            ),
          );
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '移入文件栏失败，请重试';
      });
    }
  }

  Widget _buildSheetChoiceTile({
    required Key tileKey,
    required double minTarget,
    required bool selected,
    required bool dark,
    required ColorScheme scheme,
    required String title,
    String? subtitle,
    Widget? leading,
    double leftPadding = 14,
    required VoidCallback onTap,
  }) {
    final bgColor = selected
        ? (dark
              ? AppColors.primaryDarkTheme.withValues(alpha: 0.14)
              : AppColors.primaryContainer.withValues(alpha: 0.55))
        : Colors.transparent;
    return Material(
      color: bgColor,
      child: InkWell(
        key: tileKey,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minTarget),
          child: Padding(
            padding: EdgeInsets.fromLTRB(leftPadding, 8, 14, 8),
            child: Row(
              children: <Widget>[
                if (leading != null) ...<Widget>[
                  leading,
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.todoBody.copyWith(
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: selected
                              ? scheme.primary
                              : (dark
                                    ? scheme.onSurface
                                    : AppColors.textPrimary),
                        ),
                      ),
                      if (subtitle != null) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.metaText.copyWith(
                            fontSize: 12,
                            color: dark
                                ? scheme.onSurfaceVariant
                                : AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (selected) ...<Widget>[
                  const SizedBox(width: 8),
                  Icon(
                    Icons.check_rounded,
                    size: 19,
                    color: scheme.primary,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickRepeatSheet() async {
    final target = UiScale.minTouchTargetOf(context);
    final chosen = await showAppFloatingPanel<RepeatRule>(
      context: context,
      barrierLabel: '关闭重复规则面板',
      maxWidth: 360,
      builder: (sheetContext) {
        final sheetScheme = Theme.of(sheetContext).colorScheme;
        final sheetDark = sheetContext.isDark;
        final dividerColor = _dividerColor(sheetScheme, sheetDark);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AppFloatingPanelHeader(
              icon: Icons.repeat_rounded,
              title: '设置重复规则',
              onClose: () => Navigator.of(sheetContext).pop(),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
                child: _EditorCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (int i = 0; i < RepeatRule.values.length; i++) ...<Widget>[
                        if (i > 0)
                          Divider(
                            height: 1,
                            thickness: 0.8,
                            indent: 14,
                            endIndent: 14,
                            color: dividerColor,
                          ),
                        _buildSheetChoiceTile(
                          tileKey: ValueKey<String>(
                            'repeat-${RepeatRule.values[i].storageKey}',
                          ),
                          minTarget: target,
                          selected: _repeatRule == RepeatRule.values[i],
                          dark: sheetDark,
                          scheme: sheetScheme,
                          title: RepeatRule.values[i].label,
                          onTap: () => Navigator.of(
                            sheetContext,
                          ).pop(RepeatRule.values[i]),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
    if (!mounted || chosen == null) return;
    setState(() => _repeatRule = chosen);
  }

  Future<void> _pickReminderSheet() async {
    final target = UiScale.minTouchTargetOf(context);
    final chosen = await showAppFloatingPanel<ReminderOption>(
      context: context,
      barrierLabel: '关闭提醒设置面板',
      maxWidth: 360,
      builder: (sheetContext) {
        final sheetScheme = Theme.of(sheetContext).colorScheme;
        final sheetDark = sheetContext.isDark;
        final dividerColor = _dividerColor(sheetScheme, sheetDark);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AppFloatingPanelHeader(
              icon: Icons.notifications_none_rounded,
              title: '设置提醒',
              onClose: () => Navigator.of(sheetContext).pop(),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
                child: _EditorCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (
                        int i = 0;
                        i < ReminderOption.values.length;
                        i++
                      ) ...<Widget>[
                        if (i > 0)
                          Divider(
                            height: 1,
                            thickness: 0.8,
                            indent: 14,
                            endIndent: 14,
                            color: dividerColor,
                          ),
                        _buildSheetChoiceTile(
                          tileKey: ValueKey<String>(
                            'reminder-${ReminderOption.values[i].storageKey}',
                          ),
                          minTarget: target,
                          selected: _reminder == ReminderOption.values[i],
                          dark: sheetDark,
                          scheme: sheetScheme,
                          title: ReminderOption.values[i].label,
                          onTap: () => Navigator.of(
                            sheetContext,
                          ).pop(ReminderOption.values[i]),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
    if (!mounted || chosen == null) return;
    setState(() => _reminder = chosen);
  }

  Future<void> _pickRelation({required bool isPredecessor}) async {
    final day = TimeUtils.dayStartOf(
      _isEvent ? _start : ref.read(currentDateProvider),
    );
    final events =
        ref.read(eventsProvider(day)).value ??
        await ref.read(eventRepositoryProvider).getEventsForDate(day);
    if (!mounted) return;
    final todos = ref.read(fileShelfProvider).todos;
    final target = UiScale.minTouchTargetOf(context);

    final candidates = <({String refKey, String title, String subtitle})>[
      for (final e in events)
        if (ItemRef.forEvent(e.id) != _refKey)
          (
            refKey: ItemRef.forEvent(e.id),
            title: e.title,
            subtitle:
                '日程 · ${TimeUtils.hhmm(e.startTime)}–${TimeUtils.hhmm(e.endTime)}',
          ),
      for (final t in todos)
        if (ItemRef.forTodo(t.id) != _refKey)
          (
            refKey: ItemRef.forTodo(t.id),
            title: t.title,
            subtitle: '文件栏待办',
          ),
    ];

    var activePredecessor = isPredecessor;
    final chosen = await showAppFloatingPanel<({bool isPred, String refKey})>(
      context: context,
      barrierLabel: '关闭关联事项面板',
      maxWidth: 384,
      maxHeightFactor: 0.84,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final currentList = activePredecessor ? _predecessors : _successors;
          final sheetScheme = Theme.of(context).colorScheme;
          final sheetDark = context.isDark;
          final dividerColor = _dividerColor(sheetScheme, sheetDark);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppFloatingPanelHeader(
                icon: Icons.account_tree_outlined,
                title: activePredecessor ? '选择前置事项' : '选择后续事项',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      AppSegmentedControl<bool>(
                        options: const <AppSegmentOption<bool>>[
                          AppSegmentOption<bool>('前置事项', true),
                          AppSegmentOption<bool>('后续事项', false),
                        ],
                        selected: activePredecessor,
                        onChanged: (val) =>
                            setSheetState(() => activePredecessor = val),
                      ),
                      const SizedBox(height: 10),
                      if (candidates.isEmpty)
                        _EditorCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 28,
                          ),
                          child: Center(
                            child: Text(
                              '暂无可关联的其他日程或待办',
                              style: AppTextStyles.metaText.copyWith(
                                color: sheetDark
                                    ? sheetScheme.onSurfaceVariant
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ),
                        )
                      else
                        Flexible(
                          child: _EditorCard(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: candidates.length,
                              separatorBuilder: (_, _) => Divider(
                                height: 1,
                                thickness: 0.8,
                                indent: 58,
                                endIndent: 14,
                                color: dividerColor,
                              ),
                              itemBuilder: (_, index) {
                                final c = candidates[index];
                                final isEventRef = ItemRef.isEvent(c.refKey);
                                return _buildSheetChoiceTile(
                                  tileKey: ValueKey<String>(
                                    'relationCandidate-${activePredecessor ? 'pred' : 'succ'}-${c.refKey}',
                                  ),
                                  minTarget: target,
                                  selected: currentList.contains(c.refKey),
                                  dark: sheetDark,
                                  scheme: sheetScheme,
                                  leading: _EditorRowIconBadge(
                                    icon: isEventRef
                                        ? Icons.event_note_rounded
                                        : Icons.check_circle_outline_rounded,
                                    color: sheetScheme.primary,
                                    neutral: !isEventRef,
                                    dark: sheetDark,
                                  ),
                                  title: c.title,
                                  subtitle: c.subtitle,
                                  onTap: () => Navigator.of(sheetContext).pop((
                                    isPred: activePredecessor,
                                    refKey: c.refKey,
                                  )),
                                );
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || chosen == null) return;
    setState(() {
      final currentList = chosen.isPred ? _predecessors : _successors;
      final oppositeList = chosen.isPred ? _successors : _predecessors;
      if (!currentList.contains(chosen.refKey)) {
        currentList.add(chosen.refKey);
      }
      oppositeList.remove(chosen.refKey);
    });
  }

  String _resolveRefTitle(String refKey, {List<Event>? dayEvents}) {
    if (ItemRef.isEvent(refKey)) {
      final rawId = ItemRef.rawIdOf(refKey);
      final events =
          dayEvents ??
          ref
              .read(
                eventsProvider(
                  TimeUtils.dayStartOf(
                    _isEvent ? _start : ref.read(currentDateProvider),
                  ),
                ),
              )
              .value ??
          const <Event>[];
      final hit = events.where((e) => e.id == rawId).firstOrNull;
      if (hit != null) return '日程：${hit.title}';
      return '日程（已归档/跨日）';
    }
    final rawId = ItemRef.rawIdOf(refKey);
    final todo = ref.read(fileShelfProvider).todoById(rawId);
    return todo != null ? '待办：${todo.title}' : '待办（已删除）';
  }

  Future<void> _scheduleTodoToday() async {
    if (_isEvent) return;
    final day = ref.read(currentDateProvider);
    final title = _titleCtrl.text.trim().isEmpty
        ? widget.todo!.title
        : _titleCtrl.text.trim();
    final location = _locationCtrl.text.trim();
    final notes = _notesCtrl.text.trim();

    DateTime start;
    DateTime end;
    if (_todoScheduleEnabled && isValidEventRange(_start, _end)) {
      start = _start;
      end = _end;
    } else {
      final dayEvents =
          ref.read(eventsProvider(day)).value ??
          await ref.read(eventRepositoryProvider).getEventsForDate(day);
      if (!mounted) return;
      final axisState = ref.read(eventAxisProvider);
      final scheduled = EventAxisNotifier.scheduledEventsForDay(
        dayEvents,
        axisState,
      );
      final defaultMins = ref.read(settingsProvider).defaultDurationMinutes;
      final range = EventAxisNotifier.suggestScheduleRange(
        day,
        Event.create(
          title: title,
          startTime: DateTime(day.year, day.month, day.day, 9, 0),
          endTime: DateTime(day.year, day.month, day.day, 9, 0)
              .add(Duration(minutes: defaultMins)),
        ),
        scheduled,
        axisState.activePeriodSlots,
        defaultMins,
        DateTime.now(),
      );
      start = range.start;
      end = range.end;
    }

    final repo = ref.read(eventRepositoryProvider);
    final axisNotifier = ref.read(eventAxisProvider.notifier);
    final metaNotifier = ref.read(itemMetaProvider.notifier);
    final bus = ref.read(uiEventBusProvider);

    final existing = _linkedEvent;
    if (existing != null) {
      final updated = existing.copyWith(
        title: title,
        startTime: start,
        endTime: end,
        color: _colorArgb,
        location: location.isEmpty ? null : location,
        clearLocation: location.isEmpty,
        notes: notes.isEmpty ? null : notes,
        clearNotes: notes.isEmpty,
      );
      await repo.updateEvent(updated);
      if (!mounted) return;
      axisNotifier.setExplicitTime(updated.id, true);
      metaNotifier.saveMeta(
        ItemRef.forEvent(updated.id),
        _buildCurrentMeta().copyWith(
          clearPlannedStart: true,
          clearDueDate: true,
        ),
      );
      setState(() {
        _linkedEvent = updated;
        _start = start;
        _end = end;
        _todoScheduleEnabled = true;
      });
      bus.emit(
        ShowSnackEvent(
          message:
              '已更新关联日程 ${TimeUtils.monthDay(start)} ${TimeUtils.hhmm(start)}',
        ),
      );
      return;
    }

    final created = Event.create(
      title: title,
      startTime: start,
      endTime: end,
      color: _colorArgb,
      location: location.isEmpty ? null : location,
      notes: notes.isEmpty ? null : notes,
    );
    await repo.createEvent(created);
    if (!mounted) return;
    ref
        .read(fileShelfProvider.notifier)
        .updateTodo(widget.todo!.copyWith(linkedEventId: created.id));
    axisNotifier.setExplicitTime(created.id, true);
    metaNotifier.saveMeta(
      ItemRef.forEvent(created.id),
      _buildCurrentMeta().copyWith(
        clearPlannedStart: true,
        clearDueDate: true,
      ),
    );
    setState(() {
      _linkedEvent = created;
      _start = start;
      _end = end;
      _todoScheduleEnabled = true;
    });
    bus.emit(
      ShowSnackEvent(
        message: '已排入 ${TimeUtils.monthDay(start)} ${TimeUtils.hhmm(start)} 刻度轴',
      ),
    );
  }

  Future<void> _duplicateItem() async {
    if (_saving) return;
    final rawTitle = _titleCtrl.text.trim();
    final baseTitle = rawTitle.isEmpty
        ? (_isEvent ? widget.event!.title : widget.todo!.title)
        : rawTitle;
    final copyTitle = '$baseTitle (副本)';
    final loc = _locationCtrl.text.trim();
    final notes = _notesCtrl.text.trim();
    final meta = _buildCurrentMeta().copyWith(
      predecessorRefs: const <String>[],
      successorRefs: const <String>[],
    );

    setState(() => _saving = true);
    try {
      if (_isEvent) {
        final safeEnd = isValidEventRange(_start, _end)
            ? _end
            : _start.add(const Duration(minutes: AppConstants.minEventMinutes));
        final duplicated = Event.create(
          title: copyTitle,
          startTime: _start,
          endTime: safeEnd,
          color: _colorArgb,
          location: loc.isEmpty ? null : loc,
          notes: notes.isEmpty ? null : notes,
        ).copyWith(isAllDay: _isAllDay);
        await ref.read(eventRepositoryProvider).createEvent(duplicated);
        ref
            .read(eventAxisProvider.notifier)
            .setExplicitTime(duplicated.id, _hasExplicitTime);
        if (_triggerNodeId != null) {
          ref
              .read(eventAxisProvider.notifier)
              .bindEventToNode(_start, _triggerNodeId!, duplicated.id);
        }
        ref
            .read(itemMetaProvider.notifier)
            .saveMeta(ItemRef.forEvent(duplicated.id), meta);
        ref
            .read(uiEventBusProvider)
            .emit(ShowSnackEvent(message: '已复制「$copyTitle」'));
      } else {
        final created = ref
            .read(fileShelfProvider.notifier)
            .addTodo(
              folderId: _folderId,
              title: copyTitle,
              colorArgb: _colorArgb,
              location: loc.isEmpty ? null : loc,
              notes: notes.isEmpty ? null : notes,
            );
        if (created != null) {
          ref
              .read(itemMetaProvider.notifier)
              .saveMeta(ItemRef.forTodo(created.id), meta);
        }
        ref
            .read(uiEventBusProvider)
            .emit(ShowSnackEvent(message: '已复制「$copyTitle」'));
      }
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '复制失败，请重试';
        });
      }
    }
  }

  Future<void> _deleteItem() async {
    if (_saving) return;
    setState(() => _saving = true);
    final metaNotifier = ref.read(itemMetaProvider.notifier);
    final bus = ref.read(uiEventBusProvider);

    if (_isEvent) {
      final ev = widget.event!;
      final repo = ref.read(eventRepositoryProvider);
      final axis = ref.read(eventAxisProvider.notifier);
      final undo = ref.read(undoStackProvider.notifier);
      metaNotifier.deleteMeta(_refKey);
      await repo.deleteEvent(ev.id);
      axis.unbindEvent(ev.startTime, ev.id);
      undo.push(UndoAction(before: ev));
      bus.emit(ShowSnackEvent(message: '已删除「${ev.title}」', canUndo: true));
    } else {
      final todo = widget.todo!;
      final shelfNotifier = ref.read(fileShelfProvider.notifier);
      shelfNotifier.deleteTodos(<String>[todo.id]);
      metaNotifier.deleteMeta(_refKey);
      bus.emit(ShowSnackEvent(message: '已删除「${todo.title}」'));
    }

    if (mounted) Navigator.of(context).pop();
  }

  Future<bool> _save({bool fromSwipe = false, bool popRoute = true}) async {
    if (_saving) return false;
    if (_addingLink) _commitPendingLink();

    var title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      if (fromSwipe) {
        title = _isEvent ? widget.event!.title : widget.todo!.title;
      } else {
        setState(() => _error = '请输入标题');
        return false;
      }
    }

    var start = _start;
    var end = _end;
    if ((_isEvent || _todoScheduleEnabled) && !isValidEventRange(start, end)) {
      if (fromSwipe) {
        end = start.add(
          const Duration(minutes: AppConstants.defaultDurationMinutes),
        );
      } else {
        setState(
          () => _error =
              '结束时间须至少晚于开始时间 ${AppConstants.minEventMinutes} 分钟',
        );
        return false;
      }
    }

    final location = _locationCtrl.text.trim();
    final notes = _notesCtrl.text.trim();
    final nextMeta = _buildCurrentMeta().copyWith(
      plannedStart: !_isEvent && _todoScheduleEnabled ? start : null,
      clearPlannedStart: _isEvent || !_todoScheduleEnabled,
      dueDate: !_isEvent && _todoScheduleEnabled ? end : null,
      clearDueDate: _isEvent || !_todoScheduleEnabled,
    );
    final metaChanged = nextMeta != _initialMeta;

    if (_isEvent) {
      final before = widget.event!;
      final after = before.copyWith(
        title: title,
        startTime: start,
        endTime: end,
        color: _colorArgb,
        location: location.isEmpty ? null : location,
        clearLocation: location.isEmpty,
        notes: notes.isEmpty ? null : notes,
        clearNotes: notes.isEmpty,
        isAllDay: _isAllDay,
      );

      final axisNotifier = ref.read(eventAxisProvider.notifier);
      final oldExplicit = axisNotifier.hasExplicitTime(before.id);
      final oldNodeId = EventAxisNotifier.findTriggerNodeForEvent(
        before.id,
        axisNotifier.resolveDay(before.startTime),
      )?.id;
      final dayChanged = !TimeUtils.isSameDay(before.startTime, after.startTime);
      final nodeChanged = dayChanged || oldNodeId != _triggerNodeId;
      final axisChanged = oldExplicit != _hasExplicitTime || nodeChanged;

      if (after == before && !metaChanged && !axisChanged) {
        if (popRoute) Navigator.of(context).pop();
        return true;
      }

      final repository = ref.read(eventRepositoryProvider);
      final undo = ref.read(undoStackProvider.notifier);
      final bus = ref.read(uiEventBusProvider);
      final metaNotifier = ref.read(itemMetaProvider.notifier);

      setState(() {
        _saving = true;
        _error = null;
      });
      _swipeRoute?.setSwipeBackEnabled(false);
      try {
        if (after != before) {
          await repository.updateEvent(after);
          undo.push(UndoAction(before: before, after: after));
        }
        if (axisChanged) {
          axisNotifier.commitEventEditMeta(
            day: after.startTime,
            eventId: after.id,
            hasExplicitTime: _hasExplicitTime,
            detachFromDay: nodeChanged ? before.startTime : null,
            bindTriggerNodeId: nodeChanged ? _triggerNodeId : null,
            detachFromNodes: nodeChanged && _triggerNodeId == null,
          );
        }
        if (metaChanged) {
          metaNotifier.saveMeta(_refKey, nextMeta);
        }
        bus.emit(
          ShowSnackEvent(
            message: '已更新记录',
            canUndo: after != before,
          ),
        );
        if (popRoute && mounted) Navigator.of(context).pop();
        return true;
      } catch (_) {
        if (!mounted) return false;
        setState(() {
          _saving = false;
          _error = '保存失败，请重试';
        });
        _swipeRoute?.setSwipeBackEnabled(true);
        return false;
      }
    }

    // ShelfTodo 保存
    final beforeTodo = widget.todo!;
    final afterTodo = beforeTodo.copyWith(
      title: title,
      colorArgb: _colorArgb,
      folderId: _folderId,
      clearFolderId: _folderId == null,
      location: location.isEmpty ? null : location,
      clearLocation: location.isEmpty,
      notes: notes.isEmpty ? null : notes,
      clearNotes: notes.isEmpty,
    );
    final todoChanged =
        afterTodo.title != beforeTodo.title ||
        afterTodo.colorArgb != beforeTodo.colorArgb ||
        afterTodo.folderId != beforeTodo.folderId ||
        afterTodo.location != beforeTodo.location ||
        afterTodo.notes != beforeTodo.notes;

    if (!todoChanged && !metaChanged) {
      if (popRoute) Navigator.of(context).pop();
      return true;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    _swipeRoute?.setSwipeBackEnabled(false);
    if (todoChanged) {
      ref.read(fileShelfProvider.notifier).updateTodo(afterTodo);
    }
    if (metaChanged) {
      ref.read(itemMetaProvider.notifier).saveMeta(_refKey, nextMeta);
    }
    ref
        .read(uiEventBusProvider)
        .emit(const ShowSnackEvent(message: '已更新待办'));
    if (popRoute && mounted) Navigator.of(context).pop();
    return true;
  }

  List<({ShelfFolder folder, int depth})> _flattenFolders(
    FileShelfState shelfState, {
    String? parentId,
    int depth = 0,
    Set<String>? visited,
  }) {
    final seen = visited ?? <String>{};
    final out = <({ShelfFolder folder, int depth})>[];
    for (final folder in shelfState.childFoldersOf(parentId)) {
      if (!seen.add(folder.id)) continue;
      out.add((folder: folder, depth: depth));
      out.addAll(
        _flattenFolders(
          shelfState,
          parentId: folder.id,
          depth: depth + 1,
          visited: seen,
        ),
      );
    }
    return out;
  }

  Color _canvasBg(ThemeData theme, bool dark) =>
      dark ? theme.scaffoldBackgroundColor : AppColors.listCanvas;

  Color _dividerColor(ColorScheme scheme, bool dark) => dark
      ? scheme.outlineVariant.withValues(alpha: 0.32)
      : const Color(0xFFEDF0F5);

  InputDecoration _softFieldDecoration({
    required ColorScheme scheme,
    required TextTheme text,
    required bool dark,
    String? hintText,
    String? labelText,
    Widget? prefixIcon,
    BoxConstraints? prefixIconConstraints,
    Widget? suffixIcon,
    BoxConstraints? constraints,
    EdgeInsetsGeometry contentPadding = const EdgeInsets.symmetric(
      horizontal: 12,
      vertical: 11,
    ),
    bool activeFill = false,
  }) {
    final fillColor = dark
        ? (activeFill
              ? scheme.surfaceContainerHigh
              : scheme.surfaceContainer)
        : (activeFill
              ? AppColors.cardSurface
              : const Color(0xFFF6F8FB));
    final borderColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : const Color(0xFFE6EAF0);

    return InputDecoration(
      hintText: hintText,
      labelText: labelText,
      hintStyle: text.bodyMedium?.copyWith(
        color: dark ? scheme.onSurfaceVariant : AppColors.textMuted,
      ),
      isDense: true,
      filled: true,
      fillColor: fillColor,
      prefixIcon: prefixIcon,
      prefixIconConstraints: prefixIconConstraints,
      suffixIcon: suffixIcon,
      contentPadding: contentPadding,
      constraints: constraints,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: borderColor, width: 1.0),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: borderColor, width: 1.0),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.primary, width: 1.4),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = theme.textTheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);
    final canvasBg = _canvasBg(theme, dark);
    final topDividerThickness = dark ? 1.0 : AppConstants.hairlineDivider;
    final topDividerColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.45)
        : AppColors.divider.withValues(alpha: 0.7);

    final scaffold = Scaffold(
      backgroundColor: canvasBg,
      appBar: AppBar(
        backgroundColor: canvasBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        leadingWidth: math.max(72.0, minTarget + 20),
        leading: TextButton(
          key: const Key('eventEditCancel'),
          style: TextButton.styleFrom(
            minimumSize: Size(minTarget, minTarget),
            foregroundColor: dark
                ? scheme.onSurfaceVariant
                : AppColors.textSecondary,
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(
            '取消',
            style: text.bodyMedium?.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w500,
              color: dark ? scheme.onSurfaceVariant : AppColors.textSecondary,
            ),
          ),
        ),
        centerTitle: true,
        title: Text(
          _isEvent ? '编辑日程' : '编辑待办',
          style: AppTextStyles.topBarTitle.copyWith(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: dark ? scheme.onSurface : AppColors.titleDark,
          ),
        ),
        actions: <Widget>[
          IconButton(
            key: const Key('itemEditorDuplicateBtn'),
            tooltip: '复制此项',
            style: IconButton.styleFrom(
              minimumSize: Size(40, minTarget),
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            onPressed: _saving ? null : _duplicateItem,
            icon: Icon(
              Icons.copy_all_rounded,
              size: 20,
              color: dark ? scheme.onSurfaceVariant : AppColors.textSecondary,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12, left: 2),
            child: Center(
              child: Semantics(
                button: true,
                label: _saving ? '保存中' : '保存',
                child: InkWell(
                  key: const Key('eventEditSave'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: _saving ? null : () => unawaited(_save()),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: minTarget,
                      minHeight: minTarget,
                    ),
                    child: Center(
                      child: AnimatedContainer(
                        duration: AppMotion.resolve(context, AppMotion.fast),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 7.5,
                        ),
                        decoration: BoxDecoration(
                          color: _saving
                              ? scheme.primary.withValues(alpha: 0.55)
                              : scheme.primary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          _saving ? '保存中…' : '保存',
                          maxLines: 1,
                          style: text.labelLarge?.copyWith(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            height: 1.15,
                            color: scheme.onPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(topDividerThickness),
          child: Container(
            height: topDividerThickness,
            color: topDividerColor,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          key: const Key('eventEditScroll'),
          padding: const EdgeInsets.fromLTRB(
            AppConstants.lg,
            12,
            AppConstants.lg,
            32,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.errorContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        _error!,
                        key: const Key('eventEditError'),
                        style: text.bodyMedium?.copyWith(
                          color: scheme.onErrorContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              _buildCoreCard(theme, text, scheme, minTarget),
              const SizedBox(height: 10),
              _buildScheduleAndCategoryCard(
                theme,
                text,
                scheme,
                minTarget,
              ),
              const SizedBox(height: 10),
              _buildAttributesAndRelationsCard(
                theme,
                text,
                scheme,
                minTarget,
              ),
              const SizedBox(height: 10),
              _buildAttachmentsCard(
                theme,
                text,
                scheme,
                minTarget,
              ),
              const SizedBox(height: 12),
              _buildDeleteCard(text, scheme, dark, minTarget),
            ],
          ),
        ),
      ),
    );

    return PopScope(
      canPop: !_saving,
      child: _swipeRoute != null
          ? scaffold
          : SwipeRightBackScope(
              gestureKey: const Key('itemEditorSwipeArea'),
              enabled: !_saving,
              translateFactor: 0,
              onSwipeBack: () => _save(fromSwipe: true),
              child: scaffold,
            ),
    );
  }

  /// 第 1 层：内容与标识（色标内嵌标题左侧 + 优先级旗帜内嵌标题右侧 + 通透白底备注 + 轻胶囊地点）。
  Widget _buildCoreCard(
    ThemeData theme,
    TextTheme text,
    ColorScheme scheme,
    double minTarget,
  ) {
    final dark = context.isDark;
    final activeColor = Color(_colorArgb);
    final fillColor = dark
        ? Color.lerp(scheme.surfaceContainerHigh, activeColor, 0.25)!
        : AppColors.lightFillFor(activeColor);
    final ringColor = dark
        ? AppColors.selectedBorderFor(activeColor, dark: true)
        : AppColors.lightRingFor(activeColor);
    final innerDivider = _dividerColor(scheme, dark);

    return _EditorCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Tooltip(
                message: '切换颜色',
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    key: const Key('itemEditorColorTrigger'),
                    borderRadius: BorderRadius.circular(10),
                    onTap: _saving
                        ? null
                        : () {
                            unawaited(HapticFeedback.selectionClick());
                            setState(
                              () => _colorPaletteOpen = !_colorPaletteOpen,
                            );
                          },
                    child: AnimatedContainer(
                      duration: AppMotion.resolve(context, AppMotion.fast),
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: fillColor,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _colorPaletteOpen
                              ? AppColors.selectedBorderFor(
                                  activeColor,
                                  dark: dark,
                                )
                              : ringColor,
                          width: _colorPaletteOpen ? 1.8 : 1.0,
                        ),
                      ),
                      child: Center(
                        child: Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: activeColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: const Key('eventEditTitle'),
                  controller: _titleCtrl,
                  enabled: !_saving,
                  minLines: 1,
                  maxLines: 3,
                  cursorColor: scheme.primary,
                  style: text.titleMedium?.copyWith(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                    color: dark ? scheme.onSurface : AppColors.titleDark,
                  ),
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    filled: false,
                    isDense: true,
                    hintText: _isEvent ? '日程标题…' : '待办标题…',
                    hintStyle: text.titleMedium?.copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w500,
                      color: dark ? scheme.onSurfaceVariant : AppColors.textMuted,
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                ),
              ),
              const SizedBox(width: 8),
              _buildPriorityTrigger(scheme, text, minTarget, dark),
            ],
          ),
          AnimatedSize(
            duration: AppMotion.resolve(context, AppMotion.fast),
            curve: AppMotion.emphasized,
            alignment: Alignment.topCenter,
            child: _colorPaletteOpen
                ? Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: dark
                            ? scheme.surfaceContainer
                            : const Color(0xFFF6F8FB),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: dark
                              ? scheme.outlineVariant.withValues(alpha: 0.45)
                              : const Color(0xFFE6EAF0),
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          for (final argb in AppColors.eventPaletteArgb)
                            Expanded(
                              child: Center(
                                child: InkWell(
                                  key: ValueKey<String>('editorColor-$argb'),
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: _saving
                                      ? null
                                      : () {
                                          unawaited(
                                            HapticFeedback.selectionClick(),
                                          );
                                          setState(() {
                                            _colorArgb = argb;
                                            _colorPaletteOpen = false;
                                          });
                                        },
                                  child: SizedBox(
                                    width: 40,
                                    height: 40,
                                    child: Center(
                                      child: AnimatedContainer(
                                        duration: AppMotion.resolve(
                                          context,
                                          AppMotion.fast,
                                        ),
                                        width: _colorArgb == argb ? 30 : 24,
                                        height: _colorArgb == argb ? 30 : 24,
                                        padding: EdgeInsets.all(
                                          _colorArgb == argb ? 2.5 : 0,
                                        ),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: _colorArgb == argb
                                              ? Border.all(
                                                  color: Color(argb),
                                                  width: 2.0,
                                                )
                                              : null,
                                        ),
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: Color(argb),
                                            shape: BoxShape.circle,
                                          ),
                                          child: _colorArgb == argb
                                              ? const Icon(
                                                  Icons.check_rounded,
                                                  size: 13,
                                                  color: Colors.white,
                                                )
                                              : null,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, thickness: 0.8, color: innerDivider),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: SizedBox(
                  width: 36,
                  child: Center(
                    child: Icon(
                      Icons.notes_rounded,
                      size: 18,
                      color: dark
                          ? scheme.onSurfaceVariant
                          : AppColors.textMuted,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: const Key('itemEditorNotes'),
                  controller: _notesCtrl,
                  enabled: !_saving,
                  minLines: 2,
                  maxLines: 5,
                  cursorColor: scheme.primary,
                  style: AppTextStyles.todoBody.copyWith(
                    fontSize: 14.5,
                    height: 1.45,
                    color: dark ? scheme.onSurface : AppColors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    filled: false,
                    isDense: true,
                    hintText: '添加备注…',
                    hintStyle: AppTextStyles.todoBody.copyWith(
                      fontSize: 14.5,
                      color: dark
                          ? scheme.onSurfaceVariant.withValues(alpha: 0.72)
                          : AppColors.textMuted,
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 4),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (!_locationExpanded && _locationCtrl.text.trim().isEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: _EditorPillButton(
                buttonKey: const Key('itemEditorAddLocationBtn'),
                icon: Icons.place_outlined,
                label: '添加地点',
                semanticLabel: '添加地点',
                dark: dark,
                enabled: !_saving,
                onTap: () => setState(() => _locationExpanded = true),
              ),
            )
          else
            TextField(
              key: const Key('itemEditorLocation'),
              controller: _locationCtrl,
              enabled: !_saving,
              style: text.bodyMedium?.copyWith(
                color: dark ? scheme.onSurface : AppColors.textPrimary,
              ),
              decoration: _softFieldDecoration(
                scheme: scheme,
                text: text,
                dark: dark,
                hintText: '输入地点（可选）',
                prefixIcon: Icon(
                  Icons.place_outlined,
                  size: 18,
                  color: scheme.primary,
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 38,
                  minHeight: 38,
                ),
                suffixIcon: IconButton(
                  tooltip: '清空地点',
                  style: IconButton.styleFrom(
                    minimumSize: Size(minTarget, minTarget),
                  ),
                  onPressed: _saving
                      ? null
                      : () => setState(() {
                          _locationCtrl.clear();
                          _locationExpanded = false;
                        }),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: dark
                        ? scheme.onSurfaceVariant
                        : AppColors.textSecondary,
                  ),
                ),
                constraints: BoxConstraints(
                  minHeight: math.max(42.0, minTarget - 4),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 标题行右侧的优先级旗帜触发器，点击就地弹出三档选择菜单。
  Widget _buildPriorityTrigger(
    ColorScheme scheme,
    TextTheme text,
    double minTarget,
    bool dark,
  ) {
    final accent = _priority.accentColor;
    final Color bgColor;
    final Color borderColor;
    final double borderWidth;
    final Color iconColor;

    if (accent == null) {
      bgColor = dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA);
      borderColor = dark
          ? scheme.outlineVariant.withValues(alpha: 0.55)
          : const Color(0xFFE2E8F0);
      borderWidth = 1.0;
      iconColor = dark ? scheme.onSurfaceVariant : AppColors.textSecondary;
    } else if (_priority == ItemPriority.high) {
      bgColor = dark
          ? Color.lerp(scheme.surfaceContainerHigh, accent, 0.28)!
          : accent.withValues(alpha: 0.14);
      borderColor = accent.withValues(alpha: dark ? 0.78 : 0.55);
      borderWidth = 1.4;
      iconColor = accent;
    } else {
      bgColor = dark
          ? Color.lerp(scheme.surfaceContainerHigh, accent, 0.22)!
          : accent.withValues(alpha: 0.12);
      borderColor = accent.withValues(alpha: dark ? 0.60 : 0.42);
      borderWidth = 1.2;
      iconColor = accent;
    }

    return PopupMenuButton<ItemPriority>(
      key: const Key('itemEditorPriorityTrigger'),
      enabled: !_saving,
      tooltip: '优先级：${_priority.label}',
      initialValue: _priority,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      padding: EdgeInsets.zero,
      color: dark ? scheme.surfaceContainerHigh : AppColors.cardSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: dark
              ? scheme.outlineVariant.withValues(alpha: 0.5)
              : const Color(0xFFE6EAF0),
        ),
      ),
      onSelected: (next) {
        unawaited(HapticFeedback.selectionClick());
        setState(() => _priority = next);
      },
      itemBuilder: (context) => <PopupMenuEntry<ItemPriority>>[
        for (final p in ItemPriority.values)
          PopupMenuItem<ItemPriority>(
            key: ValueKey<String>('priority-${p.storageKey}'),
            value: p,
            height: math.max(44.0, minTarget),
            child: Row(
              children: <Widget>[
                Icon(
                  p.flagIcon,
                  size: 18,
                  color: p.accentColor ?? scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    p.label,
                    style: text.bodyMedium?.copyWith(
                      fontWeight: _priority == p
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: _priority == p
                          ? (p.accentColor ?? scheme.primary)
                          : scheme.onSurface,
                    ),
                  ),
                ),
                if (_priority == p) ...<Widget>[
                  const SizedBox(width: 8),
                  Icon(
                    Icons.check_rounded,
                    size: 18,
                    color: p.accentColor ?? scheme.primary,
                  ),
                ],
              ],
            ),
          ),
      ],
      child: AnimatedContainer(
        duration: AppMotion.resolve(context, AppMotion.fast),
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor, width: borderWidth),
        ),
        child: Icon(_priority.flagIcon, size: 19, color: iconColor),
      ),
    );
  }

  /// 第 2 层：时间、归属分类（含页内快选与双向流转）与重复/提醒紧凑行。
  Widget _buildScheduleAndCategoryCard(
    ThemeData theme,
    TextTheme text,
    ColorScheme scheme,
    double minTarget,
  ) {
    return Consumer(
      builder: (context, cardRef, _) {
        final shelfState = cardRef.watch(fileShelfProvider);
        final slots = _isEvent
            ? cardRef.watch(
                eventAxisProvider.select((s) => s.activePeriodSlots),
              )
            : const <PeriodSlot>[];
        if (_isEvent) {
          cardRef.watch(
            eventAxisProvider.select((s) => s.chainDays),
          );
        }
        final durationMinutes = _end.difference(_start).inMinutes;
        final bool hasValidRange =
            _isAllDay || durationMinutes >= AppConstants.minEventMinutes;
        final durLabel = TimeUtils.durationLabel(
          Duration(minutes: math.max(0, durationMinutes)),
        );
        final int allDaySpanDays =
            math.max(
              0,
              TimeUtils.dayStartOf(_end)
                  .difference(TimeUtils.dayStartOf(_start))
                  .inDays,
            ) +
            1;
        final bool sameDay = TimeUtils.isSameDay(_start, _end);

        final String timeSummary;
        if (_isEvent) {
          final String rangeStr;
          if (_isAllDay) {
            rangeStr = sameDay
                ? '${TimeUtils.monthDay(_start)} · 全天日程'
                : '${TimeUtils.monthDay(_start)} – ${TimeUtils.monthDay(_end)} · 全天日程';
          } else {
            rangeStr = sameDay
                ? '${TimeUtils.monthDay(_start)} ${TimeUtils.hhmm(_start)} – ${TimeUtils.hhmm(_end)}'
                : '${TimeUtils.monthDay(_start)} ${TimeUtils.hhmm(_start)} – ${TimeUtils.monthDay(_end)} ${TimeUtils.hhmm(_end)}';
          }
          final axisFlag = _hasExplicitTime ? '已上刻度轴' : '仅日程清单';
          timeSummary = '$rangeStr · $axisFlag';
        } else {
          timeSummary = _todoScheduleEnabled
              ? (sameDay
                    ? '${TimeUtils.monthDay(_start)} ${TimeUtils.hhmm(_start)} – ${TimeUtils.hhmm(_end)}'
                    : '${TimeUtils.monthDay(_start)} ${TimeUtils.hhmm(_start)} → ${TimeUtils.monthDay(_end)} ${TimeUtils.hhmm(_end)}')
              : '未设定起止时间（点击展开）';
        }

        final String? durationBadgeText;
        if (!_isEvent && !_todoScheduleEnabled) {
          durationBadgeText = null;
        } else if (_isAllDay) {
          durationBadgeText = allDaySpanDays > 1 ? '$allDaySpanDays天' : '全天';
        } else if (durationMinutes <= 0) {
          durationBadgeText = '结束过早';
        } else if (durationMinutes < AppConstants.minEventMinutes) {
          durationBadgeText = '不足${AppConstants.minEventMinutes}分';
        } else {
          durationBadgeText = durLabel;
        }

        final PeriodSlot? matchedSlot = _isEvent
            ? EventAxisNotifier.matchPeriodSlotOrNull(_start, slots)
            : null;
        final List<UnifiedFlowNode> unifiedNodes = _isEvent
            ? cardRef
                  .read(eventAxisProvider.notifier)
                  .resolveUnifiedFlowNodes(_start)
            : const <UnifiedFlowNode>[];
        final String? activeUnifiedKey = _isEvent
            ? _resolveActiveUnifiedNodeKey(unifiedNodes, matchedSlot)
            : null;
        final colorStyle = DeckColorStyle.fromStorageKey(
          cardRef.watch(settingsProvider.select((s) => s.deckColorStyle)),
        );
        final dark = context.isDark;
        final innerDivider = _dividerColor(scheme, dark);
        final ShelfTodo? linkedTodo = _findLinkedTodoForCurrentEvent(
          shelfState,
        );
        final List<ShelfFolder> todoBreadcrumb = !_isEvent
            ? shelfState.breadcrumbPath(_folderId)
            : const <ShelfFolder>[];
        final Color? folderAccent = todoBreadcrumb.isNotEmpty
            ? Color(todoBreadcrumb.last.colorArgb)
            : null;
        final success = dark
            ? const Color(0xFF34D399)
            : const Color(0xFF059669);

        return _buildScheduleAndCategoryCardBody(
          text: text,
          scheme: scheme,
          minTarget: minTarget,
          dark: dark,
          innerDivider: innerDivider,
          timeSummary: timeSummary,
          durationBadgeText: durationBadgeText,
          hasValidRange: hasValidRange,
          allowTriggerUnbind: slots.isEmpty,
          unifiedNodes: unifiedNodes,
          activeUnifiedKey: activeUnifiedKey,
          colorStyle: colorStyle,
          linkedTodo: linkedTodo,
          todoBreadcrumb: todoBreadcrumb,
          folderAccent: folderAccent,
          success: success,
          shelfState: shelfState,
        );
      },
    );
  }

  Widget _buildScheduleAndCategoryCardBody({
    required TextTheme text,
    required ColorScheme scheme,
    required double minTarget,
    required bool dark,
    required Color innerDivider,
    required String timeSummary,
    required String? durationBadgeText,
    required bool hasValidRange,
    required bool allowTriggerUnbind,
    required List<UnifiedFlowNode> unifiedNodes,
    required String? activeUnifiedKey,
    required DeckColorStyle colorStyle,
    required ShelfTodo? linkedTodo,
    required List<ShelfFolder> todoBreadcrumb,
    required Color? folderAccent,
    required Color success,
    required FileShelfState shelfState,
  }) {

    return _EditorCard(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            key: const Key('itemEditorTimeAccordionBtn'),
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              unawaited(HapticFeedback.selectionClick());
              setState(() => _timeAccordionOpen = !_timeAccordionOpen);
            },
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: minTarget),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: <Widget>[
                    _EditorRowIconBadge(
                      icon: Icons.schedule_rounded,
                      color: scheme.primary,
                      dark: dark,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Text(
                            '时间与时长',
                            style: AppTextStyles.todoBody.copyWith(
                              fontWeight: FontWeight.w600,
                              color: dark
                                  ? scheme.onSurface
                                  : AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            timeSummary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.metaText.copyWith(
                              color: dark
                                  ? scheme.onSurfaceVariant
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (durationBadgeText != null) ...<Widget>[
                      const SizedBox(width: 8),
                      Container(
                        key: const Key('itemEditorDurationBadge'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: hasValidRange
                              ? (dark
                                    ? AppColors.primaryDarkTheme.withValues(
                                        alpha: 0.22,
                                      )
                                    : AppColors.primaryContainer)
                              : scheme.errorContainer,
                          borderRadius: BorderRadius.circular(999),
                          border: hasValidRange
                              ? Border.all(
                                  color: dark
                                      ? AppColors.primaryDarkTheme.withValues(
                                          alpha: 0.40,
                                        )
                                      : const Color(0xFFD2E3FC),
                                )
                              : null,
                        ),
                        child: Text(
                          durationBadgeText,
                          style: text.labelSmall?.copyWith(
                            fontSize: 11.5,
                            color: hasValidRange
                                ? (dark
                                      ? AppColors.primaryDarkTheme
                                      : AppColors.onPrimaryContainer)
                                : scheme.onErrorContainer,
                            fontWeight: FontWeight.w600,
                            fontFeatures: AppTextStyles.tabularFigures,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      duration: AppMotion.resolve(context, AppMotion.fast),
                      turns: _timeAccordionOpen ? 0.5 : 0.0,
                      child: Icon(
                        Icons.expand_more_rounded,
                        size: 20,
                        color: dark
                            ? scheme.onSurfaceVariant
                            : AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: AppMotion.resolve(context, AppMotion.fast),
            curve: AppMotion.emphasized,
            alignment: Alignment.topCenter,
            child: _timeAccordionOpen
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Divider(
                          height: 1,
                          thickness: 0.8,
                          color: innerDivider,
                        ),
                      ),
                      if (_isEvent)
                        SwitchListTile(
                          key: const Key('itemEditorAllDaySwitch'),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(
                            '全天日程',
                            style: AppTextStyles.todoBody.copyWith(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: dark
                                  ? scheme.onSurface
                                  : AppColors.textPrimary,
                            ),
                          ),
                          value: _isAllDay,
                          onChanged: _saving
                              ? null
                              : (v) => setState(() => _isAllDay = v),
                        ),
                      const SizedBox(height: 6),
                      _buildTimeEndpointSection(
                        isStart: true,
                        value: _start,
                        text: text,
                        scheme: scheme,
                        dark: dark,
                        minTarget: minTarget,
                        isInvalid: false,
                      ),
                      const SizedBox(height: 12),
                      _buildTimeEndpointSection(
                        isStart: false,
                        value: _end,
                        text: text,
                        scheme: scheme,
                        dark: dark,
                        minTarget: minTarget,
                        isInvalid:
                            (_isEvent || _todoScheduleEnabled) &&
                            !hasValidRange,
                      ),
                      if (!_isAllDay) ...<Widget>[
                        const SizedBox(height: 14),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: <Widget>[
                              Text(
                                '快捷时长',
                                style: text.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: dark
                                      ? scheme.onSurfaceVariant
                                      : AppColors.textSecondary,
                                ),
                              ),
                              const Spacer(),
                              if (!_isEvent && _todoScheduleEnabled)
                                InkWell(
                                  key: const Key('itemEditorClearTodoTimeBtn'),
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: _saving
                                      ? null
                                      : () {
                                          unawaited(
                                            HapticFeedback.selectionClick(),
                                          );
                                          setState(() {
                                            _todoScheduleEnabled = false;
                                            _error = null;
                                          });
                                        },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    child: Text(
                                      '清除时间',
                                      style: text.labelMedium?.copyWith(
                                        color: dark
                                            ? scheme.onSurfaceVariant
                                            : AppColors.textSecondary,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Row(
                          children: <Widget>[
                            for (
                              int i = 0;
                              i < _quickDurations.length;
                              i++
                            ) ...<Widget>[
                              if (i > 0) const SizedBox(width: 6),
                              Expanded(
                                child: _TimeQuickButton(
                                  key: ValueKey<String>(
                                    'editorDuration-${_quickDurations[i]}',
                                  ),
                                  label: TimeUtils.durationLabel(
                                    Duration(minutes: _quickDurations[i]),
                                  ),
                                  semanticLabel:
                                      '设为时长 ${TimeUtils.durationLabel(Duration(minutes: _quickDurations[i]))}',
                                  selected:
                                      (_isEvent || _todoScheduleEnabled) &&
                                      _end.difference(_start).inMinutes ==
                                          _quickDurations[i],
                                  dark: dark,
                                  enabled: !_saving,
                                  onTap: () {
                                    unawaited(
                                      HapticFeedback.selectionClick(),
                                    );
                                    _applyQuickDuration(_quickDurations[i]);
                                  },
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                      if (_isEvent) ...<Widget>[
                        const SizedBox(height: 6),
                        SwitchListTile(
                          key: const Key('itemEditorExplicitTimeSwitch'),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(
                            '设定具体时刻（显示在刻度轴）',
                            style: AppTextStyles.todoBody.copyWith(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: dark
                                  ? scheme.onSurface
                                  : AppColors.textPrimary,
                            ),
                          ),
                          subtitle: Text(
                            '关闭时仅留在日程清单',
                            style: AppTextStyles.metaText.copyWith(
                              fontSize: 12,
                              color: dark
                                  ? scheme.onSurfaceVariant
                                  : AppColors.textSecondary,
                            ),
                          ),
                          value: _hasExplicitTime,
                          onChanged: _saving ? null : _toggleExplicitTime,
                        ),
                      ],
                    ],
                  )
                : const SizedBox.shrink(),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, thickness: 0.8, color: innerDivider),
          ),
          if (_isEvent) ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '归属节点',
                style: text.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: dark
                      ? scheme.onSurfaceVariant
                      : AppColors.textSecondary,
                ),
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final node in unifiedNodes)
                  _UnifiedNodeQuickChip(
                    key: ValueKey<String>(
                      node.isPeriod
                          ? 'editorQuickSlot-${node.id}'
                          : 'editorQuickNode-${node.id}',
                    ),
                    label: node.title,
                    icon: periodSlotIconAt(node.iconIndex),
                    accentColor: Color(node.colorArgb),
                    colorStyle: colorStyle,
                    selected: activeUnifiedKey == node.nodeKey,
                    dark: dark,
                    onTap: _saving
                        ? null
                        : () => _selectUnifiedNode(
                              node,
                              allowUnbind: allowTriggerUnbind,
                            ),
                  ),
                _UnifiedNodeAddChip(
                  key: const Key('editorQuickAddTriggerBtn'),
                  onTap: _saving ? null : _createNodeInline,
                ),
              ],
            ),
          ] else ...<Widget>[
            InkWell(
              key: const Key('itemEditorCategoryTile'),
              borderRadius: BorderRadius.circular(10),
              onTap: _saving ? null : _pickTodoFolderSheet,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: minTarget),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: <Widget>[
                      _EditorRowIconBadge(
                        icon: folderAccent != null
                            ? Icons.folder_rounded
                            : Icons.folder_outlined,
                        color: folderAccent ?? scheme.primary,
                        dark: dark,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            Text(
                              '分类（移动）',
                              style: AppTextStyles.todoBody.copyWith(
                                fontWeight: FontWeight.w600,
                                color: dark
                                    ? scheme.onSurface
                                    : AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: <Widget>[
                                if (folderAccent != null) ...<Widget>[
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: folderAccent,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                ],
                                Expanded(
                                  child: Text(
                                    _formatFolderBreadcrumb(
                                      shelfState,
                                      _folderId,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.metaText.copyWith(
                                      color: dark
                                          ? scheme.onSurfaceVariant
                                          : AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '移动',
                        style: text.labelMedium?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: dark
                            ? scheme.onSurfaceVariant
                            : AppColors.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            _EditorSoftActionBar(
              buttonKey: const Key('itemEditorScheduleTodayBtn'),
              icon: Icons.event_available_rounded,
              label: _linkedEvent != null
                  ? '已排入 · ${TimeUtils.monthDay(_linkedEvent!.startTime)} ${TimeUtils.hhmm(_linkedEvent!.startTime)}（点击更新）'
                  : '排入时间轴',
              bgColor: _linkedEvent != null
                  ? (dark
                        ? success.withValues(alpha: 0.18)
                        : const Color(0xFFE4F6EE))
                  : (dark
                        ? AppColors.primaryDarkTheme.withValues(alpha: 0.20)
                        : AppColors.primaryContainer),
              borderColor: _linkedEvent != null
                  ? (dark
                        ? success.withValues(alpha: 0.36)
                        : const Color(0xFFBCE6D3))
                  : (dark
                        ? AppColors.primaryDarkTheme.withValues(alpha: 0.38)
                        : const Color(0xFFD2E3FC)),
              fgColor: _linkedEvent != null
                  ? success
                  : (dark
                        ? AppColors.primaryDarkTheme
                        : AppColors.onPrimaryContainer),
              minHeight: math.max(44.0, minTarget - 4),
              enabled: !_saving,
              onTap: () => unawaited(_scheduleTodoToday()),
            ),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, thickness: 0.8, color: innerDivider),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _EditorPillButton(
                buttonKey: const Key('itemEditorRepeatTile'),
                icon: Icons.repeat_rounded,
                label: _repeatRule == RepeatRule.none
                    ? '重复'
                    : _repeatRule.label,
                semanticLabel: '重复：${_repeatRule.label}',
                active: _repeatRule != RepeatRule.none,
                trailingIcon: Icons.expand_more_rounded,
                dark: dark,
                enabled: !_saving,
                onTap: () => unawaited(_pickRepeatSheet()),
              ),
              _EditorPillButton(
                buttonKey: const Key('itemEditorReminderTile'),
                icon: _reminder == ReminderOption.none
                    ? Icons.notifications_none_rounded
                    : Icons.notifications_active_rounded,
                label: _reminder == ReminderOption.none
                    ? '提醒'
                    : _reminder.label,
                semanticLabel: '提醒：${_reminder.label}',
                active: _reminder != ReminderOption.none,
                trailingIcon: Icons.expand_more_rounded,
                dark: dark,
                enabled: !_saving,
                onTap: () => unawaited(_pickReminderSheet()),
              ),
              if (_isEvent) ...<Widget>[
                if (linkedTodo != null)
                  _EditorPillButton(
                    buttonKey: const Key('editorChangeLinkedFolderBtn'),
                    icon: Icons.folder_shared_outlined,
                    label: _formatFolderBreadcrumb(
                      shelfState,
                      linkedTodo.folderId,
                    ),
                    semanticLabel:
                        '已关联文件栏：${_formatFolderBreadcrumb(shelfState, linkedTodo.folderId)}',
                    active: true,
                    trailingIcon: Icons.expand_more_rounded,
                    dark: dark,
                    enabled: !_saving,
                    onTap: () => unawaited(_changeLinkedTodoFolder()),
                  )
                else ...<Widget>[
                  _EditorPillButton(
                    buttonKey: const Key('editorCopyEventToShelfBtn'),
                    icon: Icons.bookmark_add_outlined,
                    label: '另存到文件栏',
                    semanticLabel: '另存一份到文件栏',
                    dark: dark,
                    enabled: !_saving,
                    onTap: () => unawaited(_copyEventToShelf()),
                  ),
                  _EditorPillButton(
                    buttonKey: const Key('editorMoveEventToShelfBtn'),
                    icon: Icons.drive_file_move_outline,
                    label: '移入文件栏',
                    semanticLabel: '移入文件栏转为待办',
                    dark: dark,
                    enabled: !_saving,
                    onTap: () => unawaited(_moveEventToShelf()),
                  ),
                ],
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// 参照极简时间记录器布局、按本软件 Material 3 浅/暗色规范构建的单端时间块：
  /// 上方为带「开始/结束」角标的日期+时刻大号显示条（日期与时刻分区可点），
  /// 下方紧贴 7 枚等宽微调按钮（-30/-5/-1/+1/+5/+30/现在；全天模式切换为按天微调）。
  Widget _buildTimeEndpointSection({
    required bool isStart,
    required DateTime value,
    required TextTheme text,
    required ColorScheme scheme,
    required bool dark,
    required double minTarget,
    required bool isInvalid,
  }) {
    final prefix = isStart ? '开始' : '结束';
    final name = isStart ? 'Start' : 'End';
    final nowYear = DateTime.now().year;
    final dateText = value.year == nowYear
        ? TimeUtils.monthDay(value)
        : '${value.year}年${value.month}月${value.day}日';
    final weekdayShort = _weekdayShortNames[value.weekday - 1];
    final timeText = TimeUtils.hhmm(value);

    final boxBg = dark ? scheme.surfaceContainer : const Color(0xFFF6F8FB);
    final boxBorder = isInvalid
        ? scheme.error.withValues(alpha: dark ? 0.85 : 0.75)
        : (dark
              ? scheme.outlineVariant.withValues(alpha: 0.55)
              : const Color(0xFFE6EAF0));
    final tagBg = dark ? scheme.surfaceContainerHigh : AppColors.cardSurface;
    final tagBorder = dark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : const Color(0xFFE2E8F0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Material(
          color: boxBg,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _saving
                ? null
                : () => _isAllDay ? _pickDate(isStart) : _pickTime(isStart),
            child: Container(
              constraints: BoxConstraints(minHeight: math.max(52.0, minTarget)),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: boxBorder,
                  width: isInvalid ? 1.4 : 1.0,
                ),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final rightBalance = constraints.maxWidth >= 300
                      ? 52.0
                      : (constraints.maxWidth >= 260 ? 32.0 : 8.0);
                  return Row(
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: tagBg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: tagBorder),
                          ),
                          child: Text(
                            prefix,
                            style: text.labelMedium?.copyWith(
                              color: isInvalid
                                  ? scheme.error
                                  : (dark
                                        ? scheme.onSurfaceVariant
                                        : AppColors.textSecondary),
                              fontWeight: FontWeight.w600,
                              height: 1.1,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: <Widget>[
                                Tooltip(
                                  message: '选择$prefix日期',
                                  child: InkWell(
                                    key: Key('eventEdit${name}Date'),
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: _saving
                                        ? null
                                        : () => _pickDate(isStart),
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        minWidth: minTarget,
                                        minHeight: minTarget,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 6,
                                        ),
                                        child: Center(
                                          child: Text(
                                            _isAllDay
                                                ? '$dateText $weekdayShort'
                                                : dateText,
                                            style: text.titleSmall?.copyWith(
                                              fontSize: _isAllDay ? 16 : 15,
                                              fontWeight: FontWeight.w600,
                                              color: scheme.primary,
                                              fontFeatures:
                                                  AppTextStyles.tabularFigures,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (!_isAllDay)
                                  Tooltip(
                                    message: '选择$prefix时间',
                                    child: InkWell(
                                      key: Key('eventEdit${name}Time'),
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: _saving
                                          ? null
                                          : () => _pickTime(isStart),
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          minWidth: minTarget,
                                          minHeight: minTarget,
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 6,
                                          ),
                                          child: Center(
                                            child: Text(
                                              timeText,
                                              style: text.headlineSmall
                                                  ?.copyWith(
                                                    fontSize: 22,
                                                    fontWeight: FontWeight.w700,
                                                    letterSpacing: 0.4,
                                                    color: isInvalid
                                                        ? scheme.error
                                                        : (dark
                                                              ? scheme.onSurface
                                                              : AppColors
                                                                    .titleDark),
                                                    fontFeatures: AppTextStyles
                                                        .tabularFigures,
                                                  ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      SizedBox(width: rightBalance),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        if (_isAllDay)
          Row(
            children: <Widget>[
              for (int i = 0; i < _dayNudgeDeltas.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(width: 5),
                Expanded(
                  flex: 10,
                  child: _TimeQuickButton(
                    key: ValueKey<String>(
                      'eventEdit${name}DayNudge-${_dayNudgeDeltas[i]}',
                    ),
                    label:
                        '${_dayNudgeDeltas[i] > 0 ? '+' : ''}${_dayNudgeDeltas[i]}天',
                    semanticLabel:
                        '$prefix日期${_dayNudgeDeltas[i] > 0 ? '延后' : '提前'}${_dayNudgeDeltas[i].abs()}天',
                    dark: dark,
                    enabled: !_saving,
                    onTap: () => _nudgeAllDayEndpoint(
                      isStart: isStart,
                      deltaDays: _dayNudgeDeltas[i],
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 5),
              Expanded(
                flex: 12,
                child: _TimeQuickButton(
                  key: Key('eventEdit${name}Today'),
                  label: '今天',
                  semanticLabel: '将$prefix日期设为今天',
                  accent: true,
                  dark: dark,
                  enabled: !_saving,
                  onTap: () => _setAllDayEndpointToday(isStart: isStart),
                ),
              ),
            ],
          )
        else
          Row(
            children: <Widget>[
              for (int i = 0; i < _minuteNudgeDeltas.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(width: 4),
                Expanded(
                  flex: _minuteNudgeDeltas[i].abs() >= 30 ? 13 : 10,
                  child: _TimeQuickButton(
                    key: ValueKey<String>(
                      'eventEdit${name}Nudge-${_minuteNudgeDeltas[i]}',
                    ),
                    label:
                        '${_minuteNudgeDeltas[i] > 0 ? '+' : ''}${_minuteNudgeDeltas[i]}',
                    semanticLabel:
                        '$prefix时间${_minuteNudgeDeltas[i] > 0 ? '加' : '减'}${_minuteNudgeDeltas[i].abs()}分钟',
                    dark: dark,
                    enabled: !_saving,
                    onTap: () => _nudgeEndpoint(
                      isStart: isStart,
                      deltaMinutes: _minuteNudgeDeltas[i],
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 4),
              Expanded(
                flex: 16,
                child: _TimeQuickButton(
                  key: Key('eventEdit${name}Now'),
                  label: '现在',
                  semanticLabel: '将$prefix时间设为现在',
                  accent: true,
                  dark: dark,
                  enabled: !_saving,
                  onTap: () => _setEndpointToNow(isStart: isStart),
                ),
              ),
            ],
          ),
      ],
    );
  }

  /// 标签编辑区：
  /// - 顶部展示已选标签（点击 × 移除并自动置顶回历史便于误删恢复）；
  /// - 常驻轻盈输入框：点击直接聚焦输入，输入时实时全库检索相关历史标签并高亮匹配词；
  /// - 未输入时下方默认展示最近用过的若干历史标签（一键点选），超出部分支持点开全部可选。
  Widget _buildTagSection({
    required TextTheme text,
    required ColorScheme scheme,
    required double minTarget,
    required List<String> persistedTags,
  }) {
    final dark = context.isDark;
    final allHistory = _mergedHistoryTags(persistedTags);
    final availableHistory = allHistory
        .where((t) => !_tags.contains(t))
        .toList(growable: false);
    final hasMoreHistory = availableHistory.length > _tagPreviewLimit;

    return ListenableBuilder(
      listenable: _tagInputListenable,
      builder: (context, _) {
        final rawInput = _tagCtrl.text;
        final hasRawInput = rawInput.trim().isNotEmpty;
        final cleanQuery = _normalizeTagInput(rawInput);
        final isFocused = _tagFocusNode.hasFocus;
        final alreadySelected =
            cleanQuery.isNotEmpty && _tags.contains(cleanQuery);
        final matchedHistory = _searchRelatedTags(availableHistory, cleanQuery);
        final exactInMatched =
            cleanQuery.isNotEmpty && matchedHistory.contains(cleanQuery);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  '标签',
                  style: text.labelMedium?.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: dark
                        ? scheme.onSurfaceVariant
                        : AppColors.textSecondary,
                  ),
                ),
                if (_tags.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: dark
                          ? AppColors.primaryDarkTheme.withValues(alpha: 0.20)
                          : AppColors.primaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${_tags.length}',
                      style: text.labelSmall?.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: dark
                            ? AppColors.primaryDarkTheme
                            : AppColors.onPrimaryContainer,
                        fontFeatures: AppTextStyles.tabularFigures,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                if (cleanQuery.isEmpty && hasMoreHistory)
                  InkWell(
                    key: const Key('itemEditorToggleTagsBtn'),
                    borderRadius: BorderRadius.circular(999),
                    onTap: _saving
                        ? null
                        : () => setState(
                            () => _tagHistoryExpanded = !_tagHistoryExpanded,
                          ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            _tagHistoryExpanded
                                ? '收起'
                                : '全部 (${availableHistory.length})',
                            style: text.labelMedium?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            _tagHistoryExpanded
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            size: 16,
                            color: scheme.primary,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (_tags.isNotEmpty) ...<Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  for (final tag in _tags)
                    _EditorTagPill(
                      key: ValueKey<String>('editorTag-$tag'),
                      label: '#$tag',
                      selected: true,
                      dark: dark,
                      enabled: !_saving,
                      deleteTooltip: '移除标签 #$tag',
                      onDeleted: () => _removeTag(tag),
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const Key('itemEditorTagInput'),
                    controller: _tagCtrl,
                    focusNode: _tagFocusNode,
                    enabled: !_saving,
                    style: text.bodyMedium?.copyWith(
                      color: dark ? scheme.onSurface : AppColors.textPrimary,
                    ),
                    textInputAction: TextInputAction.done,
                    scrollPadding: const EdgeInsets.only(bottom: 160),
                    decoration: _softFieldDecoration(
                      scheme: scheme,
                      text: text,
                      dark: dark,
                      hintText: isFocused ? '输入新标签或检索历史…' : '添加标签',
                      activeFill: isFocused,
                      prefixIcon: Icon(
                        hasRawInput ? Icons.search_rounded : Icons.add_rounded,
                        size: 18,
                        color: scheme.primary,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 38,
                        minHeight: 38,
                      ),
                      suffixIcon: hasRawInput
                          ? IconButton(
                              key: const Key('itemEditorClearTagInputBtn'),
                              tooltip: '清空输入',
                              onPressed: _saving ? null : _tagCtrl.clear,
                              icon: Icon(
                                Icons.close_rounded,
                                size: 17,
                                color: dark
                                    ? scheme.onSurfaceVariant
                                    : AppColors.textSecondary,
                              ),
                            )
                          : null,
                      constraints: BoxConstraints(
                        minHeight: math.max(42.0, minTarget - 4),
                      ),
                    ),
                    onSubmitted: (_) => _addTagFromInput(),
                  ),
                ),
                if (cleanQuery.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 8),
                  Material(
                    color: (_saving || alreadySelected)
                        ? (dark
                              ? scheme.surfaceContainerHigh
                              : const Color(0xFFF3F6FA))
                        : (dark
                              ? AppColors.primaryDarkTheme.withValues(
                                  alpha: 0.22,
                                )
                              : AppColors.primaryContainer),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        color: (_saving || alreadySelected)
                            ? (dark
                                  ? scheme.outlineVariant.withValues(alpha: 0.5)
                                  : const Color(0xFFE2E8F0))
                            : (dark
                                  ? AppColors.primaryDarkTheme.withValues(
                                      alpha: 0.40,
                                    )
                                  : const Color(0xFFD2E3FC)),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const Key('itemEditorAddTagBtn'),
                      onTap: (_saving || alreadySelected)
                          ? null
                          : _addTagFromInput,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: minTarget,
                          minHeight: math.max(42.0, minTarget - 4),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Center(
                            child: Text(
                              alreadySelected ? '已添加' : '添加',
                              style: text.labelLarge?.copyWith(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: (_saving || alreadySelected)
                                    ? (dark
                                          ? scheme.onSurfaceVariant
                                          : AppColors.textMuted)
                                    : (dark
                                          ? AppColors.primaryDarkTheme
                                          : AppColors.onPrimaryContainer),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (cleanQuery.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              _buildTagSearchPanel(
                text: text,
                scheme: scheme,
                dark: dark,
                minTarget: minTarget,
                cleanQuery: cleanQuery,
                matchedHistory: matchedHistory,
                alreadySelected: alreadySelected,
                exactInMatched: exactInMatched,
              ),
            ] else if (availableHistory.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Icon(
                    Icons.history_rounded,
                    size: 14,
                    color: dark
                        ? scheme.onSurfaceVariant
                        : AppColors.textSecondary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _tagHistoryExpanded
                        ? '全部历史标签（${availableHistory.length}）'
                        : '最近用过',
                    style: text.labelSmall?.copyWith(
                      color: dark
                          ? scheme.onSurfaceVariant
                          : AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_tagHistoryExpanded && hasMoreHistory)
                Container(
                  key: const Key('itemEditorTagHistoryExpandedPanel'),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: dark
                        ? scheme.surfaceContainer
                        : const Color(0xFFF6F8FB),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: dark
                          ? scheme.outlineVariant.withValues(alpha: 0.45)
                          : const Color(0xFFE6EAF0),
                    ),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 176),
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          for (final tag in availableHistory)
                            _buildHistoryTagChip(tag: tag, dark: dark),
                        ],
                      ),
                    ),
                  ),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    for (final tag in availableHistory.take(_tagPreviewLimit))
                      _buildHistoryTagChip(tag: tag, dark: dark),
                    if (hasMoreHistory)
                      _EditorPillButton(
                        buttonKey: const Key('itemEditorExpandMoreTagsBtn'),
                        icon: Icons.expand_more_rounded,
                        label:
                            '更多 (+${availableHistory.length - _tagPreviewLimit})',
                        semanticLabel:
                            '展开更多历史标签，共${availableHistory.length - _tagPreviewLimit}个',
                        active: true,
                        dark: dark,
                        enabled: !_saving,
                        onTap: () => setState(() => _tagHistoryExpanded = true),
                      ),
                  ],
                ),
            ],
          ],
        );
      },
    );
  }

  /// 历史待选标签胶囊（浅灰轻量化视觉，与上方主题色已选标签区分）。
  Widget _buildHistoryTagChip({
    required String tag,
    required bool dark,
  }) {
    return _EditorTagPill(
      key: ValueKey<String>('editorHistoryTag-$tag'),
      label: tag,
      leadingIcon: Icons.add_rounded,
      selected: false,
      dark: dark,
      enabled: !_saving,
      onTap: () => _selectTag(tag),
    );
  }

  /// 输入时实时展示的检索结果与新建标签面板。
  Widget _buildTagSearchPanel({
    required TextTheme text,
    required ColorScheme scheme,
    required bool dark,
    required double minTarget,
    required String cleanQuery,
    required List<String> matchedHistory,
    required bool alreadySelected,
    required bool exactInMatched,
  }) {
    final rowHeight = math.max(44.0, minTarget - 2);
    final showCreateRow = !alreadySelected && !exactInMatched;

    return Container(
      key: const Key('itemEditorTagSearchPanel'),
      decoration: BoxDecoration(
        color: dark ? scheme.surfaceContainer : const Color(0xFFF6F8FB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: dark
              ? AppColors.primaryDarkTheme.withValues(alpha: 0.42)
              : const Color(0xFFD2E3FC),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 224),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (matchedHistory.isNotEmpty) ...<Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Text(
                    '相关历史标签（${matchedHistory.length}）',
                    style: text.labelSmall?.copyWith(
                      color: dark
                          ? scheme.onSurfaceVariant
                          : AppColors.textSecondary,
                    ),
                  ),
                ),
                for (int i = 0; i < matchedHistory.length; i++) ...<Widget>[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: 12,
                      endIndent: 12,
                      color: _dividerColor(scheme, dark),
                    ),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: ValueKey<String>(
                        'editorTagSuggestion-${matchedHistory[i]}',
                      ),
                      onTap: _saving
                          ? null
                          : () => _selectTag(
                              matchedHistory[i],
                              clearInput: true,
                            ),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: rowHeight),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                Icons.tag_rounded,
                                size: 16,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _buildHighlightedTagText(
                                  tag: matchedHistory[i],
                                  query: cleanQuery,
                                  text: text,
                                  scheme: scheme,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Icon(
                                Icons.add_rounded,
                                size: 18,
                                color: scheme.primary,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
              if (showCreateRow) ...<Widget>[
                if (matchedHistory.isNotEmpty)
                  Divider(height: 1, color: _dividerColor(scheme, dark)),
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: const Key('itemEditorCreateTagSuggestion'),
                    onTap: _saving ? null : _addTagFromInput,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: rowHeight),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.add_circle_outline_rounded,
                              size: 18,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text.rich(
                                TextSpan(
                                  style: text.bodyMedium?.copyWith(
                                    color: scheme.onSurface,
                                  ),
                                  children: <InlineSpan>[
                                    const TextSpan(text: '新建标签 '),
                                    TextSpan(
                                      text: '#$cleanQuery',
                                      style: TextStyle(
                                        color: scheme.primary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              if (alreadySelected) ...<Widget>[
                if (matchedHistory.isNotEmpty)
                  Divider(height: 1, color: _dividerColor(scheme, dark)),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.check_circle_outline_rounded,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '标签 #$cleanQuery 已在当前事项中',
                          style: text.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 高亮检索命中的所有片段（大小写不敏感）。
  Widget _buildHighlightedTagText({
    required String tag,
    required String query,
    required TextTheme text,
    required ColorScheme scheme,
  }) {
    final baseStyle = text.bodyMedium?.copyWith(color: scheme.onSurface);
    final highlightStyle = baseStyle?.copyWith(
      color: scheme.primary,
      fontWeight: FontWeight.w700,
    );
    final lowerTag = tag.toLowerCase();
    final lowerQuery = query.toLowerCase();
    if (lowerQuery.isEmpty) {
      return Text(
        tag,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: baseStyle,
      );
    }

    final spans = <TextSpan>[];
    var cursor = 0;
    while (cursor < tag.length) {
      final hit = lowerTag.indexOf(lowerQuery, cursor);
      if (hit < 0) {
        spans.add(TextSpan(text: tag.substring(cursor)));
        break;
      }
      if (hit > cursor) {
        spans.add(TextSpan(text: tag.substring(cursor, hit)));
      }
      final end = hit + lowerQuery.length;
      spans.add(
        TextSpan(text: tag.substring(hit, end), style: highlightStyle),
      );
      cursor = end;
    }

    return Text.rich(
      TextSpan(style: baseStyle, children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  /// 第 3 层：属性与关联（标签直输/历史快选/实时检索 + 前置/后续关联）。
  Widget _buildAttributesAndRelationsCard(
    ThemeData theme,
    TextTheme text,
    ColorScheme scheme,
    double minTarget,
  ) {
    final hasRelations = _predecessors.isNotEmpty || _successors.isNotEmpty;
    final hasEventRelations =
        _predecessors.any(ItemRef.isEvent) || _successors.any(ItemRef.isEvent);
    final dark = context.isDark;
    final innerDivider = _dividerColor(scheme, dark);

    return _EditorCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Consumer(
            builder: (_, tagRef, _) {
              final persistedTags = tagRef.watch(
                itemMetaProvider.select((s) => s.allTags),
              );
              return _buildTagSection(
                text: text,
                scheme: scheme,
                minTarget: minTarget,
                persistedTags: persistedTags,
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, thickness: 0.8, color: innerDivider),
          ),
          if (!hasRelations)
            InkWell(
              key: const Key('itemEditorRelationSummaryTile'),
              borderRadius: BorderRadius.circular(10),
              onTap: _saving ? null : () => _pickRelation(isPredecessor: true),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: minTarget),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: <Widget>[
                      _EditorRowIconBadge(
                        icon: Icons.account_tree_outlined,
                        color: dark
                            ? scheme.onSurfaceVariant
                            : AppColors.textSecondary,
                        neutral: true,
                        dark: dark,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '前置 / 后续关联',
                          style: AppTextStyles.todoBody.copyWith(
                            fontWeight: FontWeight.w600,
                            color: dark
                                ? scheme.onSurface
                                : AppColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '未关联',
                        style: AppTextStyles.metaText.copyWith(
                          color: dark
                              ? scheme.onSurfaceVariant
                              : AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: dark
                            ? scheme.onSurfaceVariant
                            : AppColors.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            )
          else ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '前置 / 后续关联',
                style: text.labelMedium?.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: dark
                      ? scheme.onSurfaceVariant
                      : AppColors.textSecondary,
                ),
              ),
            ),
            Consumer(
              builder: (_, relRef, _) {
                final dayEvents = hasEventRelations
                    ? relRef
                          .watch(
                            eventsProvider(
                              TimeUtils.dayStartOf(
                                _isEvent
                                    ? _start
                                    : relRef.watch(currentDateProvider),
                              ),
                            ),
                          )
                          .value
                    : null;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final refKey in _predecessors)
                      _EditorTagPill(
                        key: ValueKey<String>('editorPred-$refKey'),
                        leadingIcon: Icons.arrow_upward_rounded,
                        label:
                            '前置: ${_resolveRefTitle(refKey, dayEvents: dayEvents)}',
                        selected: true,
                        dark: dark,
                        enabled: !_saving,
                        onDeleted: () =>
                            setState(() => _predecessors.remove(refKey)),
                      ),
                    for (final refKey in _successors)
                      _EditorTagPill(
                        key: ValueKey<String>('editorSucc-$refKey'),
                        leadingIcon: Icons.arrow_downward_rounded,
                        label:
                            '后续: ${_resolveRefTitle(refKey, dayEvents: dayEvents)}',
                        selected: true,
                        dark: dark,
                        enabled: !_saving,
                        onDeleted: () =>
                            setState(() => _successors.remove(refKey)),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                _EditorPillButton(
                  buttonKey: const Key('itemEditorAddPredecessorBtn'),
                  icon: Icons.link_rounded,
                  label: '添加前置',
                  semanticLabel: '添加前置事项',
                  dark: dark,
                  enabled: !_saving,
                  onTap: () => unawaited(_pickRelation(isPredecessor: true)),
                ),
                _EditorPillButton(
                  buttonKey: const Key('itemEditorAddSuccessorBtn'),
                  icon: Icons.subdirectory_arrow_right_rounded,
                  label: '添加后续',
                  semanticLabel: '添加后续事项',
                  dark: dark,
                  enabled: !_saving,
                  onTap: () => unawaited(_pickRelation(isPredecessor: false)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 第 4 层：附件卡片（链接列表、图片网格、并排双等宽轻操作按钮）。
  Widget _buildAttachmentsCard(
    ThemeData theme,
    TextTheme text,
    ColorScheme scheme,
    double minTarget,
  ) {
    final dark = context.isDark;
    final innerDivider = _dividerColor(scheme, dark);
    final actionBg = dark
        ? scheme.surfaceContainerHigh
        : const Color(0xFFF3F6FA);
    final actionBorder = dark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : const Color(0xFFE2E8F0);
    final actionFg = dark ? scheme.onSurface : AppColors.textPrimary;

    return _EditorCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_links.isNotEmpty) ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '链接附件',
                style: text.labelMedium?.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: dark
                      ? scheme.onSurfaceVariant
                      : AppColors.textSecondary,
                ),
              ),
            ),
            for (int i = 0; i < _links.length; i++) ...<Widget>[
              if (i > 0)
                Divider(height: 1, thickness: 0.8, color: innerDivider),
              InkWell(
                key: ValueKey<String>('editorLinkItem-$i'),
                borderRadius: BorderRadius.circular(10),
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: _links[i].url));
                  if (!mounted) return;
                  ref
                      .read(uiEventBusProvider)
                      .emit(const ShowSnackEvent(message: '已复制链接'));
                },
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: minTarget),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: <Widget>[
                        _EditorRowIconBadge(
                          icon: Icons.link_rounded,
                          color: scheme.primary,
                          dark: dark,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Text(
                                _links[i].displayLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.todoBody.copyWith(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w500,
                                  color: dark
                                      ? scheme.onSurface
                                      : AppColors.textPrimary,
                                ),
                              ),
                              if (_links[i].title != null)
                                Text(
                                  _links[i].url,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.metaText.copyWith(
                                    fontSize: 12,
                                    color: dark
                                        ? scheme.onSurfaceVariant
                                        : AppColors.textSecondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '删除链接',
                          style: IconButton.styleFrom(
                            minimumSize: Size(minTarget, minTarget),
                          ),
                          onPressed: _saving
                              ? null
                              : () => setState(() => _links.removeAt(i)),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 17,
                            color: dark
                                ? scheme.onSurfaceVariant
                                : AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
          if (_imagePaths.isNotEmpty) ...<Widget>[
            if (_links.isNotEmpty) const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '图片附件',
                style: text.labelMedium?.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: dark
                      ? scheme.onSurfaceVariant
                      : AppColors.textSecondary,
                ),
              ),
            ),
            SizedBox(
              height: 84,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _imagePaths.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final path = _imagePaths[index];
                  final thumbPx = (84 * MediaQuery.devicePixelRatioOf(context))
                      .round();
                  return Stack(
                    children: <Widget>[
                      Container(
                        width: 84,
                        height: 84,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: dark
                                ? scheme.outlineVariant.withValues(alpha: 0.45)
                                : const Color(0xFFE6EAF0),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ColoredBox(
                          color: dark
                              ? scheme.surfaceContainerHigh
                              : const Color(0xFFF6F8FB),
                          child: Image.file(
                            File(path),
                            fit: BoxFit.cover,
                            cacheWidth: thumbPx,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => Center(
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      Icons.image_outlined,
                                      size: 22,
                                      color: dark
                                          ? scheme.onSurfaceVariant
                                          : AppColors.textSecondary,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      path.split(_pathSepRegex).last,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.labelSmall,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Material(
                          color: Colors.black54,
                          shape: const CircleBorder(),
                          child: InkWell(
                            key: ValueKey<String>('editorRemoveImage-$index'),
                            customBorder: const CircleBorder(),
                            onTap: _saving
                                ? null
                                : () =>
                                      setState(() => _imagePaths.removeAt(index)),
                            child: const Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(
                                Icons.close_rounded,
                                size: 13,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (_addingLink) ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '添加链接',
                style: text.labelMedium?.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: dark
                      ? scheme.onSurfaceVariant
                      : AppColors.textSecondary,
                ),
              ),
            ),
            TextField(
              key: const Key('itemEditorLinkUrlInput'),
              controller: _linkUrlCtrl,
              keyboardType: TextInputType.url,
              decoration: _softFieldDecoration(
                scheme: scheme,
                text: text,
                dark: dark,
                hintText: 'https://...',
                prefixIcon: Icon(
                  Icons.link_rounded,
                  size: 18,
                  color: scheme.primary,
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 38,
                  minHeight: 38,
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('itemEditorLinkTitleInput'),
              controller: _linkTitleCtrl,
              decoration: _softFieldDecoration(
                scheme: scheme,
                text: text,
                dark: dark,
                hintText: '链接名称（可选）',
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: Size(minTarget, minTarget),
                    foregroundColor: dark
                        ? scheme.onSurfaceVariant
                        : AppColors.textSecondary,
                  ),
                  onPressed: () => setState(() => _addingLink = false),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                _EditorSoftActionBar(
                  buttonKey: const Key('itemEditorConfirmLinkBtn'),
                  icon: Icons.check_rounded,
                  label: '确定添加',
                  bgColor: dark
                      ? AppColors.primaryDarkTheme.withValues(alpha: 0.22)
                      : AppColors.primaryContainer,
                  borderColor: dark
                      ? AppColors.primaryDarkTheme.withValues(alpha: 0.40)
                      : const Color(0xFFD2E3FC),
                  fgColor: dark
                      ? AppColors.primaryDarkTheme
                      : AppColors.onPrimaryContainer,
                  minHeight: 40,
                  expand: false,
                  enabled: !_saving,
                  onTap: _commitPendingLink,
                ),
              ],
            ),
          ] else ...<Widget>[
            if (_links.isNotEmpty || _imagePaths.isNotEmpty)
              const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Expanded(
                  child: _EditorSoftActionBar(
                    buttonKey: const Key('itemEditorAddLinkBtn'),
                    icon: Icons.add_link_rounded,
                    label: '添加链接',
                    bgColor: actionBg,
                    borderColor: actionBorder,
                    fgColor: actionFg,
                    iconColor: scheme.primary,
                    minHeight: math.max(42.0, minTarget - 6),
                    enabled: !_saving,
                    onTap: () => setState(() => _addingLink = true),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _EditorSoftActionBar(
                    buttonKey: const Key('itemEditorAddImageBtn'),
                    icon: Icons.add_photo_alternate_outlined,
                    label: '添加图片',
                    bgColor: actionBg,
                    borderColor: actionBorder,
                    fgColor: actionFg,
                    iconColor: scheme.primary,
                    minHeight: math.max(42.0, minTarget - 6),
                    enabled: !_saving,
                    onTap: () => unawaited(_addImage()),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 页底独立删除卡片（与附件分层隔离，安全醒目且保持主界面纯白圆角卡质感）。
  Widget _buildDeleteCard(
    TextTheme text,
    ColorScheme scheme,
    bool dark,
    double minTarget,
  ) {
    return _EditorCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        key: const Key('itemEditorDeleteBtn'),
        borderRadius: BorderRadius.circular(16),
        onTap: _saving ? null : _deleteItem,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.max(50.0, minTarget)),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.delete_outline_rounded,
                  size: 18,
                  color: scheme.error,
                ),
                const SizedBox(width: 6),
                Text(
                  _isEvent ? '删除日程' : '删除待办',
                  style: text.labelLarge?.copyWith(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.error,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 主界面同源纯白柔边卡片（与 [ProgressOverviewCard] / [FileShelfChallengeCard] 保持 16dp 圆角、1dp 冷灰细边框与极轻投影一致）。
class _EditorCard extends StatelessWidget {
  const _EditorCard({
    required this.child,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final cardBg = dark ? scheme.surfaceContainerLow : AppColors.cardSurface;
    final cardBorder = dark
        ? scheme.outlineVariant.withValues(alpha: 0.45)
        : const Color(0xFFE6EAF0);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16.0),
        border: Border.all(color: cardBorder, width: 1.0),
        boxShadow: dark
            ? null
            : const <BoxShadow>[
                BoxShadow(
                  color: Color(0x05111827),
                  blurRadius: 6,
                  offset: Offset(0, 1),
                ),
              ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16.0),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// 列表行前缀 32×32 圆角柔彩图标徽章（与文件栏文件夹图标块、更多菜单入口图标块保持同源视觉）。
class _EditorRowIconBadge extends StatelessWidget {
  const _EditorRowIconBadge({
    required this.icon,
    required this.color,
    required this.dark,
    this.neutral = false,
  });

  final IconData icon;
  final Color color;
  final bool dark;
  final bool neutral;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isPrimaryBlue =
        color.toARGB32() == AppColors.primary.toARGB32() ||
        color.toARGB32() == 0xFF4A90D9;
    final bg = neutral
        ? (dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA))
        : (isPrimaryBlue && !dark
              ? AppColors.primaryContainer
              : (dark
                    ? color.withValues(alpha: 0.22)
                    : Color.lerp(Colors.white, color, 0.14)!));
    final fg = neutral
        ? color
        : (isPrimaryBlue && !dark ? AppColors.primary : color);

    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(icon, size: 17, color: fg),
    );
  }
}

/// 与主界面（ProgressOverviewCard / FileShelfChallengeCard）完全一致的轻盈胶囊按钮。
class _EditorPillButton extends StatelessWidget {
  const _EditorPillButton({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.dark,
    required this.enabled,
    required this.onTap,
    this.active = false,
    this.trailingIcon,
  });

  final Key buttonKey;
  final IconData icon;
  final String label;
  final String semanticLabel;
  final bool dark;
  final bool enabled;
  final VoidCallback onTap;
  final bool active;
  final IconData? trailingIcon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final bgColor = active
        ? (dark
              ? AppColors.primaryDarkTheme.withValues(alpha: 0.22)
              : AppColors.primaryContainer)
        : (dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA));
    final borderColor = active
        ? (dark
              ? AppColors.primaryDarkTheme.withValues(alpha: 0.40)
              : const Color(0xFFD2E3FC))
        : (dark
              ? scheme.outlineVariant.withValues(alpha: 0.55)
              : const Color(0xFFE2E8F0));
    final fgColor = active
        ? (dark ? AppColors.primaryDarkTheme : AppColors.onPrimaryContainer)
        : (dark ? scheme.onSurface : AppColors.textPrimary);
    final iconColor = active
        ? fgColor
        : (dark ? scheme.onSurfaceVariant : AppColors.textSecondary);

    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel,
      child: Material(
        color: bgColor,
        shape: StadiumBorder(
          side: BorderSide(color: borderColor, width: 1.0),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: buttonKey,
          onTap: enabled ? onTap : null,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              11,
              6.5,
              trailingIcon != null ? 8 : 12,
              6.5,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 15, color: iconColor),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: fgColor,
                    ),
                  ),
                ),
                if (trailingIcon != null) ...<Widget>[
                  const SizedBox(width: 2),
                  Icon(trailingIcon, size: 16, color: iconColor),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 卡片内柔和圆角动作条（替代原粗黑边 OutlinedButton，用于排入时间轴、添加链接/图片等）。
class _EditorSoftActionBar extends StatelessWidget {
  const _EditorSoftActionBar({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.bgColor,
    required this.borderColor,
    required this.fgColor,
    required this.enabled,
    required this.onTap,
    this.iconColor,
    this.minHeight = 42,
    this.expand = true,
  });

  final Key buttonKey;
  final IconData icon;
  final String label;
  final Color bgColor;
  final Color borderColor;
  final Color fgColor;
  final Color? iconColor;
  final double minHeight;
  final bool expand;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: borderColor, width: 1.0),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: buttonKey,
        onTap: enabled ? onTap : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(icon, size: 17, color: iconColor ?? fgColor),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: fgColor,
                      fontFeatures: AppTextStyles.tabularFigures,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 统一风格标签 / 关联项胶囊（替代默认 M3 InputChip / ActionChip，与主界面圆角胶囊完全对齐）。
class _EditorTagPill extends StatelessWidget {
  const _EditorTagPill({
    super.key,
    required this.label,
    required this.selected,
    required this.dark,
    required this.enabled,
    this.leadingIcon,
    this.deleteTooltip,
    this.onTap,
    this.onDeleted,
  });

  final String label;
  final bool selected;
  final bool dark;
  final bool enabled;
  final IconData? leadingIcon;
  final String? deleteTooltip;
  final VoidCallback? onTap;
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bgColor = selected
        ? (dark
              ? AppColors.primaryDarkTheme.withValues(alpha: 0.22)
              : AppColors.primaryContainer)
        : (dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA));
    final borderColor = selected
        ? (dark
              ? AppColors.primaryDarkTheme.withValues(alpha: 0.40)
              : const Color(0xFFD2E3FC))
        : (dark
              ? scheme.outlineVariant.withValues(alpha: 0.55)
              : const Color(0xFFE2E8F0));
    final fgColor = selected
        ? (dark ? AppColors.primaryDarkTheme : AppColors.onPrimaryContainer)
        : (dark ? scheme.onSurface : AppColors.textPrimary);
    final iconColor = selected
        ? fgColor
        : (dark ? scheme.onSurfaceVariant : AppColors.textSecondary);

    return Material(
      color: bgColor,
      shape: StadiumBorder(
        side: BorderSide(color: borderColor, width: 1.0),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            leadingIcon != null ? 9 : 11,
            5.5,
            onDeleted != null ? 6 : 11,
            5.5,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (leadingIcon != null) ...<Widget>[
                Icon(leadingIcon, size: 14, color: iconColor),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: fgColor,
                  ),
                ),
              ),
              if (onDeleted != null) ...<Widget>[
                const SizedBox(width: 4),
                Tooltip(
                  message: deleteTooltip ?? '移除',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: enabled ? onDeleted : null,
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: fgColor.withValues(alpha: 0.85),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 时间区紧凑微调/快捷时长按钮：圆角 10dp、1dp 浅描边与等宽数字，适配亮/暗主题。
class _TimeQuickButton extends StatelessWidget {
  const _TimeQuickButton({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.dark,
    required this.enabled,
    required this.onTap,
    this.selected = false,
    this.accent = false,
  });

  final String label;
  final String semanticLabel;
  final bool dark;
  final bool enabled;
  final VoidCallback onTap;
  final bool selected;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final Color bgColor;
    final Color borderColor;
    final Color fgColor;
    final double borderWidth;

    if (selected) {
      bgColor = dark
          ? AppColors.primaryDarkTheme.withValues(alpha: 0.24)
          : AppColors.primaryContainer;
      borderColor = dark
          ? AppColors.primaryDarkTheme.withValues(alpha: 0.50)
          : const Color(0xFFD2E3FC);
      fgColor = dark
          ? AppColors.primaryDarkTheme
          : AppColors.onPrimaryContainer;
      borderWidth = 1.2;
    } else if (accent) {
      bgColor = dark
          ? AppColors.primaryDarkTheme.withValues(alpha: 0.16)
          : const Color(0xFFF0F6FF);
      borderColor = dark
          ? AppColors.primaryDarkTheme.withValues(alpha: 0.36)
          : const Color(0xFFD2E3FC);
      fgColor = dark ? AppColors.primaryDarkTheme : AppColors.primary;
      borderWidth = 1.0;
    } else {
      bgColor = dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA);
      borderColor = dark
          ? scheme.outlineVariant.withValues(alpha: 0.55)
          : const Color(0xFFE2E8F0);
      fgColor = dark ? scheme.onSurface : AppColors.textPrimary;
      borderWidth = 1.0;
    }

    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: semanticLabel,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: enabled ? onTap : null,
          child: AnimatedContainer(
            duration: AppMotion.resolve(context, AppMotion.fast),
            curve: AppMotion.emphasized,
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: borderColor, width: borderWidth),
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13,
                    fontWeight: (selected || accent)
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: enabled
                        ? fgColor
                        : scheme.onSurface.withValues(alpha: 0.38),
                    fontFeatures: AppTextStyles.tabularFigures,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 统一节点快选胶囊（兼容带时间段与无时间段节点，沿用全局和谐多色与线条图标体系）。
class _UnifiedNodeQuickChip extends StatelessWidget {
  const _UnifiedNodeQuickChip({
    super.key,
    required this.label,
    required this.icon,
    required this.accentColor,
    required this.colorStyle,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color accentColor;
  final DeckColorStyle colorStyle;
  final bool selected;
  final bool dark;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final visual = AppColors.resolveDeckVisual(
      style: colorStyle,
      accent: accentColor,
      dark: dark,
      selected: selected,
      scheme: scheme,
    );
    final bgColor = selected
        ? visual.fill
        : (dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA));
    final borderColor = selected
        ? visual.border
        : (dark
              ? scheme.outlineVariant.withValues(alpha: 0.55)
              : const Color(0xFFE2E8F0));
    final labelColor = selected
        ? visual.textColor
        : (dark ? scheme.onSurface : AppColors.textPrimary);
    final iconBg = selected
        ? visual.iconBg
        : visual.iconBg.withValues(alpha: dark ? 0.55 : 0.78);

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.resolve(context, AppMotion.fast),
          curve: AppMotion.emphasized,
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.fromLTRB(7, 5, 11, 5),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: borderColor,
              width: selected ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: iconBg,
                  shape: visual.iconShape,
                  borderRadius: visual.iconShape == BoxShape.circle
                      ? null
                      : BorderRadius.circular(6),
                ),
                child: Icon(icon, size: 13.5, color: visual.iconColor),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: labelColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 节点快选区末尾的「+ 新建节点」胶囊按钮。
class _UnifiedNodeAddChip extends StatelessWidget {
  const _UnifiedNodeAddChip({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: dark
                  ? scheme.outlineVariant.withValues(alpha: 0.55)
                  : const Color(0xFFE2E8F0),
              width: 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.add_rounded, size: 16, color: scheme.primary),
              const SizedBox(width: 4),
              Text(
                '新建节点',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: dark ? scheme.onSurfaceVariant : AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewFolderDialog extends StatefulWidget {
  const _NewFolderDialog({required this.parentHint});

  final String parentHint;

  @override
  State<_NewFolderDialog> createState() => _NewFolderDialogState();
}

class _NewFolderDialogState extends State<_NewFolderDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final borderColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : const Color(0xFFE6EAF0);

    return AlertDialog(
      backgroundColor: dark ? scheme.surfaceContainerHigh : AppColors.cardSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: borderColor),
      ),
      title: const Text('新建文件夹'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '位置：${widget.parentHint}',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: dark ? scheme.onSurfaceVariant : AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('editorNewFolderNameInput'),
            controller: _ctrl,
            autofocus: true,
            maxLength: 24,
            decoration: InputDecoration(
              hintText: '文件夹名称（如 Q4 迭代、旅行准备…）',
              filled: true,
              fillColor: dark
                  ? scheme.surfaceContainer
                  : const Color(0xFFF6F8FB),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 11,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: borderColor),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: borderColor),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: scheme.primary, width: 1.4),
              ),
            ),
            onSubmitted: (v) {
              final trimmed = v.trim();
              if (trimmed.isNotEmpty) Navigator.of(context).pop(trimmed);
            },
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('editorNewFolderConfirmBtn'),
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: () {
            final trimmed = _ctrl.text.trim();
            if (trimmed.isNotEmpty) Navigator.of(context).pop(trimmed);
          },
          child: const Text('创建并选中'),
        ),
      ],
    );
  }
}

class _ManualImagePathDialog extends StatefulWidget {
  const _ManualImagePathDialog();

  @override
  State<_ManualImagePathDialog> createState() => _ManualImagePathDialogState();
}

class _ManualImagePathDialogState extends State<_ManualImagePathDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final borderColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.55)
        : const Color(0xFFE6EAF0);

    return AlertDialog(
      backgroundColor: dark ? scheme.surfaceContainerHigh : AppColors.cardSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: borderColor),
      ),
      title: const Text('添加图片路径'),
      content: TextField(
        key: const Key('itemEditorManualImageInput'),
        controller: _ctrl,
        decoration: InputDecoration(
          hintText: '输入本地图片路径或文件名，如 /tmp/demo.png',
          filled: true,
          fillColor: dark ? scheme.surfaceContainer : const Color(0xFFF6F8FB),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 11,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: borderColor),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: borderColor),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: scheme.primary, width: 1.4),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('itemEditorManualImageConfirm'),
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: const Text('添加'),
        ),
      ],
    );
  }
}
