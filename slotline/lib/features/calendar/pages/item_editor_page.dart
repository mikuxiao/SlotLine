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
import '../../../core/widgets/app_ui_kit.dart';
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
/// - 页面任意非横滚区域向左滑（右→左）达到阈值即自动保存并直接返回；
/// - 四层内聚分类卡片（内容与标识 / 时间、分类与重复提醒 / 属性与关联 / 附件与删除），
///   支持日程 ↔ 文件栏双向流转与时段/触发点一步快选及就地新建。
Future<void> showEventEditorPage(BuildContext context, Event event) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => ItemEditorPage.event(event: event),
    ),
  );
}

/// 打开文件栏待办的统一独立全屏编辑页。
Future<void> showTodoEditorPage(BuildContext context, ShelfTodo todo) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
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
  static const _swipeSaveDistance = 56.0;
  static const _swipeSaveVelocity = -320.0;
  static const _quickDurations = <int>[15, 30, 60, 120];

  late final TextEditingController _titleCtrl;
  late final TextEditingController _locationCtrl;
  late final TextEditingController _notesCtrl;
  final TextEditingController _tagCtrl = TextEditingController();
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
  bool _tagEditorOpen = false;
  bool _addingLink = false;
  bool _saving = false;
  String? _error;

  double _swipeLeftOffset = 0;
  bool _swipeFeedbackPlayed = false;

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
  void dispose() {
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

  void _changeTime(bool isStart, DateTime value) {
    final prevStart = _start;
    String? remappedNodeId = _triggerNodeId;
    if (_isEvent &&
        isStart &&
        _triggerNodeId != null &&
        !TimeUtils.isSameDay(prevStart, value)) {
      final axisNotifier = ref.read(eventAxisProvider.notifier);
      final oldTitle = axisNotifier
          .resolveDay(prevStart)
          .nodes
          .where((n) => n.id == _triggerNodeId)
          .firstOrNull
          ?.title;
      if (oldTitle == null) {
        remappedNodeId = null;
      } else {
        remappedNodeId = axisNotifier
            .resolveDay(value)
            .activeNodes
            .where((n) => n.title == oldTitle)
            .firstOrNull
            ?.id;
      }
    }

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
      _error = null;
    });
  }

  /// 切换日程归属时段：复用智能槽位计算，保留原时长且不强行改动显式时刻开关。
  void _moveEventToSlot(PeriodSlot slot) {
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
      _start = range.start;
      _end = nextEnd;
      _error = null;
    });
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
    setState(() => _triggerNodeId = node.id);
    _moveEventToSlot(targetSlot);
  }

  /// 切换「设定具体时刻」：从清单排入刻度轴时主动避让当日已排程块。
  void _toggleExplicitTime(bool next) {
    if (!next || _hasExplicitTime) {
      setState(() => _hasExplicitTime = next);
      return;
    }
    final dayEvents = ref.read(eventsProvider(_start)).value ?? const <Event>[];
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
    final date = await showDatePicker(
      context: context,
      initialDate: value,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
      initialEntryMode: DatePickerEntryMode.input,
      helpText: isStart ? '开始日期' : '截止日期',
      cancelText: '取消',
      confirmText: '确定',
      builder: _pickerBuilder,
    );
    if (!mounted || date == null) return;
    _changeTime(
      isStart,
      DateTime(date.year, date.month, date.day, value.hour, value.minute),
    );
  }

  Future<void> _pickTime(bool isStart) async {
    final value = isStart ? _start : _end;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(value),
      initialEntryMode: TimePickerEntryMode.input,
      helpText: isStart ? '开始时间' : '截止时间',
      cancelText: '取消',
      confirmText: '确定',
      builder: _pickerBuilder,
    );
    if (!mounted || time == null) return;
    _changeTime(
      isStart,
      DateTime(value.year, value.month, value.day, time.hour, time.minute),
    );
  }

  Widget _pickerBuilder(BuildContext context, Widget? child) {
    final media = MediaQuery.of(context);
    final theme = Theme.of(context);
    final m = UiScale.minTouchTargetOf(context);
    final targets = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(m, m)),
    );
    return Theme(
      data: theme.copyWith(
        textButtonTheme: TextButtonThemeData(
          style: (theme.textButtonTheme.style ?? const ButtonStyle()).merge(
            targets,
          ),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: (theme.iconButtonTheme.style ?? const ButtonStyle()).merge(
            targets,
          ),
        ),
        inputDecorationTheme: theme.inputDecorationTheme.copyWith(
          constraints: BoxConstraints(minHeight: m),
        ),
      ),
      child: Padding(
        padding: media.viewInsets,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: MediaQuery(
                data: media.copyWith(
                  viewInsets: EdgeInsets.zero,
                  alwaysUse24HourFormat: true,
                ),
                child: child!,
              ),
            ),
          ),
        ),
      ),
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

  void _addTagFromInput() {
    final next = _tagCtrl.text.trim();
    if (next.isEmpty) return;
    setState(() {
      if (!_tags.contains(next)) _tags.add(next);
      _tagCtrl.clear();
    });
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

  Future<void> _createTriggerInline() async {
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
      _moveEventToSlot(result.periodSlot!);
    }
  }

  Future<void> _pickCategoryOrMove() async {
    if (_isEvent) {
      await _pickEventClassificationSheet();
    } else {
      await _pickTodoFolderSheet();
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

  Future<void> _pickEventClassificationSheet() async {
    final axisState = ref.read(eventAxisProvider);
    final slots = axisState.activePeriodSlots;
    final dayData = ref.read(eventAxisProvider.notifier).resolveDay(_start);
    final nodes = dayData.activeNodes;
    final target = UiScale.minTouchTargetOf(context);
    final matchedSlot = EventAxisNotifier.matchPeriodSlotOrNull(_start, slots);

    final action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final shelfState = ref.watch(fileShelfProvider);
        final linkedTodo = _findLinkedTodoForCurrentEvent(shelfState);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppSheetHeader(
                  title: '分类 / 归属与流转',
                  onClose: () => Navigator.of(sheetContext).pop(),
                ),
                const SizedBox(height: 8),
                if (slots.isNotEmpty) ...<Widget>[
                  const AppSectionHeader('移动到时段（保持原时长）'),
                  for (final slot in slots)
                    ListTile(
                      key: ValueKey<String>('editorMoveSlot-${slot.id}'),
                      minTileHeight: target,
                      leading: Icon(
                        Icons.schedule_rounded,
                        color: Color(slot.colorArgb),
                      ),
                      title: Text('${slot.label}（${slot.rangeLabel}）'),
                      selected: matchedSlot?.id == slot.id,
                      trailing: matchedSlot?.id == slot.id
                          ? const Icon(Icons.check_rounded)
                          : null,
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        _moveEventToSlot(slot);
                      },
                    ),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: <Widget>[
                    const Expanded(
                      child: AppSectionHeader(
                        '归入行为链触发点',
                        padding: EdgeInsets.zero,
                      ),
                    ),
                    TextButton.icon(
                      key: const Key('editorSheetAddTriggerBtn'),
                      style: TextButton.styleFrom(
                        minimumSize: Size(target, target),
                      ),
                      onPressed: () =>
                          Navigator.of(sheetContext).pop('__create_trigger__'),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('新建触发点'),
                    ),
                  ],
                ),
                ListTile(
                  minTileHeight: target,
                  leading: const Icon(Icons.link_off_rounded),
                  title: const Text('不归入任何触发点'),
                  selected: _triggerNodeId == null,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _selectTriggerNode(null);
                  },
                ),
                for (final node in nodes)
                  ListTile(
                    key: ValueKey<String>('editorMoveNode-${node.id}'),
                    minTileHeight: target,
                    leading: Icon(
                      periodSlotIconAt(node.iconIndex),
                      color: node.colorArgb != null
                          ? Color(node.colorArgb!)
                          : null,
                    ),
                    title: Text(node.title),
                    subtitle: node.periodSlotId != null
                        ? Text(
                            '默认时段：${slots.where((s) => s.id == node.periodSlotId).firstOrNull?.label ?? '已关联'}',
                          )
                        : null,
                    selected: _triggerNodeId == node.id,
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      _selectTriggerNode(node);
                    },
                  ),
                const Divider(height: 24),
                const AppSectionHeader('文件栏双向流转'),
                if (linkedTodo != null) ...<Widget>[
                  ListTile(
                    key: const Key('editorChangeLinkedFolderBtn'),
                    minTileHeight: target,
                    leading: const Icon(Icons.folder_shared_outlined),
                    title: const Text('已关联文件栏待办'),
                    subtitle: Text(
                      _formatFolderBreadcrumb(shelfState, linkedTodo.folderId),
                    ),
                    trailing: const Text('换目录 ›'),
                    onTap: () =>
                        Navigator.of(sheetContext).pop('__change_folder__'),
                  ),
                ] else ...<Widget>[
                  ListTile(
                    key: const Key('editorCopyEventToShelfBtn'),
                    minTileHeight: target,
                    leading: const Icon(Icons.bookmark_add_outlined),
                    title: const Text('另存一份到文件栏'),
                    subtitle: const Text('保留当前日程，同时在目标文件夹生成关联待办'),
                    onTap: () =>
                        Navigator.of(sheetContext).pop('__copy_to_shelf__'),
                  ),
                  ListTile(
                    key: const Key('editorMoveEventToShelfBtn'),
                    minTileHeight: target,
                    leading: const Icon(Icons.drive_file_move_outline),
                    title: const Text('移入文件栏（转为待办）'),
                    subtitle: const Text('放入目标文件夹并从当前时间轴移除'),
                    onTap: () =>
                        Navigator.of(sheetContext).pop('__move_to_shelf__'),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );

    if (!mounted || action == null) return;
    switch (action) {
      case '__create_trigger__':
        await _createTriggerInline();
        break;
      case '__change_folder__':
        await _changeLinkedTodoFolder();
        break;
      case '__copy_to_shelf__':
        await _copyEventToShelf();
        break;
      case '__move_to_shelf__':
        await _moveEventToShelf();
        break;
    }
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
    final result = await showModalBottomSheet<String?>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final shelfState = ref.watch(fileShelfProvider);
        final entries = _flattenFolders(shelfState);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppSheetHeader(
                  title: title,
                  onClose: () => Navigator.of(sheetContext).pop('__cancel__'),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: <Widget>[
                      ListTile(
                        key: const Key('editorFolderTarget-root'),
                        minTileHeight: target,
                        leading: const Icon(Icons.folder_open_rounded),
                        title: const Text('文件栏（根目录）'),
                        selected: initialFolderId == null,
                        onTap: () => Navigator.of(sheetContext).pop(''),
                      ),
                      for (final entry in entries)
                        ListTile(
                          key: ValueKey<String>(
                            'editorFolderTarget-${entry.folder.id}',
                          ),
                          minTileHeight: target,
                          contentPadding: EdgeInsets.only(
                            left: AppConstants.md + entry.depth * 18.0,
                            right: AppConstants.md,
                          ),
                          leading: Icon(
                            Icons.folder_rounded,
                            color: Color(entry.folder.colorArgb),
                          ),
                          title: Text(entry.folder.name),
                          selected: initialFolderId == entry.folder.id,
                          onTap: () =>
                              Navigator.of(sheetContext).pop(entry.folder.id),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('editorCreateFolderInSheetBtn'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size(target, target),
                  ),
                  onPressed: () =>
                      Navigator.of(sheetContext).pop('__create_folder__'),
                  icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                  label: Text(
                    initialFolderId == null ? '在根目录新建文件夹' : '在当前目录下新建子文件夹',
                  ),
                ),
              ],
            ),
          ),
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
    );
    if (created == null) return;
    shelfNotifier.updateTodo(
      created.copyWith(linkedEventId: widget.event!.id),
    );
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

  Future<void> _pickRepeatSheet() async {
    final target = UiScale.minTouchTargetOf(context);
    final chosen = await showModalBottomSheet<RepeatRule>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppSheetHeader(
                title: '设置重复规则',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              for (final rule in RepeatRule.values)
                ListTile(
                  key: ValueKey<String>('repeat-${rule.storageKey}'),
                  minTileHeight: target,
                  title: Text(rule.label),
                  selected: _repeatRule == rule,
                  trailing: _repeatRule == rule
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.of(sheetContext).pop(rule),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || chosen == null) return;
    setState(() => _repeatRule = chosen);
  }

  Future<void> _pickReminderSheet() async {
    final target = UiScale.minTouchTargetOf(context);
    final chosen = await showModalBottomSheet<ReminderOption>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppSheetHeader(
                title: '设置提醒',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              for (final opt in ReminderOption.values)
                ListTile(
                  key: ValueKey<String>('reminder-${opt.storageKey}'),
                  minTileHeight: target,
                  title: Text(opt.label),
                  selected: _reminder == opt,
                  trailing: _reminder == opt
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.of(sheetContext).pop(opt),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || chosen == null) return;
    setState(() => _reminder = chosen);
  }

  Future<void> _pickRelation({required bool isPredecessor}) async {
    final day = _isEvent ? _start : ref.read(currentDateProvider);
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
    final chosen = await showModalBottomSheet<({bool isPred, String refKey})>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final currentList = activePredecessor ? _predecessors : _successors;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  AppSheetHeader(
                    title: activePredecessor ? '选择前置事项' : '选择后续事项',
                    onClose: () => Navigator.of(sheetContext).pop(),
                  ),
                  const SizedBox(height: 8),
                  AppSegmentedControl<bool>(
                    options: const <AppSegmentOption<bool>>[
                      AppSegmentOption<bool>('前置事项', true),
                      AppSegmentOption<bool>('后续事项', false),
                    ],
                    selected: activePredecessor,
                    onChanged: (val) =>
                        setSheetState(() => activePredecessor = val),
                  ),
                  const SizedBox(height: 8),
                  if (candidates.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: Text('暂无可关联的其他日程或待办')),
                    )
                  else
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: <Widget>[
                          for (final c in candidates)
                            ListTile(
                              key: ValueKey<String>(
                                'relationCandidate-${activePredecessor ? 'pred' : 'succ'}-${c.refKey}',
                              ),
                              minTileHeight: target,
                              leading: Icon(
                                ItemRef.isEvent(c.refKey)
                                    ? Icons.event_note_rounded
                                    : Icons.check_circle_outline_rounded,
                              ),
                              title: Text(c.title),
                              subtitle: Text(c.subtitle),
                              selected: currentList.contains(c.refKey),
                              onTap: () => Navigator.of(sheetContext).pop((
                                isPred: activePredecessor,
                                refKey: c.refKey,
                              )),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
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

  String _resolveRefTitle(String refKey) {
    if (ItemRef.isEvent(refKey)) {
      final rawId = ItemRef.rawIdOf(refKey);
      final day = _isEvent ? _start : ref.read(currentDateProvider);
      final events = ref.read(eventsProvider(day)).value ?? const <Event>[];
      final hit = events.where((e) => e.id == rawId).firstOrNull;
      if (hit != null) return '日程：${hit.title}';
      return '日程（已归档/跨日）';
    }
    final rawId = ItemRef.rawIdOf(refKey);
    final todo = ref
        .read(fileShelfProvider)
        .todos
        .where((t) => t.id == rawId)
        .firstOrNull;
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

  Future<void> _save({bool fromSwipe = false}) async {
    if (_saving) return;
    if (_addingLink) _commitPendingLink();

    var title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      if (fromSwipe) {
        title = _isEvent ? widget.event!.title : widget.todo!.title;
      } else {
        setState(() => _error = '请输入标题');
        return;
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
        return;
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
        Navigator.of(context).pop();
        return;
      }

      final repository = ref.read(eventRepositoryProvider);
      final undo = ref.read(undoStackProvider.notifier);
      final bus = ref.read(uiEventBusProvider);
      final metaNotifier = ref.read(itemMetaProvider.notifier);

      setState(() {
        _saving = true;
        _error = null;
      });
      try {
        if (after != before) {
          await repository.updateEvent(after);
          undo.push(UndoAction(before: before, after: after));
        }
        if (oldExplicit != _hasExplicitTime) {
          axisNotifier.setExplicitTime(after.id, _hasExplicitTime);
        }
        if (nodeChanged) {
          axisNotifier.detachEventFromNodes(before.startTime, after.id);
          if (_triggerNodeId != null) {
            axisNotifier.bindEventToNode(
              after.startTime,
              _triggerNodeId!,
              after.id,
            );
          }
        }
        if (metaChanged) {
          metaNotifier.saveMeta(_refKey, nextMeta);
        }
        bus.emit(
          ShowSnackEvent(
            message: fromSwipe ? '左滑已保存' : '已更新记录',
            canUndo: after != before,
          ),
        );
        if (mounted) Navigator.of(context).pop();
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _saving = false;
          _error = '保存失败，请重试';
        });
      }
      return;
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
      Navigator.of(context).pop();
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    if (todoChanged) {
      ref.read(fileShelfProvider.notifier).updateTodo(afterTodo);
    }
    if (metaChanged) {
      ref.read(itemMetaProvider.notifier).saveMeta(_refKey, nextMeta);
    }
    ref
        .read(uiEventBusProvider)
        .emit(ShowSnackEvent(message: fromSwipe ? '左滑已保存' : '已更新待办'));
    if (mounted) Navigator.of(context).pop();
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

  @override
  Widget build(BuildContext context) {
    final watchedDay = _isEvent ? _start : ref.watch(currentDateProvider);
    ref.watch(eventsProvider(watchedDay));
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = theme.textTheme;
    final minTarget = UiScale.minTouchTargetOf(context);
    final btnStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(minTarget, minTarget)),
    );
    final swipeReady = _swipeLeftOffset >= _swipeSaveDistance;

    return PopScope(
      canPop: !_saving,
      child: GestureDetector(
        key: const Key('itemEditorSwipeArea'),
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: _saving
            ? null
            : (_) {
                setState(() {
                  _swipeLeftOffset = 0;
                  _swipeFeedbackPlayed = false;
                });
              },
        onHorizontalDragUpdate: _saving
            ? null
            : (details) {
                if (details.delta.dx >= 0 && _swipeLeftOffset == 0) return;
                final next = (_swipeLeftOffset - details.delta.dx)
                    .clamp(0.0, 110.0)
                    .toDouble();
                if (next >= _swipeSaveDistance && !_swipeFeedbackPlayed) {
                  _swipeFeedbackPlayed = true;
                  unawaited(HapticFeedback.selectionClick());
                } else if (next < _swipeSaveDistance) {
                  _swipeFeedbackPlayed = false;
                }
                setState(() => _swipeLeftOffset = next);
              },
        onHorizontalDragEnd: _saving
            ? null
            : (details) {
                final vx = details.primaryVelocity ?? 0;
                final shouldSave =
                    _swipeLeftOffset >= _swipeSaveDistance ||
                    vx <= _swipeSaveVelocity;
                setState(() => _swipeLeftOffset = 0);
                if (shouldSave) {
                  unawaited(_save(fromSwipe: true));
                }
              },
        onHorizontalDragCancel: () {
          if (_swipeLeftOffset != 0) {
            setState(() => _swipeLeftOffset = 0);
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Transform.translate(
              offset: Offset(-_swipeLeftOffset * 0.45, 0),
              child: Scaffold(
                appBar: AppBar(
                  automaticallyImplyLeading: false,
                  leadingWidth: math.max(76.0, minTarget + 24),
                  leading: TextButton(
                    key: const Key('eventEditCancel'),
                    style: btnStyle,
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  centerTitle: true,
                  title: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        _isEvent ? '编辑日程' : '编辑待办',
                        style: text.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '← 任意位置左滑保存返回',
                        style: text.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontSize: 10.5,
                        ),
                      ),
                    ],
                  ),
                  actions: <Widget>[
                    IconButton(
                      key: const Key('itemEditorDuplicateBtn'),
                      tooltip: '复制此项',
                      style: IconButton.styleFrom(
                        minimumSize: Size(minTarget, minTarget),
                      ),
                      onPressed: _saving ? null : _duplicateItem,
                      icon: const Icon(Icons.copy_all_rounded, size: 20),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilledButton(
                        key: const Key('eventEditSave'),
                        style: btnStyle,
                        onPressed: _saving ? null : () => _save(),
                        child: Text(_saving ? '保存中…' : '保存'),
                      ),
                    ),
                  ],
                ),
                body: SafeArea(
                  top: false,
                  child: SingleChildScrollView(
                    key: const Key('eventEditScroll'),
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Semantics(
                              liveRegion: true,
                              child: AppSurfaceCard(
                                color: scheme.errorContainer,
                                showBorder: false,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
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
                        const SizedBox(height: 12),
                        _buildScheduleAndCategoryCard(
                          theme,
                          text,
                          scheme,
                          minTarget,
                        ),
                        const SizedBox(height: 12),
                        _buildAttributesAndRelationsCard(
                          theme,
                          text,
                          scheme,
                          minTarget,
                        ),
                        const SizedBox(height: 12),
                        _buildAttachmentsAndDeleteCard(
                          theme,
                          text,
                          scheme,
                          minTarget,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_swipeLeftOffset > 8)
              Positioned(
                right: 12,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Center(
                    child: AnimatedContainer(
                      duration: AppMotion.resolve(context, AppMotion.fast),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: swipeReady
                            ? scheme.primary
                            : scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(999),
                        boxShadow: context.dragShadows.input,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            swipeReady
                                ? Icons.check_rounded
                                : Icons.arrow_back_rounded,
                            size: 16,
                            color: swipeReady
                                ? scheme.onPrimary
                                : scheme.onSurface,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            swipeReady ? '松手保存返回' : '左滑保存',
                            style: text.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: swipeReady
                                  ? scheme.onPrimary
                                  : scheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 第 1 层：内容与标识（色标内嵌标题左侧 + 优先级旗帜内嵌标题右侧 + 连续备注输入 + 按需展开地点）。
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

    return AppSurfaceCard(
      color: scheme.surfaceContainerLowest,
      borderRadius: AppConstants.cardRadius,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              SizedBox(
                width: minTarget,
                height: minTarget,
                child: Tooltip(
                  message: '切换颜色',
                  child: InkWell(
                    key: const Key('itemEditorColorTrigger'),
                    borderRadius: BorderRadius.circular(AppRadius.input),
                    onTap: _saving
                        ? null
                        : () => setState(
                            () => _colorPaletteOpen = !_colorPaletteOpen,
                          ),
                    child: Center(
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
                            width: _colorPaletteOpen ? 2 : 1.5,
                          ),
                        ),
                        child: Center(
                          child: Container(
                            width: 16,
                            height: 16,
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
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const Key('eventEditTitle'),
                  controller: _titleCtrl,
                  enabled: !_saving,
                  style: text.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: '标题',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.input),
                    ),
                    constraints: BoxConstraints(minHeight: minTarget),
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
          if (_colorPaletteOpen) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppRadius.input),
              ),
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  for (final argb in AppColors.eventPaletteArgb)
                    SizedBox(
                      width: minTarget,
                      height: minTarget,
                      child: InkWell(
                        key: ValueKey<String>('editorColor-$argb'),
                        borderRadius: BorderRadius.circular(999),
                        onTap: _saving
                            ? null
                            : () => setState(() {
                                _colorArgb = argb;
                                _colorPaletteOpen = false;
                              }),
                        child: Center(
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: Color(argb),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _colorArgb == argb
                                    ? scheme.onSurface
                                    : Colors.transparent,
                                width: 2.5,
                              ),
                            ),
                            child: _colorArgb == argb
                                ? const Icon(
                                    Icons.check_rounded,
                                    size: 14,
                                    color: Colors.white,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const Key('itemEditorNotes'),
            controller: _notesCtrl,
            enabled: !_saving,
            minLines: 2,
            maxLines: 5,
            style: text.bodyMedium,
            decoration: InputDecoration(
              labelText: '备注',
              alignLabelWithHint: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.input),
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (!_locationExpanded && _locationCtrl.text.trim().isEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const Key('itemEditorAddLocationBtn'),
                style: OutlinedButton.styleFrom(
                  minimumSize: Size(minTarget, minTarget),
                ),
                onPressed: _saving
                    ? null
                    : () => setState(() => _locationExpanded = true),
                icon: const Icon(Icons.place_outlined, size: 18),
                label: const Text('添加地点'),
              ),
            )
          else
            TextField(
              key: const Key('itemEditorLocation'),
              controller: _locationCtrl,
              enabled: !_saving,
              style: text.bodyMedium,
              decoration: InputDecoration(
                labelText: '地点（可选）',
                prefixIcon: const Icon(Icons.place_outlined, size: 20),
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
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.input),
                ),
                constraints: BoxConstraints(minHeight: minTarget),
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
      bgColor = scheme.surfaceContainerLow;
      borderColor = scheme.outlineVariant;
      borderWidth = 1.5;
      iconColor = scheme.onSurfaceVariant;
    } else if (_priority == ItemPriority.high) {
      bgColor = dark
          ? Color.lerp(scheme.surfaceContainerHigh, accent, 0.30)!
          : accent.withValues(alpha: 0.16);
      borderColor = accent.withValues(alpha: dark ? 0.85 : 0.70);
      borderWidth = 1.8;
      iconColor = accent;
    } else {
      bgColor = dark
          ? Color.lerp(scheme.surfaceContainerHigh, accent, 0.24)!
          : accent.withValues(alpha: 0.14);
      borderColor = accent.withValues(alpha: dark ? 0.65 : 0.45);
      borderWidth = 1.5;
      iconColor = accent;
    }

    return SizedBox(
      width: minTarget,
      height: minTarget,
      child: PopupMenuButton<ItemPriority>(
        key: const Key('itemEditorPriorityTrigger'),
        enabled: !_saving,
        tooltip: '优先级：${_priority.label}',
        initialValue: _priority,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 6),
        padding: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        onSelected: (next) => setState(() => _priority = next),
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
        child: Center(
          child: AnimatedContainer(
            duration: AppMotion.resolve(context, AppMotion.fast),
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: borderColor, width: borderWidth),
            ),
            child: Icon(_priority.flagIcon, size: 20, color: iconColor),
          ),
        ),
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
    final shelfState = ref.watch(fileShelfProvider);
    final axisState = ref.watch(eventAxisProvider);
    final slots = axisState.activePeriodSlots;
    final durationMinutes = _end.difference(_start).inMinutes;
    final durLabel = TimeUtils.durationLabel(
      Duration(minutes: math.max(0, durationMinutes)),
    );

    final String timeSummary;
    if (_isEvent) {
      final rangeStr = _isAllDay
          ? '${TimeUtils.monthDay(_start)} · 全天日程'
          : '${TimeUtils.monthDay(_start)} ${TimeUtils.hhmm(_start)} – ${TimeUtils.hhmm(_end)}（$durLabel）';
      final axisFlag = _hasExplicitTime ? '已上刻度轴' : '清单待排程';
      timeSummary = '$rangeStr · $axisFlag';
    } else {
      timeSummary = _todoScheduleEnabled
          ? '${TimeUtils.monthDay(_start)} ${TimeUtils.hhmm(_start)} → ${TimeUtils.monthDay(_end)} ${TimeUtils.hhmm(_end)}'
          : '未设定起止时间（点击展开）';
    }

    Widget pickerTile({
      required String name,
      required String label,
      required String value,
      required IconData icon,
      required VoidCallback onTap,
    }) => ListTile(
      key: Key(name),
      minTileHeight: minTarget,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      title: Text(label, style: text.bodyMedium),
      subtitle: Text(value, style: text.bodyLarge),
      trailing: Icon(icon),
      enabled: !_saving,
      onTap: _saving ? null : onTap,
    );

    Widget endpoint(bool isStart) {
      final value = isStart ? _start : _end;
      final prefix = isStart ? '开始' : '截止';
      final name = isStart ? 'Start' : 'End';
      final date = pickerTile(
        name: 'eventEdit${name}Date',
        label: '$prefix日期',
        value: '${value.year}-${_two(value.month)}-${_two(value.day)}',
        icon: Icons.calendar_today_rounded,
        onTap: () => _pickDate(isStart),
      );
      final time = pickerTile(
        name: 'eventEdit${name}Time',
        label: '$prefix时间',
        value: '${_two(value.hour)}:${_two(value.minute)}',
        icon: Icons.schedule_rounded,
        onTap: () => _pickTime(isStart),
      );
      return LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth >= 320
            ? Row(
                children: <Widget>[
                  Expanded(child: date),
                  Expanded(child: time),
                ],
              )
            : Column(children: <Widget>[date, time]),
      );
    }

    final PeriodSlot? matchedSlot = _isEvent
        ? EventAxisNotifier.matchPeriodSlotOrNull(_start, slots)
        : null;
    final List<TriggerNode> dayNodes = _isEvent
        ? ref.read(eventAxisProvider.notifier).resolveDay(_start).activeNodes
        : const <TriggerNode>[];
    final TriggerNode? activeNode = (_isEvent && _triggerNodeId != null)
        ? dayNodes.where((n) => n.id == _triggerNodeId).firstOrNull
        : null;
    final ShelfTodo? linkedTodo = _findLinkedTodoForCurrentEvent(shelfState);
    final List<ShelfFolder> todoBreadcrumb = !_isEvent
        ? shelfState.breadcrumbPath(_folderId)
        : const <ShelfFolder>[];

    return AppSurfaceCard(
      color: scheme.surfaceContainerLowest,
      borderRadius: AppConstants.cardRadius,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            key: const Key('itemEditorTimeAccordionBtn'),
            borderRadius: BorderRadius.circular(8),
            onTap: () =>
                setState(() => _timeAccordionOpen = !_timeAccordionOpen),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: minTarget),
              child: Row(
                children: <Widget>[
                  Icon(Icons.schedule_rounded, color: scheme.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Text(
                          '时间与时长',
                          style: text.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          timeSummary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    _timeAccordionOpen
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                  ),
                ],
              ),
            ),
          ),
          if (_timeAccordionOpen)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Divider(height: 16),
                if (_isEvent)
                  SwitchListTile(
                    key: const Key('itemEditorAllDaySwitch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('全天日程'),
                    value: _isAllDay,
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _isAllDay = v),
                  )
                else
                  SwitchListTile(
                    key: const Key('itemEditorTodoScheduleSwitch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('启用开始和截止时间'),
                    value: _todoScheduleEnabled,
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _todoScheduleEnabled = v),
                  ),
                if (_isEvent || _todoScheduleEnabled) ...<Widget>[
                  endpoint(true),
                  const Divider(height: 1),
                  endpoint(false),
                  const SizedBox(height: 8),
                  const AppSectionHeader(
                    '快捷时长',
                    padding: EdgeInsets.only(bottom: 6),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      for (final mins in _quickDurations)
                        ChoiceChip(
                          key: ValueKey<String>('editorDuration-$mins'),
                          label: Text(
                            TimeUtils.durationLabel(
                              Duration(minutes: mins),
                            ),
                          ),
                          selected: durationMinutes == mins,
                          onSelected: _saving
                              ? null
                              : (_) => _applyQuickDuration(mins),
                        ),
                    ],
                  ),
                  if (_isEvent)
                    SwitchListTile(
                      key: const Key('itemEditorExplicitTimeSwitch'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('设定具体时刻（显示在刻度轴）'),
                      subtitle: const Text('关闭时仅留在日程清单与待排程收件箱'),
                      value: _hasExplicitTime,
                      onChanged: _saving ? null : _toggleExplicitTime,
                    ),
                ],
              ],
            ),
          const Divider(height: 20),
          ListTile(
            key: const Key('itemEditorCategoryTile'),
            minTileHeight: minTarget,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.drive_file_move_outline,
              color: scheme.primary,
            ),
            title: const Text('分类（移动）'),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: _isEvent
                  ? (matchedSlot == null &&
                            activeNode == null &&
                            linkedTodo == null
                        ? Text(
                            '未分配时间段与触发器',
                            style: text.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          )
                        : Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: <Widget>[
                              if (matchedSlot != null)
                                _CategoryPill(
                                  color: Color(matchedSlot.colorArgb),
                                  label: matchedSlot.label,
                                ),
                              if (activeNode != null)
                                _CategoryPill(
                                  icon: periodSlotIconAt(activeNode.iconIndex),
                                  color: Color(
                                    activeNode.colorArgb ??
                                        AppColors.eventPaletteArgb[0],
                                  ),
                                  label: activeNode.title,
                                ),
                              if (linkedTodo != null)
                                _CategoryPill(
                                  icon: Icons.folder_rounded,
                                  color: Color(linkedTodo.colorArgb),
                                  label: _formatFolderBreadcrumb(
                                    shelfState,
                                    linkedTodo.folderId,
                                  ),
                                ),
                            ],
                          ))
                  : Row(
                      children: <Widget>[
                        if (todoBreadcrumb.isNotEmpty) ...<Widget>[
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: Color(todoBreadcrumb.last.colorArgb),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            _formatFolderBreadcrumb(shelfState, _folderId),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '移动',
                  style: text.labelMedium?.copyWith(color: scheme.primary),
                ),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
            onTap: _saving ? null : _pickCategoryOrMove,
          ),
          if (_isEvent) ...<Widget>[
            const SizedBox(height: 6),
            if (slots.isNotEmpty) ...<Widget>[
              const AppSectionHeader(
                '时段快选',
                padding: EdgeInsets.only(bottom: 4),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final slot in slots)
                    ChoiceChip(
                      key: ValueKey<String>('editorQuickSlot-${slot.id}'),
                      avatar: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: Color(slot.colorArgb),
                          shape: BoxShape.circle,
                        ),
                      ),
                      showCheckmark: false,
                      label: Text(slot.label),
                      selected: matchedSlot?.id == slot.id,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      onSelected: _saving
                          ? null
                          : (_) => _moveEventToSlot(slot),
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            const AppSectionHeader(
              '触发点快选',
              padding: EdgeInsets.only(bottom: 4),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                ChoiceChip(
                  key: const Key('editorQuickNode-none'),
                  label: const Text('不归入'),
                  showCheckmark: false,
                  selected: _triggerNodeId == null,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: _saving
                      ? null
                      : (_) => _selectTriggerNode(null),
                ),
                for (final node in dayNodes)
                  ChoiceChip(
                    key: ValueKey<String>('editorQuickNode-${node.id}'),
                    avatar: Icon(
                      periodSlotIconAt(node.iconIndex),
                      size: 16,
                      color: node.colorArgb != null
                          ? Color(node.colorArgb!)
                          : scheme.primary,
                    ),
                    showCheckmark: false,
                    label: Text(node.title),
                    selected: _triggerNodeId == node.id,
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onSelected: _saving
                        ? null
                        : (_) => _selectTriggerNode(node),
                  ),
                ActionChip(
                  key: const Key('editorQuickAddTriggerBtn'),
                  avatar: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('新建触发点'),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onPressed: _saving ? null : _createTriggerInline,
                ),
              ],
            ),
          ] else ...<Widget>[
            const SizedBox(height: 8),
            if (_linkedEvent != null)
              FilledButton.tonalIcon(
                key: const Key('itemEditorScheduleTodayBtn'),
                style: FilledButton.styleFrom(
                  minimumSize: Size(minTarget, minTarget),
                ),
                onPressed: _saving ? null : _scheduleTodoToday,
                icon: const Icon(Icons.event_available_rounded, size: 18),
                label: Text(
                  '已排入 · ${TimeUtils.monthDay(_linkedEvent!.startTime)} ${TimeUtils.hhmm(_linkedEvent!.startTime)}（点击更新）',
                ),
              )
            else
              OutlinedButton.icon(
                key: const Key('itemEditorScheduleTodayBtn'),
                style: OutlinedButton.styleFrom(
                  minimumSize: Size(minTarget, minTarget),
                ),
                onPressed: _saving ? null : _scheduleTodoToday,
                icon: const Icon(Icons.event_available_rounded, size: 18),
                label: const Text('排入时间轴'),
              ),
          ],
          const Divider(height: 20),
          ListTile(
            key: const Key('itemEditorRepeatTile'),
            minTileHeight: minTarget,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.repeat_rounded, color: scheme.onSurfaceVariant),
            title: const Text('重复'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  _repeatRule.label,
                  style: text.bodyMedium?.copyWith(
                    color: _repeatRule == RepeatRule.none
                        ? scheme.onSurfaceVariant
                        : scheme.primary,
                    fontWeight: _repeatRule == RepeatRule.none
                        ? FontWeight.normal
                        : FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
            onTap: _saving ? null : _pickRepeatSheet,
          ),
          ListTile(
            key: const Key('itemEditorReminderTile'),
            minTileHeight: minTarget,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.notifications_none_rounded,
              color: scheme.onSurfaceVariant,
            ),
            title: const Text('提醒'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  _reminder.label,
                  style: text.bodyMedium?.copyWith(
                    color: _reminder == ReminderOption.none
                        ? scheme.onSurfaceVariant
                        : scheme.primary,
                    fontWeight: _reminder == ReminderOption.none
                        ? FontWeight.normal
                        : FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
            onTap: _saving ? null : _pickReminderSheet,
          ),
        ],
      ),
    );
  }

  /// 第 3 层：属性与关联（按需展开标签池 + 前置/后续关联）。
  Widget _buildAttributesAndRelationsCard(
    ThemeData theme,
    TextTheme text,
    ColorScheme scheme,
    double minTarget,
  ) {
    final allTags = ref.watch(itemMetaProvider).allTags;
    final hasRelations = _predecessors.isNotEmpty || _successors.isNotEmpty;

    return AppSurfaceCard(
      color: scheme.surfaceContainerLowest,
      borderRadius: AppConstants.cardRadius,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const AppSectionHeader('标签', padding: EdgeInsets.only(bottom: 6)),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              for (final tag in _tags)
                InputChip(
                  key: ValueKey<String>('editorTag-$tag'),
                  label: Text('#$tag'),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onDeleted: _saving
                      ? null
                      : () => setState(() => _tags.remove(tag)),
                ),
              ActionChip(
                key: const Key('itemEditorToggleTagsBtn'),
                avatar: Icon(
                  _tagEditorOpen ? Icons.expand_less_rounded : Icons.add_rounded,
                  size: 16,
                ),
                label: Text(_tagEditorOpen ? '收起标签' : '添加标签'),
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onPressed: _saving
                    ? null
                    : () => setState(() => _tagEditorOpen = !_tagEditorOpen),
              ),
            ],
          ),
          if (_tagEditorOpen) ...<Widget>[
            const SizedBox(height: 8),
            if (allTags.any((t) => !_tags.contains(t)))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final tag in allTags.where((t) => !_tags.contains(t)))
                      ActionChip(
                        label: Text('+ $tag'),
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        onPressed: _saving
                            ? null
                            : () => setState(() => _tags.add(tag)),
                      ),
                  ],
                ),
              ),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const Key('itemEditorTagInput'),
                    controller: _tagCtrl,
                    enabled: !_saving,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      hintText: '输入新标签…',
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.input),
                      ),
                      constraints: BoxConstraints(minHeight: minTarget),
                    ),
                    onSubmitted: (_) => _addTagFromInput(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  key: const Key('itemEditorAddTagBtn'),
                  style: FilledButton.styleFrom(
                    minimumSize: Size(minTarget, minTarget),
                  ),
                  onPressed: _saving ? null : _addTagFromInput,
                  child: const Text('添加'),
                ),
              ],
            ),
          ],
          const Divider(height: 20),
          if (!hasRelations)
            ListTile(
              key: const Key('itemEditorRelationSummaryTile'),
              minTileHeight: minTarget,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.account_tree_outlined,
                color: scheme.onSurfaceVariant,
              ),
              title: const Text('前置 / 后续关联'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    '未关联',
                    style: text.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
              onTap: _saving ? null : () => _pickRelation(isPredecessor: true),
            )
          else ...<Widget>[
            const AppSectionHeader(
              '前置 / 后续关联',
              padding: EdgeInsets.only(bottom: 6),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final refKey in _predecessors)
                  InputChip(
                    key: ValueKey<String>('editorPred-$refKey'),
                    avatar: const Icon(Icons.arrow_upward_rounded, size: 15),
                    label: Text('前置: ${_resolveRefTitle(refKey)}'),
                    onDeleted: _saving
                        ? null
                        : () => setState(() => _predecessors.remove(refKey)),
                  ),
                for (final refKey in _successors)
                  InputChip(
                    key: ValueKey<String>('editorSucc-$refKey'),
                    avatar: const Icon(Icons.arrow_downward_rounded, size: 15),
                    label: Text('后续: ${_resolveRefTitle(refKey)}'),
                    onDeleted: _saving
                        ? null
                        : () => setState(() => _successors.remove(refKey)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  key: const Key('itemEditorAddPredecessorBtn'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size(minTarget, minTarget),
                  ),
                  onPressed: _saving
                      ? null
                      : () => _pickRelation(isPredecessor: true),
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: const Text('添加前置'),
                ),
                OutlinedButton.icon(
                  key: const Key('itemEditorAddSuccessorBtn'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size(minTarget, minTarget),
                  ),
                  onPressed: _saving
                      ? null
                      : () => _pickRelation(isPredecessor: false),
                  icon: const Icon(
                    Icons.subdirectory_arrow_right_rounded,
                    size: 18,
                  ),
                  label: const Text('添加后续'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 第 4 层：附件（并排紧凑入口）与页底删除（去除与顶栏重复的复制按钮）。
  Widget _buildAttachmentsAndDeleteCard(
    ThemeData theme,
    TextTheme text,
    ColorScheme scheme,
    double minTarget,
  ) {
    return AppSurfaceCard(
      color: scheme.surfaceContainerLowest,
      borderRadius: AppConstants.cardRadius,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_links.isNotEmpty) ...<Widget>[
            const AppSectionHeader('链接附件', padding: EdgeInsets.only(bottom: 6)),
            for (int i = 0; i < _links.length; i++)
              ListTile(
                key: ValueKey<String>('editorLinkItem-$i'),
                minTileHeight: minTarget,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.link_rounded, color: scheme.primary),
                title: Text(
                  _links[i].displayLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: _links[i].title != null
                    ? Text(
                        _links[i].url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      )
                    : null,
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: _links[i].url));
                  if (!mounted) return;
                  ref
                      .read(uiEventBusProvider)
                      .emit(const ShowSnackEvent(message: '已复制链接'));
                },
                trailing: IconButton(
                  tooltip: '删除链接',
                  style: IconButton.styleFrom(
                    minimumSize: Size(minTarget, minTarget),
                  ),
                  onPressed: _saving
                      ? null
                      : () => setState(() => _links.removeAt(i)),
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ),
          ],
          if (_imagePaths.isNotEmpty) ...<Widget>[
            if (_links.isNotEmpty) const SizedBox(height: 8),
            const AppSectionHeader('图片附件', padding: EdgeInsets.only(bottom: 6)),
            SizedBox(
              height: 84,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _imagePaths.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final path = _imagePaths[index];
                  return Stack(
                    children: <Widget>[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          width: 84,
                          height: 84,
                          color: scheme.surfaceContainerHigh,
                          child: Image.file(
                            File(path),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Center(
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    const Icon(Icons.image_outlined, size: 22),
                                    const SizedBox(height: 2),
                                    Text(
                                      path.split(RegExp(r'[\\/]')).last,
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
                        top: 2,
                        right: 2,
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
                                size: 14,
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
            const SizedBox(height: 8),
          ],
          if (_addingLink) ...<Widget>[
            const AppSectionHeader('添加链接', padding: EdgeInsets.only(bottom: 6)),
            TextField(
              key: const Key('itemEditorLinkUrlInput'),
              controller: _linkUrlCtrl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: '链接 URL',
                hintText: 'https://...',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('itemEditorLinkTitleInput'),
              controller: _linkTitleCtrl,
              decoration: const InputDecoration(labelText: '链接名称（可选）'),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: Size(minTarget, minTarget),
                  ),
                  onPressed: () => setState(() => _addingLink = false),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  key: const Key('itemEditorConfirmLinkBtn'),
                  style: FilledButton.styleFrom(
                    minimumSize: Size(minTarget, minTarget),
                  ),
                  onPressed: _commitPendingLink,
                  child: const Text('确定添加'),
                ),
              ],
            ),
          ] else ...<Widget>[
            if (_links.isNotEmpty || _imagePaths.isNotEmpty)
              const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  key: const Key('itemEditorAddLinkBtn'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size(minTarget, minTarget),
                  ),
                  onPressed: _saving
                      ? null
                      : () => setState(() => _addingLink = true),
                  icon: const Icon(Icons.add_link_rounded, size: 18),
                  label: const Text('添加链接'),
                ),
                OutlinedButton.icon(
                  key: const Key('itemEditorAddImageBtn'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size(minTarget, minTarget),
                  ),
                  onPressed: _saving ? null : _addImage,
                  icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                  label: const Text('添加图片'),
                ),
              ],
            ),
          ],
          const Divider(height: 24),
          Center(
            child: TextButton.icon(
              key: const Key('itemEditorDeleteBtn'),
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
                foregroundColor: scheme.error,
              ),
              onPressed: _saving ? null : _deleteItem,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: Text(_isEvent ? '删除日程' : '删除待办'),
            ),
          ),
        ],
      ),
    );
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}

class _CategoryPill extends StatelessWidget {
  const _CategoryPill({
    required this.color,
    required this.label,
    this.icon,
  });

  final Color color;
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
    final bg = dark
        ? Color.lerp(Theme.of(context).colorScheme.surfaceContainerHigh, color, 0.25)!
        : AppColors.lightFillFor(color);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null)
            Icon(icon, size: 12, color: color)
          else
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          const SizedBox(width: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: dark ? Colors.white : color,
            ),
          ),
        ],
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
    return AlertDialog(
      title: const Text('新建文件夹'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '位置：${widget.parentHint}',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('editorNewFolderNameInput'),
            controller: _ctrl,
            autofocus: true,
            maxLength: 24,
            decoration: const InputDecoration(
              labelText: '文件夹名称',
              hintText: '如 Q4 迭代、旅行准备…',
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
    return AlertDialog(
      title: const Text('添加图片路径'),
      content: TextField(
        key: const Key('itemEditorManualImageInput'),
        controller: _ctrl,
        decoration: const InputDecoration(
          hintText: '输入本地图片路径或文件名，如 /tmp/demo.png',
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('itemEditorManualImageConfirm'),
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: const Text('添加'),
        ),
      ],
    );
  }
}
