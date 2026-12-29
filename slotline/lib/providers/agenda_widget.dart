import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/colors.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/coalesced_prefs_writer.dart';
import '../core/utils/time_utils.dart';
import '../data/models/event_axis_models.dart';
import '../data/models/event_model.dart';
import '../features/calendar/widgets/event_block.dart' show EventBlockStyle;
import '../features/calendar/widgets/node_category_deck.dart'
    show periodSlotIconAt;
import 'event_axis_provider.dart';
import 'events_provider.dart';
import 'providers.dart';
import 'settings_provider.dart';

const widgetChannel = MethodChannel('slotline/widget');

/// 桌面小组件亮/暗画布表面色（亮色对标清单画布 #F5F6F8，暗色采用高可见深石板蓝灰 #1E242E）。
const Color widgetLightCanvas = AppColors.listCanvas;
const Color widgetDarkCanvas = Color(0xFF1E242E);
const Color widgetDarkCardSurface = Color(0xFF293140);
const Color widgetDarkCardBorder = Color(0xFF414E63);

typedef WidgetOptions = ({bool dark, bool titles});

typedef WidgetNode = ({
  UnifiedFlowNode node,
  int count,
  int badge,
  int accent,
  int fill,
  int border,
  int ink,
  bool active,
});

typedef WidgetRow = ({
  String id,
  String title,
  String display,
  bool running,
  bool isNext,
  int fill,
  int border,
  int ink,
  int circle,
  int badgeBg,
  int badgeInk,
});

typedef AgendaPreview = ({
  String date,
  String heading,
  String summary,
  bool dark,
  bool titles,
  bool manual,
  UnifiedFlowNode? node,
  int badge,
  int accent,
  int fill,
  int ink,
  int count,
  List<WidgetRow> rows,
  List<WidgetNode> nodes,
});

class WidgetPreferences extends Notifier<WidgetOptions> {
  @override
  WidgetOptions build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return (
      dark: prefs.getBool('widget.dark') ?? false,
      titles: prefs.getBool('widget.titles') ?? true,
    );
  }

  void update({bool? dark, bool? titles}) {
    final prefs = ref.read(sharedPreferencesProvider);
    if (dark != null) unawaited(prefs.setBool('widget.dark', dark));
    if (titles != null) unawaited(prefs.setBool('widget.titles', titles));
    state = (dark: dark ?? state.dark, titles: titles ?? state.titles);
  }
}

final widgetOptionsProvider =
    NotifierProvider<WidgetPreferences, WidgetOptions>(WidgetPreferences.new);

bool agendaRunning(Event e, EventAxisState state, DateTime now) =>
    state.explicitTimedEventIds.contains(e.id) &&
    !now.isBefore(e.startTime) &&
    now.isBefore(e.endTime);

bool _isExplicitRunning(
  Event e,
  Set<String> explicitTimedIds,
  DateTime? now,
) =>
    now != null &&
    explicitTimedIds.contains(e.id) &&
    !now.isBefore(e.startTime) &&
    now.isBefore(e.endTime);

String _sanitizeTitle(String raw) =>
    raw.replaceAll('\n', ' ').trim().characters.take(80).toString();

int _opaque(Color color, Color under) =>
    Color.alphaBlend(color, under).toARGB32();

