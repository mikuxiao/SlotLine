import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/utils/fragment_utils.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/settings_provider.dart';

/// 侧边栏（D52）：左上角菜单图标拉出，全屏高度（Scaffold `drawer`，状态栏也铺满）。
/// 只开按钮入口、不开左边缘拖拽——左边缘 52dp 是刻度列，横滑换日要优先。
class SideDrawer extends ConsumerWidget {
  const SideDrawer({super.key, this.onSelectEvent, this.onEditEvent});

  final ValueChanged<Event>? onSelectEvent;
  final ValueChanged<Event>? onEditEvent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(currentDateProvider);
    final settings = ref.watch(settingsProvider);
    final zoom = ref.watch(zoomLevelProvider);
    final scheme = Theme.of(context).colorScheme;
    final target = UiScale.minTouchTargetOf(context);
    final events = ref.watch(eventsProvider(day));
    final records = events.value ?? const <Event>[];
    final bands = buildFragmentBands(records);
    final expanded = ref.watch(expandedBandsProvider(day));

    return Drawer(
      child: SafeArea(
        // SafeArea 只收顶部：底部留给系统导航手势区，左右仍按 Drawer 默认内缩
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppConstants.lg,
            AppConstants.md,
            AppConstants.lg,
            AppConstants.xl,
          ),
          children: <Widget>[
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
                    icon: const Icon(Icons.today_rounded, size: 18),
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
            const AppSectionHeader('时间轴密度'),
            AppSegmentedControl<double>(
              key: const Key('densitySegmented'),
              emptySelectionAllowed: true,
              options: const <AppSegmentOption<double>>[
                AppSegmentOption('标准', AppConstants.defaultZoom),
                AppSegmentOption('紧凑', AppConstants.denseZoom),
              ],
              selected: zoom,
              onChanged: (value) {
                ref.read(zoomLevelProvider.notifier).state = value;
                ref
                    .read(settingsProvider.notifier)
                    .update((s) => s.setZoomLevel(value));
              },
            ),
            const SizedBox(height: AppConstants.lg),
            const AppSectionHeader('外观'),
            AppSegmentedControl<String>(
              key: const Key('themeSegmented'),
              emptySelectionAllowed: true,
              options: const <AppSegmentOption<String>>[
                AppSegmentOption('跟随', 'system'),
                AppSegmentOption('亮', 'light'),
                AppSegmentOption('暗', 'dark'),
              ],
              selected: settings.themeMode,
              onChanged: (value) => ref
                  .read(settingsProvider.notifier)
                  .update((s) => s.setThemeMode(value)),
            ),
            const Divider(),
            ExpansionTile(
              key: const Key('dayRecords'),
              tilePadding: EdgeInsets.zero,
              minTileHeight: target,
              title: const Text('当前日记录'),
              children: [
                if (events.isLoading) const LinearProgressIndicator(),
                if (events.hasError) const Text('记录加载失败'),
                if (!events.isLoading && !events.hasError && records.isEmpty)
                  const ListTile(title: Text('当天暂无记录')),
                for (final event in records)
                  ListTile(
                    key: ValueKey('record-${event.id}'),
                    contentPadding: EdgeInsets.zero,
                    minTileHeight: target,
                    title: Text(event.title),
                    subtitle: Text(
                      '${TimeUtils.monthDay(event.startTime)} ${TimeUtils.hhmm(event.startTime)} – '
                      '${TimeUtils.monthDay(event.endTime)} ${TimeUtils.hhmm(event.endTime)}',
                    ),
                    onTap: () {
                      Scaffold.of(context).closeDrawer();
                      onSelectEvent?.call(event);
                    },
                    trailing: IconButton(
                      key: ValueKey('edit-${event.id}'),
                      tooltip: '编辑${event.title}',
                      style: IconButton.styleFrom(
                        minimumSize: Size(target, target),
                      ),
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () {
                        Scaffold.of(context).closeDrawer();
                        onEditEvent?.call(event);
                      },
                    ),
                  ),
                for (final band in bands)
                  ListTile(
                    key: ValueKey('toggle-${band.id}'),
                    contentPadding: EdgeInsets.zero,
                    minTileHeight: target,
                    title: Text(
                      '${expanded.contains(band.id) ? '收起' : '展开'}碎片记录',
                    ),
                    subtitle: Text(
                      '${TimeUtils.hhmm(band.startTime)} – ${TimeUtils.hhmm(band.endTime)}',
                    ),
                    onTap: () {
                      ref
                          .read(expandedBandsProvider(day).notifier)
                          .state = expanded.contains(band.id)
                          ? (<String>{...expanded}..remove(band.id))
                          : <String>{...expanded, band.id};
                    },
                  ),
              ],
            ),
            const Divider(),
            ListTile(
              minTileHeight: target,
              key: const Key('drawerWeekView'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.view_week_rounded, color: scheme.primary),
              title: const Text('周视图'),
              onTap: () {
                Scaffold.of(context).closeDrawer();
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    const SnackBar(
                      content: Text('周视图将在后续里程碑开放'),
                      behavior: SnackBarBehavior.floating,
                      duration: AppConstants.undoSnackbarDuration,
                    ),
                  );
              },
            ),
          ],
        ),
      ),
    );
  }
}
