import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/fragment_utils.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/file_shelf_provider.dart';

/// 侧边栏（D52）：左上角菜单图标拉出，全屏高度（Scaffold `drawer`，状态栏也铺满）。
/// 只开按钮入口、不开左边缘拖拽——左边缘 52dp 是刻度列，横滑换日要优先。
class SideDrawer extends ConsumerWidget {
  const SideDrawer({
    super.key,
    this.onSelectEvent,
    this.onEditEvent,
    this.onSwitchMode,
  });

  final ValueChanged<Event>? onSelectEvent;
  final ValueChanged<Event>? onEditEvent;
  final ValueChanged<TimelineViewMode>? onSwitchMode;

  void _switch(BuildContext context, TimelineViewMode mode) {
    Scaffold.of(context).closeDrawer();
    onSwitchMode?.call(mode);
  }

  void _comingSoon(BuildContext context, String name) {
    Scaffold.of(context).closeDrawer();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$name将在后续里程碑开放'),
          behavior: SnackBarBehavior.floating,
          duration: AppConstants.undoSnackbarDuration,
        ),
      );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(currentDateProvider);
    final isTimelineTab =
        ref.watch(mainNavTabProvider) == MainNavTab.timeline;
    final viewMode = ref.watch(timelineViewModeProvider);
    final target = UiScale.minTouchTargetOf(context);

    return Drawer(
      backgroundColor: context.isDark
          ? Theme.of(context).scaffoldBackgroundColor
          : AppColors.listCanvas,
      child: SafeArea(
        // SafeArea 只收顶部：底部留给系统导航手势区，左右仍按 Drawer 默认内缩
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppConstants.md,
            AppConstants.md,
            AppConstants.md,
            AppConstants.xl,
          ),
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: _ViewGridCard(
                    tileKey: const Key('drawerWeekView'),
                    iconType: _DrawerIconType.week,
                    label: '周视图',
                    onTap: () => _comingSoon(context, '周视图'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ViewGridCard(
                    tileKey: const Key('drawerThreeDayView'),
                    iconType: _DrawerIconType.threeDay,
                    label: '3天视图',
                    onTap: () => _comingSoon(context, '3天视图'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: _ViewGridCard(
                    tileKey: const Key('drawerScheduleView'),
                    iconType: _DrawerIconType.schedule,
                    label: '日程',
                    selected:
                        isTimelineTab && viewMode == TimelineViewMode.timeline,
                    onTap: () => _switch(context, TimelineViewMode.timeline),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ViewGridCard(
                    tileKey: const Key('drawerMonthView'),
                    iconType: _DrawerIconType.month,
                    label: '月视图',
                    onTap: () => _comingSoon(context, '月视图'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _ViewGridCard(
              tileKey: const Key('drawerChecklistView'),
              iconType: _DrawerIconType.checklist,
              label: '清单',
              selected: isTimelineTab && viewMode.isChecklist,
              onTap: () => _switch(context, TimelineViewMode.period),
            ),
            const SizedBox(height: AppConstants.sm),
            const Divider(),
            const SizedBox(height: AppConstants.sm),
            AppSurfaceCard(
              padding: const EdgeInsets.all(AppConstants.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '${day.month}月${day.day}日 ${TimeUtils.weekdayFull(day)}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: AppConstants.xs),
                  TextButton.icon(
                    key: const Key('drawerToday'),
                    style: TextButton.styleFrom(
                      minimumSize: Size(target, target),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppConstants.sm,
                      ),
                    ),
                    icon: _DrawerVectorIcon(
                      type: _DrawerIconType.today,
                      color: Theme.of(context).colorScheme.primary,
                      size: 17,
                    ),
                    label: const Text('回到今天'),
                    onPressed: () {
                      ref.read(currentDateProvider.notifier).state =
                          TimeUtils.dayStartOf(DateTime.now());
                      Scaffold.of(context).closeDrawer();
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppConstants.lg),
            const Divider(),
            // 折叠态零事件流订阅、零碎片排序与零多余 ListTile 构建，展开后按需加载
            _LazyDayRecordsTile(
              day: day,
              minTileHeight: target,
              onSelectEvent: onSelectEvent,
              onEditEvent: onEditEvent,
            ),
          ],
        ),
      ),
    );
  }
}

class _LazyDayRecordsTile extends ConsumerStatefulWidget {
  const _LazyDayRecordsTile({
    required this.day,
    required this.minTileHeight,
    required this.onSelectEvent,
    required this.onEditEvent,
  });

  final DateTime day;
  final double minTileHeight;
  final ValueChanged<Event>? onSelectEvent;
  final ValueChanged<Event>? onEditEvent;

  @override
  ConsumerState<_LazyDayRecordsTile> createState() =>
      _LazyDayRecordsTileState();
}

class _LazyDayRecordsTileState extends ConsumerState<_LazyDayRecordsTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final List<Widget> children;
    if (!_expanded) {
      children = const <Widget>[];
    } else {
      final events = ref.watch(eventsProvider(widget.day));
      final records = events.valueOrNull ?? const <Event>[];
      final bands = buildFragmentBands(records);
      final expandedBands = ref.watch(expandedBandsProvider(widget.day));
      final target = widget.minTileHeight;
      children = <Widget>[
        if (events.isLoading) const LinearProgressIndicator(),
        if (events.hasError) const Text('记录加载失败'),
        if (!events.isLoading && !events.hasError && records.isEmpty)
          const ListTile(title: Text('当天暂无记录')),
        for (final event in records)
          ListTile(
            key: ValueKey('record-${event.id}'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppConstants.xs,
            ),
            minTileHeight: target,
            title: Text(event.title),
            subtitle: Text(
              '${TimeUtils.monthDay(event.startTime)} ${TimeUtils.hhmm(event.startTime)} – '
              '${TimeUtils.monthDay(event.endTime)} ${TimeUtils.hhmm(event.endTime)}',
            ),
            onTap: () {
              Scaffold.of(context).closeDrawer();
              widget.onSelectEvent?.call(event);
            },
            trailing: IconButton(
              key: ValueKey('edit-${event.id}'),
              tooltip: '编辑${event.title}',
              style: IconButton.styleFrom(minimumSize: Size(target, target)),
              icon: const Icon(Icons.edit_outlined),
              onPressed: () {
                Scaffold.of(context).closeDrawer();
                widget.onEditEvent?.call(event);
              },
            ),
          ),
        for (final band in bands)
          ListTile(
            key: ValueKey('toggle-${band.id}'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppConstants.xs,
            ),
            minTileHeight: target,
            title: Text(
              '${expandedBands.contains(band.id) ? '收起' : '展开'}碎片记录',
            ),
            subtitle: Text(
              '${TimeUtils.hhmm(band.startTime)} – ${TimeUtils.hhmm(band.endTime)}',
            ),
            onTap: () {
              ref
                  .read(expandedBandsProvider(widget.day).notifier)
                  .state = expandedBands.contains(band.id)
                  ? (<String>{...expandedBands}..remove(band.id))
                  : <String>{...expandedBands, band.id};
            },
          ),
      ];
    }

    return ExpansionTile(
      key: const Key('dayRecords'),
      tilePadding: const EdgeInsets.symmetric(horizontal: AppConstants.xs),
      minTileHeight: widget.minTileHeight,
      initiallyExpanded: _expanded,
      onExpansionChanged: (v) {
        if (_expanded != v) setState(() => _expanded = v);
      },
      title: const Text('当前日记录'),
      children: children,
    );
  }
}

class _ViewGridCard extends StatelessWidget {
  const _ViewGridCard({
    required this.tileKey,
    required this.iconType,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final Key tileKey;
  final _DrawerIconType iconType;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final minHeight = UiScale.minTouchTargetOf(context);

    final bgColor = selected
        ? (dark
            ? scheme.primary.withValues(alpha: 0.16)
            : const Color(0xFFF0F6FF))
        : (dark ? scheme.surfaceContainerLow : AppColors.cardSurface);
    final borderColor = selected
        ? scheme.primary.withValues(alpha: dark ? 0.55 : 0.45)
        : (dark
            ? scheme.outlineVariant.withValues(alpha: 0.55)
            : const Color(0xFFE4E7EC));
    final fgColor = selected ? scheme.primary : scheme.onSurfaceVariant;

    return Material(
      key: tileKey,
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(color: borderColor, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: <Widget>[
                _DrawerVectorIcon(type: iconType, color: fgColor, size: 21),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: fgColor,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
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

enum _DrawerIconType { week, threeDay, schedule, month, checklist, today }

/// 轻刻（SlotLine）侧边栏定制线性图标：统一圆角与时间块几何语言。
class _DrawerVectorIcon extends StatelessWidget {
  const _DrawerVectorIcon({
    required this.type,
    required this.color,
    this.size = 21,
  });

  final _DrawerIconType type;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(size),
        painter: _DrawerVectorIconPainter(type: type, color: color),
      ),
    );
  }
}

class _DrawerVectorIconPainter extends CustomPainter {
  const _DrawerVectorIconPainter({required this.type, required this.color});

  final _DrawerIconType type;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * k
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    void line(double x1, double y1, double x2, double y2) =>
        canvas.drawLine(Offset(x1 * k, y1 * k), Offset(x2 * k, y2 * k), stroke);

    void rrect(double x, double y, double w, double h, double r) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x * k, y * k, w * k, h * k),
            Radius.circular(r * k),
          ),
          stroke,
        );

    void dot(double cx, double cy, double r) =>
        canvas.drawCircle(Offset(cx * k, cy * k), r * k, fill);

    switch (type) {
      case _DrawerIconType.week:
        line(4, 6.5, 20, 6.5);
        rrect(4.5, 10, 3, 8.5, 1.2);
        rrect(10.5, 10, 3, 5.5, 1.2);
        rrect(16.5, 10, 3, 10, 1.2);
      case _DrawerIconType.threeDay:
        rrect(3.5, 4.5, 4.2, 15, 1.4);
        rrect(9.9, 4.5, 4.2, 10.5, 1.4);
        rrect(16.3, 8.5, 4.2, 11, 1.4);
      case _DrawerIconType.schedule:
        line(5.5, 4.5, 5.5, 19.5);
        dot(5.5, 8.5, 1.4);
        dot(5.5, 15.5, 1.4);
        rrect(9.5, 5.5, 11, 5.5, 1.6);
        rrect(9.5, 13, 8.5, 5.5, 1.6);
      case _DrawerIconType.month:
        rrect(3.5, 4.5, 17, 15, 3);
        line(3.5, 9.5, 20.5, 9.5);
        for (final y in const <double>[13, 16.5]) {
          for (final x in const <double>[8, 12, 16]) {
            dot(x, y, 1.2);
          }
        }
      case _DrawerIconType.checklist:
        canvas.drawCircle(Offset(6.2 * k, 7.5 * k), 2.2 * k, stroke);
        line(11, 7.5, 20.5, 7.5);
        final check = Path()
          ..moveTo(4.3 * k, 15.8 * k)
          ..lineTo(5.9 * k, 17.4 * k)
          ..lineTo(9.0 * k, 14.1 * k);
        canvas.drawPath(check, stroke);
        line(11, 16, 20.5, 16);
      case _DrawerIconType.today:
        canvas.drawCircle(Offset(12 * k, 12 * k), 8 * k, stroke);
        final hand = Path()
          ..moveTo(12 * k, 7.5 * k)
          ..lineTo(12 * k, 12.3 * k)
          ..lineTo(15.2 * k, 14.3 * k);
        canvas.drawPath(hand, stroke);
    }
  }

  @override
  bool shouldRepaint(_DrawerVectorIconPainter old) =>
      old.type != type || old.color != color;
}