AgendaPreview buildAgendaPreview(
  DateTime day,
  List<Event> events,
  Set<String> done,
  WidgetOptions options, {
  UnifiedFlowNode? node,
  String? fallbackHeading,
  List<WidgetNode> nodes = const [],
  bool manual = false,
  int badge = 0xffe8f0fe,
  int accent = 0xff1a73e8,
  int fill = 0xfff5f6f8,
  int ink = 0xff1f2937,
  Set<String> explicitTimedIds = const {},
  DateTime? now,
}) {
  final pending = events.where((e) => !done.contains(e.id)).toList();
  final ordered = now == null
      ? pending
      : <Event>[
          ...pending.where((e) => _isExplicitRunning(e, explicitTimedIds, now)),
          ...pending.where((e) => !_isExplicitRunning(e, explicitTimedIds, now)),
        ];
  final completed = events.length - ordered.length;
  final dark = options.dark;
  final canvasBg = dark ? widgetDarkCanvas : widgetLightCanvas;

  final rows = <WidgetRow>[
    if (options.titles)
      for (final (index, event) in ordered.take(40).indexed)
        () {
          final clean = _sanitizeTitle(event.title);
          final running = _isExplicitRunning(event, explicitTimedIds, now);
          final display = running
              ? '进行中  $clean'
              : explicitTimedIds.contains(event.id)
              ? '${TimeUtils.hhmm(event.startTime)}  $clean'
              : clean;
          final isNext = index == 0;
          final base = Color(event.color);
          final lightAccent = AppColors.selectedBorderFor(base, dark: false);
          final darkAccent = AppColors.sidebarClassicDarkAccentFor(base);

          final int rowFill;
          final int rowBorder;
          final int rowInk;
          final int rowCircle;
          final int nextBadgeBg;
          final int nextBadgeInk;

          if (isNext) {
            if (dark) {
              final nextFill = Color.lerp(
                AppColors.sidebarClassicDarkFillFor(base),
                Colors.white,
                0.08,
              )!;
              rowFill = _opaque(nextFill, canvasBg);
              rowBorder = _opaque(darkAccent.withValues(alpha: 0.65), nextFill);
              rowInk = 0xFFF8FAFC;
              rowCircle = darkAccent.toARGB32();
              nextBadgeBg = darkAccent.toARGB32();
              nextBadgeInk = 0xFF0F172A;
            } else {
              rowFill = AppColors.lightFillFor(base).toARGB32();
              rowBorder = AppColors.lightRingFor(base).toARGB32();
              rowInk = EventBlockStyle.titleColor(base, dark: false).toARGB32();
              rowCircle = lightAccent.toARGB32();
              nextBadgeBg = lightAccent.toARGB32();
              nextBadgeInk = 0xFFFFFFFF;
            }
          } else {
            if (dark) {
              rowFill = widgetDarkCardSurface.toARGB32();
              rowBorder = widgetDarkCardBorder.toARGB32();
              rowInk = 0xFFF8FAFC;
              rowCircle = darkAccent.toARGB32();
              nextBadgeBg = darkAccent.toARGB32();
              nextBadgeInk = 0xFF0F172A;
            } else {
              rowFill = AppColors.cardSurface.toARGB32();
              rowBorder = 0xFFE6EAF0;
              rowInk = AppColors.textPrimary.toARGB32();
              rowCircle = lightAccent.toARGB32();
              nextBadgeBg = lightAccent.toARGB32();
              nextBadgeInk = 0xFFFFFFFF;
            }
          }

          return (
            id: event.id,
            title: clean,
            display: display,
            running: running,
            isNext: isNext,
            fill: rowFill,
            border: rowBorder,
            ink: rowInk,
            circle: rowCircle,
            badgeBg: nextBadgeBg,
            badgeInk: nextBadgeInk,
          );
        }(),
  ];

  final heading =
      node?.title ??
      fallbackHeading ??
      '${day.month}月${day.day}日  ·  ${ordered.length} 项待办';
  return (
    date: formatAxisDateKey(day),
    heading: heading,
    summary: events.isEmpty
        ? '今天还没有安排'
        : ordered.isEmpty
        ? '今日安排已全部完成'
        : !options.titles
        ? '已完成 $completed / ${events.length} 项'
        : rows.first.title,
    dark: dark,
    titles: options.titles,
    manual: manual,
    node: node,
    badge: badge,
    accent: accent,
    fill: fill,
    ink: ink,
    count: ordered.length,
    rows: rows,
    nodes: nodes,
  );
}

// 桌面小组件在当天内跨实例共享手动节点选择，与悬浮窗相互独立。
final _desktopSelection = StateProvider<String?>(
  (ref) => ref.watch(sharedPreferencesProvider).getString('widget.node'),
);

