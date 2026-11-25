import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/providers.dart';

/// 标准路由负责焦点移交与返回；编辑中的草稿不离开弹层。
Future<void> showEventEditSheet(BuildContext context, Event event) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // SDK 的下滑关闭直接 pop，会绕过 PopScope 的保存保护。
    enableDrag: false,
    showDragHandle: false,
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (context) => EventEditSheet(event: event),
  );
}

class EventEditSheet extends ConsumerStatefulWidget {
  const EventEditSheet({super.key, required this.event});

  final Event event;

  @override
  ConsumerState<EventEditSheet> createState() => _EventEditSheetState();
}

class _EventEditSheetState extends ConsumerState<EventEditSheet> {
  late final TextEditingController _title;
  late DateTime _start;
  late DateTime _end;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.event.title);
    _start = widget.event.startTime;
    _end = widget.event.endTime;
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _changeTime(bool isStart, DateTime value) {
    setState(() {
      if (isStart) {
        final duration = _end.difference(_start);
        _start = value;
        _end = value.add(duration);
      } else {
        _end = value;
      }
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
      helpText: isStart ? '开始日期' : '结束日期',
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
      helpText: isStart ? '开始时间' : '结束时间',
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
    // 保留 SDK 的选择器与模式切换。低矮视口不压缩其内部固定高度，
    // 键盘避让由外层统一负责，溢出内容可滚动，正常高度仍居中。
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

  Future<void> _save() async {
    if (_saving) return;
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = '请输入标题');
      return;
    }
    if (!isValidEventRange(_start, _end)) {
      setState(
        () => _error = '结束时间须至少晚于开始时间 ${AppConstants.minEventMinutes} 分钟',
      );
      return;
    }
    final before = widget.event;
    final after = before.copyWith(
      title: title,
      startTime: _start,
      endTime: _end,
    );
    if (after == before) {
      Navigator.of(context).pop();
      return;
    }

    // 保存期间不再依赖 WidgetRef：数据库推流可能重建甚至卸载原入口。
    final repository = ref.read(eventRepositoryProvider);
    final undo = ref.read(undoStackProvider.notifier);
    final bus = ref.read(uiEventBusProvider);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await repository.updateEvent(after);
      undo.push(UndoAction(before: before, after: after));
      bus.emit(const ShowSnackEvent(message: '已更新记录', canUndo: true));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '保存失败，请重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final m = UiScale.minTouchTargetOf(context);
    final buttonStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(m, m)),
    );

    Widget picker({
      required String name,
      required String label,
      required String value,
      required IconData icon,
      required VoidCallback onTap,
    }) => ListTile(
      key: Key(name),
      minTileHeight: m,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      title: Text(label, style: text.bodyMedium),
      subtitle: Text(value, style: text.bodyLarge),
      trailing: Icon(icon),
      enabled: !_saving,
      onTap: _saving ? null : onTap,
    );

    Widget endpoint(bool isStart) {
      final value = isStart ? _start : _end;
      final prefix = isStart ? '开始' : '结束';
      final name = isStart ? 'Start' : 'End';
      final date = picker(
        name: 'eventEdit${name}Date',
        label: '$prefix日期',
        value: '${value.year}-${_two(value.month)}-${_two(value.day)}',
        icon: Icons.calendar_today_rounded,
        onTap: () => _pickDate(isStart),
      );
      final time = picker(
        name: 'eventEdit${name}Time',
        label: '$prefix时间',
        value: '${_two(value.hour)}:${_two(value.minute)}',
        icon: Icons.schedule_rounded,
        onTap: () => _pickTime(isStart),
      );
      return LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth >= 360
            ? Row(
                children: [
                  Expanded(child: date),
                  Expanded(child: time),
                ],
              )
            : Column(children: [date, time]),
      );
    }

    return PopScope(
      canPop: !_saving,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            key: const Key('eventEditScroll'),
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppSheetHeader(
                  title: '编辑记录',
                  onClose: _saving ? null : () => Navigator.of(context).pop(),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('eventEditTitle'),
                  controller: _title,
                  enabled: !_saving,
                  style: text.bodyLarge,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    labelText: '标题',
                    labelStyle: text.bodyLarge,
                    isDense: false,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.input),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.input),
                      borderSide: BorderSide(color: theme.colorScheme.outline),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.input),
                      borderSide: BorderSide(
                        color: theme.colorScheme.primary,
                        width: 2,
                      ),
                    ),
                    contentPadding: const EdgeInsets.all(16),
                    constraints: BoxConstraints(minHeight: m),
                  ),
                ),
                const SizedBox(height: 12),
                AppSurfaceCard(
                  color: theme.colorScheme.surfaceContainerLowest,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      endpoint(true),
                      const Divider(height: 1),
                      endpoint(false),
                    ],
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        key: const Key('eventEditError'),
                        style: text.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                OverflowBar(
                  spacing: 8,
                  overflowSpacing: 8,
                  alignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      key: const Key('eventEditCancel'),
                      style: buttonStyle,
                      onPressed: _saving
                          ? null
                          : () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      key: const Key('eventEditSave'),
                      style: buttonStyle,
                      onPressed: _saving ? null : _save,
                      child: Text(_saving ? '保存中…' : '保存'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}
