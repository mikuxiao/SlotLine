import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/colors.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/coalesced_prefs_writer.dart';
import '../core/utils/time_utils.dart';
import '../data/models/event_axis_models.dart';
import '../data/models/event_model.dart';
import '../features/calendar/widgets/node_category_deck.dart'
    show periodSlotIconAt;
import 'agenda_widget.dart';
import 'event_axis_provider.dart';
import 'file_shelf_provider.dart';
import 'providers.dart';
import 'settings_provider.dart';

bool get supportsFloatingAgenda =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
const _channel = MethodChannel('slotline/agenda');

final floatingAgendaProvider = Provider<void>((ref) {
  _channel.setMethodCallHandler(
    (call) => handleAgenda(ref, call, DateTime.now()),
  );
  ref.onDispose(() => _channel.setMethodCallHandler(null));
});

/// 后台写入后立即刷盘并推送到桌面小组件，避免主界面帧回调暂停导致桌面不同步。
Future<void> _syncDesktopAfterWrite(Ref ref, DateTime now) async {
  PrefsFlushRegistry.flushAll();
  try {
    await refreshDesktopAgenda(ref, now);
  } catch (error) {
    debugPrint('桌面日程同步失败: $error');
  }
}

Future<Object?> handleAgenda(Ref ref, MethodCall call, DateTime now) async {
  final day = TimeUtils.dayStartOf(now);
  final args = call.arguments as Map;
  final text = (args['text'] as String?)?.trim() ?? '';
  final desktop = args['desktop'] == true;
  final key = args['key'] as String?;

  if (const {'idea', 'event', 'node'}.contains(call.method) && text.isEmpty) {
    throw ArgumentError('请输入内容');
  }

  if (call.method == 'idea') {
    final shelf = ref.read(fileShelfProvider.notifier);
    final folder =
        ref
            .read(fileShelfProvider)
            .childFoldersOf(null)
            .where((f) => f.name == '想法')
            .firstOrNull ??
        shelf.addFolder(name: '想法')!;
    shelf.addTodo(folderId: folder.id, title: text);
    PrefsFlushRegistry.flushAll();
    return null;
  }

  final axis = ref.read(eventAxisProvider.notifier);
  if (call.method == 'node') {
    final created = UnifiedFlowNode.trigger(axis.addTrigger(day, text)).nodeKey;
    PrefsFlushRegistry.flushAll();
    if (desktop) {
      await selectDesktopNode(ref, now, created);
    } else {
      await _syncDesktopAfterWrite(ref, now);
    }
    return created;
  }

  final events = await ref.read(eventRepositoryProvider).getEventsForDate(day);
  if (call.method == 'event') {
    if ((args['date'] as String?) != formatAxisDateKey(day) ||
        key == null ||
        !await axis.createNodeEvent(day, key, text, events)) {
      throw StateError('请重新选择节点');
    }
    await _syncDesktopAfterWrite(ref, now);
    return key;
  }

  if (!const {
    'read',
    'complete',
    'editTarget',
    'rename',
  }.contains(call.method)) {
    throw MissingPluginException();
  }

  final nodes = axis.resolveUnifiedFlowNodes(day);
  final state = ref.read(eventAxisProvider);
  final grouped = EventAxisNotifier.groupEventsByUnifiedNodes(
    events,
    nodes,
    state,
  );

  if (call.method == 'editTarget' || call.method == 'rename') {
    final item = grouped[key]?.where((e) => e.id == args['id']).firstOrNull;
    if (args['date'] != formatAxisDateKey(day) ||
        item == null ||
        state.doneEventIds.contains(item.id) ||
        !ref.read(widgetOptionsProvider).titles) {
      throw StateError('日程已变化，请刷新');
    }
    if (call.method == 'editTarget') return item.title;
    if (text.isEmpty || item.title != args['original']) {
      throw StateError('标题已变化，请重新打开');
    }
    if (text != item.title) {
      await ref
          .read(eventRepositoryProvider)
          .updateEvent(item.copyWith(title: text));
      await _syncDesktopAfterWrite(ref, now);
    }
    return null;
  }

  if (call.method == 'complete') {
    // 仅完成展示快照内的条目，绝不误勾新增或已移出的待办。
    final ids = (args['ids'] as List).cast<String>().toSet();
    final members = grouped[key]?.map((e) => e.id).toSet();
    if (args['date'] != formatAxisDateKey(day) ||
        key == null ||
        members == null ||
        ids.isEmpty ||
        !members.containsAll(ids)) {
      throw StateError('节点内容已变化');
    }
    axis.setEventsDone(ids, true);
    await _syncDesktopAfterWrite(ref, now);
    return null;
  }

  bool running(Event e) => agendaRunning(e, state, now);
  final selected = resolveAgendaNode(
    nodes,
    grouped,
    state,
    now,
    key ?? (desktop ? desktopSelection(ref, now) : null),
  );
  for (final list in grouped.values) {
    list.removeWhere((e) => state.doneEventIds.contains(e.id));
  }
  final items = grouped[selected?.nodeKey] ?? <Event>[];
  final ordered = [...items.where(running), ...items.where((e) => !running(e))];
  final settings = ref.read(settingsProvider);
  final dark = switch (settings.themeMode) {
    'dark' => true,
    'light' => false,
    _ =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark,
  };
  final scheme = (dark ? AppTheme.dark() : AppTheme.light()).colorScheme;
  final style = DeckColorStyle.fromStorageKey(settings.deckColorStyle);
  Map<String, Object?> appearance(UnifiedFlowNode node) {
    final visual = AppColors.resolveDeckVisual(
      style: style,
      accent: Color(node.colorArgb),
      dark: dark,
      selected: node == selected,
      scheme: scheme,
    );
    return {
      'key': node.nodeKey,
      'title': node.title,
      'range': node.rangeLabel,
      'icon': periodSlotIconAt(node.iconIndex).codePoint,
      'fill': visual.fill.toARGB32(),
      'ink': visual.textColor.toARGB32(),
      'accent': visual.iconColor.toARGB32(),
      'badge': visual.iconBg.toARGB32(),
    };
  }

  return {
    'dark': dark,
    'icons': {
      'down': Icons.expand_more_rounded.codePoint,
      'collapse': Icons.remove_rounded.codePoint,
      'close': Icons.close_rounded.codePoint,
      'nodes': Icons.layers_outlined.codePoint,
      'node': Icons.library_add_outlined.codePoint,
      'event': Icons.add_rounded.codePoint,
      'pending': Icons.radio_button_unchecked_rounded.codePoint,
      'save': Icons.check_rounded.codePoint,
      'idea': Icons.lightbulb_outline_rounded.codePoint,
      'now': Icons.my_location_rounded.codePoint,
      'checked': Icons.check_circle_rounded.codePoint,
      'next': Icons.chevron_right_rounded.codePoint,
    },
    'date': formatAxisDateKey(day),
    'key': selected?.nodeKey,
    'title': selected?.title ?? '暂无节点',
    'nodes': [for (final n in nodes) appearance(n)],
    'itemIds': [for (final e in ordered) e.id],
    'items': [
      for (final e in ordered)
        running(e)
            ? '进行中  ${e.title}'
            : state.explicitTimedEventIds.contains(e.id)
            ? '${TimeUtils.hhmm(e.startTime)}  ${e.title}'
            : e.title,
    ],
  };
}

class FloatingAgendaTile extends StatefulWidget {
  const FloatingAgendaTile({super.key, this.builder});

  final Widget Function(bool enabled, ValueChanged<bool>? onChanged)? builder;
  @override
  State<FloatingAgendaTile> createState() => _FloatingAgendaTileState();
}

class _FloatingAgendaTileState extends State<FloatingAgendaTile> {
  bool enabled = false;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    _update(null);
  }

  Future<void> _update(bool? value) async {
    setState(() => busy = true);
    try {
      final result = await _channel.invokeMethod<bool>('enabled', value);
      if (!mounted) return;
      enabled = result ?? false;
      if (value == true && !enabled) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('请允许轻刻显示在其他应用上层')));
      }
    } on MissingPluginException {
      enabled = false;
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法打开悬浮窗，请检查系统权限')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ValueChanged<bool>? onChanged = busy ? null : _update;
    return widget.builder?.call(enabled, onChanged) ??
        SwitchListTile(
          key: const Key('settingsFloatingAgenda'),
          contentPadding: EdgeInsets.zero,
          title: const Text('日程悬浮窗'),
          subtitle: const Text('切到后台时显示，点按输入，拖动移位'),
          value: enabled,
          onChanged: onChanged,
        );
  }
}