String? desktopSelection(Ref ref, DateTime now) {
  final prefix = '${formatAxisDateKey(now)}|';
  final value = ref.read(_desktopSelection);
  return value != null && value.startsWith(prefix)
      ? value.substring(prefix.length)
      : null;
}

Future<void> selectDesktopNode(Ref ref, DateTime now, String? key) async {
  final prefs = ref.read(sharedPreferencesProvider);
  final value = key == null ? null : '${formatAxisDateKey(now)}|$key';
  ref.read(_desktopSelection.notifier).state = value;
  if (value == null) {
    await prefs.remove('widget.node');
  } else {
    await prefs.setString('widget.node', value);
  }
  await refreshDesktopAgenda(ref, now);
}

UnifiedFlowNode? resolveAgendaNode(
  List<UnifiedFlowNode> nodes,
  Map<String, List<Event>> grouped,
  EventAxisState state,
  DateTime now,
  String? key,
) {
  final slot = EventAxisNotifier.matchPeriodSlotOrNull(
    now,
    state.activePeriodSlots,
  );
  return nodes.where((n) => n.nodeKey == key).firstOrNull ??
      nodes
          .where(
            (n) => (grouped[n.nodeKey] ?? const <Event>[]).any(
              (e) =>
                  !state.doneEventIds.contains(e.id) &&
                  agendaRunning(e, state, now),
            ),
          )
          .firstOrNull ??
      nodes
          .where((n) => n.isPeriod && n.periodSlot?.id == slot?.id)
          .firstOrNull ??
      nodes.firstOrNull;
}

AgendaPreview _desktopPreview(Ref ref, DateTime now, List<Event> events) {
  final day = TimeUtils.dayStartOf(now);
  final state = ref.read(eventAxisProvider);
  final nodes = ref
      .read(eventAxisProvider.notifier)
      .resolveUnifiedFlowNodes(day);
  final groups = EventAxisNotifier.groupEventsByUnifiedNodes(
    events,
    nodes,
    state,
  );
  final manualKey = desktopSelection(ref, now);
  final node = resolveAgendaNode(nodes, groups, state, now, manualKey);
  final options = ref.read(widgetOptionsProvider);
  final dark = options.dark;
  final canvasBg = dark ? widgetDarkCanvas : widgetLightCanvas;
  final style = DeckColorStyle.fromStorageKey(
    ref.read(settingsProvider).deckColorStyle,
  );
  final scheme = (dark ? AppTheme.dark() : AppTheme.light()).colorScheme;

  WidgetNode describe(UnifiedFlowNode n) {
    final isActive = n == node;
    final visual = AppColors.resolveDeckVisual(
      style: style,
      accent: Color(n.colorArgb),
      dark: dark,
      selected: isActive,
      scheme: scheme,
    );
    // 暗色节点卡整体提亮一档并配高可见描边，确保在暗色画布上清爽辨识。
    final fillColor = dark
        ? Color.lerp(visual.fill, Colors.white, isActive ? 0.12 : 0.06)!
        : visual.fill;
    final borderColor = isActive
        ? visual.iconColor
        : (dark
              ? Color.alphaBlend(
                  visual.iconColor.withValues(alpha: 0.34),
                  fillColor,
                )
              : Color.alphaBlend(
                  visual.iconColor.withValues(alpha: 0.22),
                  fillColor,
                ));
    final badgeColor = dark
        ? Color.alphaBlend(Colors.white.withValues(alpha: 0.16), fillColor)
        : visual.iconBg;
    return (
      node: n,
      count: (groups[n.nodeKey] ?? const <Event>[])
          .where((e) => !state.doneEventIds.contains(e.id))
          .length,
      badge: _opaque(badgeColor, canvasBg),
      accent: _opaque(visual.iconColor, fillColor),
      fill: _opaque(fillColor, canvasBg),
      border: _opaque(borderColor, canvasBg),
      ink: _opaque(visual.textColor, fillColor),
      active: isActive,
    );
  }

  final describedNodes = nodes.map(describe).toList(growable: false);
  final active = node == null
      ? null
      : describedNodes.where((item) => item.active).firstOrNull;
  return buildAgendaPreview(
    day,
    groups[node?.nodeKey] ?? const <Event>[],
    state.doneEventIds,
    options,
    node: node,
    fallbackHeading: '暂无节点',
    nodes: describedNodes,
    manual: node != null && manualKey == node.nodeKey,
    badge: active?.badge ?? (dark ? 0xff2a3c55 : 0xffe8f0fe),
    accent: active?.accent ?? (dark ? 0xff7cb8ff : 0xff1a73e8),
    fill: active?.fill ?? (dark ? 0xff293140 : 0xfff5f6f8),
    ink: active?.ink ?? (dark ? 0xfff8fafc : 0xff1f2937),
    explicitTimedIds: state.explicitTimedEventIds,
    now: now,
  );
}

final agendaPreviewProvider = Provider.autoDispose<AgendaPreview?>((ref) {
  final now = ref.watch(currentTimeProvider);
  final events = ref
      .watch(eventsProvider(TimeUtils.dayStartOf(now)))
      .asData
      ?.value;
  ref.watch(widgetOptionsProvider);
  ref.watch(_desktopSelection);
  ref.watch(eventAxisProvider);
  ref.watch(settingsProvider.select((s) => s.deckColorStyle));
  return events == null ? null : _desktopPreview(ref, now, events);
});

Future<void> publishPreview(AgendaPreview preview) async {
  try {
    await widgetChannel.invokeMethod<void>('publish', {
      'date': preview.date,
      'heading': preview.heading,
      'range': preview.node?.rangeLabel ?? '',
      'key': preview.node?.nodeKey,
      'isPeriod': preview.node?.isPeriod ?? true,
      'count': preview.count,
      'badge': preview.badge,
      'accent': preview.accent,
      'fill': preview.fill,
      'ink': preview.ink,
      'icon': preview.node == null
          ? Icons.layers_outlined.codePoint
          : periodSlotIconAt(preview.node!.iconIndex).codePoint,
      'manual': preview.manual,
      'titles': preview.titles,
      'dark': preview.dark,
      'summary': preview.summary,
      'rows': [
        for (final row in preview.rows)
          {
            'id': row.id,
            'title': row.title,
            'display': row.display,
            'running': row.running,
            'isNext': row.isNext,
            'fill': row.fill,
            'border': row.border,
            'ink': row.ink,
            'circle': row.circle,
            'badgeBg': row.badgeBg,
            'badgeInk': row.badgeInk,
          },
      ],
      'nodes': [
        for (final item in preview.nodes)
          {
            'key': item.node.nodeKey,
            'title': item.node.title,
            'range': item.node.rangeLabel ?? '',
            'icon': periodSlotIconAt(item.node.iconIndex).codePoint,
            'badge': item.badge,
            'accent': item.accent,
            'fill': item.fill,
            'border': item.border,
            'ink': item.ink,
            'count': item.count,
            'active': item.active,
          },
      ],
    });
  } on MissingPluginException {
    // Flutter 测试环境无 Android 宿主。
  }
}

Future<bool> refreshDesktopAgenda(
  Ref ref,
  DateTime now, {
  String? date,
  String? key,
  String? id,
}) async {
  final day = TimeUtils.dayStartOf(now);
  final events = await ref.read(eventRepositoryProvider).getEventsForDate(day);
  AgendaPreview snapshot() => _desktopPreview(ref, now, events);
  final current = snapshot();
  final valid =
      id == null ||
      (date == current.date &&
          (key == null || key == current.node?.nodeKey) &&
          current.rows.any((row) => row.id == id));
  if (valid && id != null) {
    ref.read(eventAxisProvider.notifier).setEventDone(id, true);
    PrefsFlushRegistry.flushAll();
  }
  await publishPreview(snapshot());
  return valid;
}
