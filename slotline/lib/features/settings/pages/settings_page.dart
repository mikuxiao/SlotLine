import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/app_version.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/backup/backup_models.dart';
import '../../../data/models/event_json.dart';
import '../../../providers/backup_provider.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/file_shelf_provider.dart';
import '../../../providers/floating_agenda.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import '../../calendar/widgets/bottom_nav_bar.dart';
import '../../calendar/widgets/more_menu_panel.dart';
import 'cloud_backup_page.dart';
import 'data_backup_transfer_page.dart';
import 'data_maintenance_page.dart';
import 'local_backup_page.dart';
import 'other_exchange_page.dart';
import 'widget_settings_page.dart';

/// 设置页（§6.4，T17/T70/T77）：
/// 视觉与主界面（清单/文件栏/编辑页）同源：浅灰画布与一体化吸顶顶栏、16dp 纯白柔边卡片、
/// 32dp 柔彩图标徽章、冷灰柔槽分段控件与轻盈胶囊开关。
/// 所有设置改动即时生效并回写 SharedPreferences，无保存按钮；
/// 交互控件命中均 ≥ `m = max(48, 48 / UiScale.factor)`，连续滑杆提供步进点选与数值输入。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  static const routeName = '/settings';
  static const _fixedSnapOptions = <int>[5, 10, 15, 30];
  static const int _maxPreviewChars = 12000;

  void _onNavTap(BuildContext context, WidgetRef ref, int index) {
    if (index == BottomNavBar.moreIndex) {
      showMoreMenuPanel(
        context,
        onSettingsPage: true,
        showTimelineControls: false,
        currentMode: ref.read(timelineViewModeProvider),
        onSelectMode: (mode) {
          ref.read(mainNavTabProvider.notifier).state = MainNavTab.timeline;
          unawaited(ref.read(timelineViewModeProvider.notifier).setMode(mode));
          Navigator.of(context).maybePop();
        },
        selectedDate: ref.read(currentDateProvider),
        onSelectDate: (picked) {
          ref.read(mainNavTabProvider.notifier).state = MainNavTab.timeline;
          ref.read(currentDateProvider.notifier).state =
              TimeUtils.dayStartOf(picked);
          Navigator.of(context).maybePop();
        },
        onOpenSettings: () {},
      );
      return;
    }
    if (index == BottomNavBar.timelineIndex) {
      ref.read(mainNavTabProvider.notifier).state = MainNavTab.timeline;
      Navigator.of(context).maybePop();
      return;
    }
    if (index == BottomNavBar.filesIndex) {
      ref.read(mainNavTabProvider.notifier).state = MainNavTab.files;
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _setDuration(WidgetRef ref, int minutes) async {
    final clamped = minutes.clamp(AppConstants.minEventMinutes, 120).toInt();
    await ref
        .read(settingsProvider.notifier)
        .update((s) => s.setDefaultDurationMinutes(clamped));
  }

  Future<void> _promptDurationInput(
    BuildContext context,
    WidgetRef ref,
    int current,
  ) async {
    final result = await showDialog<int>(
      context: context,
      builder: (context) => _DurationInputDialog(initial: current),
    );
    if (result != null) {
      await _setDuration(ref, result);
    }
  }

  Future<void> _exportJson(BuildContext context, WidgetRef ref) async {
    final json = await ref.read(eventRepositoryProvider).exportJson();
    if (!context.mounted) return;
    final target = UiScale.minTouchTargetOf(context);
    final isTruncated = json.length > _maxPreviewChars;
    final previewText = isTruncated
        ? '${json.substring(0, _maxPreviewChars)}\n\n…（已省略剩余 ${json.length - _maxPreviewChars} 字符，可点击下方「复制 JSON」或「保存文件」）'
        : json;
    final sizeKb = (json.length / 1024).toStringAsFixed(1);
    final fileName = EventJsonCodec.exportFileName(DateTime.now());
    final bytes = Uint8List.fromList(utf8.encode(json));
    await showAppFloatingPanel<void>(
      context: context,
      barrierLabel: '关闭 JSON 导出预览',
      maxWidth: 390,
      aboveBottomNav: true,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AppFloatingPanelHeader(
            icon: Icons.data_object_rounded,
            title: 'JSON 快照导出',
            onClose: () => Navigator.of(sheetContext).pop(),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      isTruncated
                          ? '已生成本地 JSON 快照（约 $sizeKb KB，预览展示前 12 KB）；支持保存文件、系统分享或复制全文。'
                          : '已生成本地 JSON 快照（约 $sizeKb KB，含全部日程与 15 项设置）；支持保存文件或复制剪贴板。',
                      style: Theme.of(sheetContext).textTheme.bodySmall
                          ?.copyWith(
                            color: sheetContext.timelineTokens.axisLabel,
                          ),
                    ),
                  ),
                  const SizedBox(height: AppConstants.sm),
                  AppFloatingPanelCard(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 240),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(AppConstants.md),
                        child: SelectableText(
                          previewText,
                          key: const Key('exportJsonPreview'),
                          style: Theme.of(sheetContext).textTheme.bodySmall
                              ?.copyWith(fontFamily: 'monospace'),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppConstants.md),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: AppConstants.sm,
                    runSpacing: AppConstants.sm,
                    children: <Widget>[
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: Size(target, target),
                        ),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        child: const Text('关闭'),
                      ),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: Size(target, target),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          final saved = await ref
                              .read(backupControllerProvider)
                              .exportBytesToUserFile(
                                bytes: bytes,
                                fileName: fileName,
                                mimeType: 'application/json',
                              );
                          if (!sheetContext.mounted) return;
                          Navigator.of(sheetContext).pop();
                          if (saved.locationLabel.isNotEmpty) {
                            messenger
                              ..clearSnackBars()
                              ..showSnackBar(
                                SnackBar(
                                  content: Text('已保存至：${saved.locationLabel}'),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                          }
                        },
                        child: const Text('保存文件'),
                      ),
                      FilledButton(
                        key: const Key('copyExportJson'),
                        style: FilledButton.styleFrom(
                          minimumSize: Size(target, target),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          await Clipboard.setData(ClipboardData(text: json));
                          if (!sheetContext.mounted) return;
                          Navigator.of(sheetContext).pop();
                          messenger
                            ..clearSnackBars()
                            ..showSnackBar(
                              const SnackBar(
                                content: Text('已复制 JSON 到剪贴板'),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                        },
                        child: const Text('复制 JSON'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = UiScale.minTouchTargetOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final canvasBg = dark ? theme.scaffoldBackgroundColor : AppColors.listCanvas;
    final topDividerThickness = dark ? 1.0 : AppConstants.hairlineDivider;
    final topDividerColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.45)
        : AppColors.divider.withValues(alpha: 0.7);
    final animDuration = AppMotion.resolve(context, AppMotion.fast);

    return Scaffold(
      backgroundColor: canvasBg,
      appBar: AppBar(
        backgroundColor: canvasBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        leadingWidth: target + 8,
        leading: Center(
          child: IconButton(
            key: const ValueKey<String>('settingsBackButton'),
            tooltip: '返回时间轴',
            constraints: BoxConstraints(
              minWidth: target,
              minHeight: target,
            ),
            icon: Icon(
              Icons.arrow_back_rounded,
              color: dark ? scheme.onSurface : AppColors.titleDark,
            ),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
        title: Text(
          '设置',
          style: AppTextStyles.topBarTitle.copyWith(
            fontSize: 17.5,
            fontWeight: FontWeight.w700,
            color: dark ? scheme.onSurface : AppColors.titleDark,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(topDividerThickness),
          child: Container(
            height: topDividerThickness,
            color: topDividerColor,
          ),
        ),
      ),
      bottomNavigationBar: BottomNavBar(
        currentIndex: BottomNavBar.moreIndex,
        onTapItem: (index) => _onNavTap(context, ref, index),
        onSwipeLeft: () {
          unawaited(HapticFeedback.selectionClick());
          _onNavTap(context, ref, BottomNavBar.filesIndex);
        },
        onSwipeRight: () {
          unawaited(HapticFeedback.selectionClick());
          _onNavTap(context, ref, BottomNavBar.timelineIndex);
        },
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.lg,
          14,
          AppConstants.lg,
          32,
        ),
        children: <Widget>[
          if (supportsFloatingAgenda) ...<Widget>[
            AppSoftCard(
              child: _SettingsNavRow(
                icon: Icons.widgets_outlined,
                title: '桌面小组件',
                subtitle: '预览、显示设置与添加到桌面',
                target: target,
                onTap: () => Navigator.pushNamed(
                  context,
                  WidgetSettingsPage.routeName,
                ),
              ),
            ),
            const SizedBox(height: 18),
          ],
          const AppSectionHeader('默认事件'),
          _DefaultDurationCard(
            target: target,
            onCommit: (minutes) => _setDuration(ref, minutes),
            onPromptInput: (current) =>
                _promptDurationInput(context, ref, current),
          ),
          const SizedBox(height: 18),
          const AppSectionHeader('拖拽与吸附'),
          Consumer(
            builder: (context, cardRef, _) {
              final snapGranularity = cardRef.watch(
                settingsProvider.select((s) => s.snapGranularity),
              );
              final fixedSnapMinutes = cardRef.watch(
                settingsProvider.select((s) => s.fixedSnapMinutes),
              );
              return AppSoftCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _SettingsFieldHeader(
                      icon: Icons.straighten_rounded,
                      title: '吸附模式',
                      subtitle: snapGranularity == 'fixed'
                          ? '拖拽与调整按固定分钟对齐'
                          : '随时间轴缩放倍率自动调节粒度',
                    ),
                    const SizedBox(height: 12),
                    AppSegmentedControl<String>(
                      key: const Key('settingsSnapMode'),
                      options: const <AppSegmentOption<String>>[
                        AppSegmentOption('固定粒度', 'fixed'),
                        AppSegmentOption('跟随缩放', 'zoom_based'),
                      ],
                      selected: snapGranularity,
                      onChanged: (next) => unawaited(
                        cardRef
                            .read(settingsProvider.notifier)
                            .update((s) => s.setSnapGranularity(next)),
                      ),
                    ),
                    AnimatedSize(
                      duration: animDuration,
                      curve: AppMotion.emphasized,
                      alignment: Alignment.topCenter,
                      child: snapGranularity == 'fixed'
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 14),
                                  child: AppSoftDivider(),
                                ),
                                const _SettingsSubLabel('固定吸附粒度（分钟）'),
                                const SizedBox(height: 8),
                                AppSegmentedControl<int>(
                                  key: const Key('settingsFixedSnap'),
                                  options: _fixedSnapOptions
                                      .map((m) => AppSegmentOption('$m', m))
                                      .toList(growable: false),
                                  selected: fixedSnapMinutes,
                                  onChanged: (next) => unawaited(
                                    cardRef
                                        .read(settingsProvider.notifier)
                                        .update(
                                          (s) => s.setFixedSnapMinutes(next),
                                        ),
                                  ),
                                ),
                              ],
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 18),
          const AppSectionHeader('时间轴'),
          Consumer(
            builder: (context, cardRef, _) {
              final timelineState = cardRef.watch(
                settingsProvider.select(
                  (s) => (
                    isFull24h: s.isFull24h,
                    customStartHour: s.customStartHour,
                    customEndHour: s.customEndHour,
                    timelineSwipeDayEnabled: s.timelineSwipeDayEnabled,
                    checkinStatsEnabled: s.checkinStatsEnabled,
                  ),
                ),
              );
              final zoom = cardRef.watch(zoomLevelProvider);
              final customStart = timelineState.customStartHour ?? 8;
              final customEnd = timelineState.customEndHour ?? 22;
              final successColor = dark
                  ? const Color(0xFF34D399)
                  : const Color(0xFF059669);

              return AppSoftCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          const _SettingsFieldHeader(
                            icon: Icons.schedule_rounded,
                            title: '显示范围',
                          ),
                          const SizedBox(height: 10),
                          AppSegmentedControl<String>(
                            key: const Key('settingsTimelineRange'),
                            options: const <AppSegmentOption<String>>[
                              AppSegmentOption('24 小时', 'full_24h'),
                              AppSegmentOption('自定义', 'custom'),
                            ],
                            selected: timelineState.isFull24h
                                ? 'full_24h'
                                : 'custom',
                            onChanged: (next) => unawaited(
                              cardRef.read(settingsProvider.notifier).update((
                                s,
                              ) {
                                s.setTimelineRange(next);
                                if (next == 'custom') {
                                  s.setCustomStartHour(
                                    timelineState.customStartHour ?? 8,
                                  );
                                  s.setCustomEndHour(
                                    timelineState.customEndHour ?? 22,
                                  );
                                }
                              }),
                            ),
                          ),
                          AnimatedSize(
                            duration: animDuration,
                            curve: AppMotion.emphasized,
                            alignment: Alignment.topCenter,
                            child: !timelineState.isFull24h
                                ? Padding(
                                    padding: const EdgeInsets.only(top: 10),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: dark
                                            ? scheme.surfaceContainer
                                            : const Color(0xFFF6F8FB),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: dark
                                              ? scheme.outlineVariant
                                                    .withValues(alpha: 0.45)
                                              : const Color(0xFFE6EAF0),
                                        ),
                                      ),
                                      child: Column(
                                        children: <Widget>[
                                          _HourStepperTile(
                                            title: '起始小时',
                                            value: customStart,
                                            min: 0,
                                            max: customEnd - 1,
                                            minusKey: const Key(
                                              'settingsStartHourMinus',
                                            ),
                                            plusKey: const Key(
                                              'settingsStartHourPlus',
                                            ),
                                            onChanged: (v) => unawaited(
                                              cardRef
                                                  .read(
                                                    settingsProvider.notifier,
                                                  )
                                                  .update(
                                                    (s) =>
                                                        s.setCustomStartHour(v),
                                                  ),
                                            ),
                                          ),
                                          const AppSoftDivider(),
                                          _HourStepperTile(
                                            title: '结束小时',
                                            value: customEnd,
                                            min: customStart + 1,
                                            max: 24,
                                            minusKey: const Key(
                                              'settingsEndHourMinus',
                                            ),
                                            plusKey: const Key(
                                              'settingsEndHourPlus',
                                            ),
                                            onChanged: (v) => unawaited(
                                              cardRef
                                                  .read(
                                                    settingsProvider.notifier,
                                                  )
                                                  .update(
                                                    (s) =>
                                                        s.setCustomEndHour(v),
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 14),
                            child: AppSoftDivider(),
                          ),
                          const _SettingsFieldHeader(
                            icon: Icons.view_agenda_outlined,
                            title: '时间轴密度',
                            neutralBadge: true,
                          ),
                          const SizedBox(height: 10),
                          AppSegmentedControl<double>(
                            key: const Key('settingsDensity'),
                            emptySelectionAllowed: true,
                            options: const <AppSegmentOption<double>>[
                              AppSegmentOption(
                                '标准 70dp',
                                AppConstants.defaultZoom,
                              ),
                              AppSegmentOption(
                                '紧凑 23dp',
                                AppConstants.denseZoom,
                              ),
                            ],
                            selected:
                                (zoom - AppConstants.defaultZoom).abs() < 0.01
                                ? AppConstants.defaultZoom
                                : (zoom - AppConstants.denseZoom).abs() < 0.01
                                ? AppConstants.denseZoom
                                : null,
                            onChanged: (next) {
                              cardRef.read(zoomLevelProvider.notifier).state =
                                  next;
                              unawaited(
                                cardRef
                                    .read(settingsProvider.notifier)
                                    .update((s) => s.setZoomLevel(next)),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    const AppSoftDivider(indent: 16, endIndent: 16),
                    _SettingsSwitchRow(
                      rowKey: const Key('settingsTimelineSwipeDay'),
                      icon: Icons.swipe_rounded,
                      neutralBadge: true,
                      title: '页内左右滑动切换日期',
                      subtitle:
                          '默认开启，时间轴页内左右滑优先切天；关闭后内容区左滑切换至文件栏',
                      value: timelineState.timelineSwipeDayEnabled,
                      target: target,
                      onChanged: (next) => unawaited(
                        cardRef
                            .read(settingsProvider.notifier)
                            .update(
                              (s) => s.setTimelineSwipeDayEnabled(next),
                            ),
                      ),
                    ),
                    const AppSoftDivider(indent: 60, endIndent: 16),
                    _SettingsSwitchRow(
                      rowKey: const Key('settingsCheckinStats'),
                      icon: Icons.bar_chart_rounded,
                      badgeColor: successColor,
                      title: '打卡统计',
                      subtitle:
                          '默认关闭；开启后在「更多」菜单展示连续打卡与近 7 日完成统计入口（顶部进度卡片始终显示）',
                      value: timelineState.checkinStatsEnabled,
                      target: target,
                      onChanged: (next) => unawaited(
                        cardRef
                            .read(settingsProvider.notifier)
                            .update((s) => s.setCheckinStatsEnabled(next)),
                      ),
                    ),
                    if (supportsFloatingAgenda) ...<Widget>[
                      const AppSoftDivider(indent: 60, endIndent: 16),
                      FloatingAgendaTile(
                        builder: (enabled, onChanged) => _SettingsSwitchRow(
                          rowKey: const Key('settingsFloatingAgenda'),
                          icon: Icons.picture_in_picture_alt_rounded,
                          title: '日程悬浮窗',
                          subtitle: '切到后台时显示，点按输入，拖动移位',
                          value: enabled,
                          target: target,
                          onChanged: onChanged,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 18),
          const AppSectionHeader('外观'),
          Consumer(
            builder: (context, cardRef, _) {
              final appearance = cardRef.watch(
                settingsProvider.select(
                  (s) => (
                    themeMode: s.themeMode,
                    textScaleMode: s.textScaleMode,
                    deckColorStyle: s.deckColorStyle,
                  ),
                ),
              );
              return AppSoftCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const _SettingsFieldHeader(
                      icon: Icons.palette_outlined,
                      title: '主题模式',
                    ),
                    const SizedBox(height: 10),
                    AppSegmentedControl<String>(
                      key: const Key('settingsThemeMode'),
                      options: const <AppSegmentOption<String>>[
                        AppSegmentOption('跟随系统', 'system'),
                        AppSegmentOption('亮色', 'light'),
                        AppSegmentOption('暗色', 'dark'),
                      ],
                      selected: appearance.themeMode,
                      onChanged: (next) => unawaited(
                        cardRef
                            .read(settingsProvider.notifier)
                            .update((s) => s.setThemeMode(next)),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: AppSoftDivider(),
                    ),
                    const _SettingsFieldHeader(
                      icon: Icons.text_fields_rounded,
                      title: '文字大小',
                      subtitle: '跟随系统时自动限幅，避免大字体挤占布局',
                      neutralBadge: true,
                    ),
                    const SizedBox(height: 10),
                    AppSegmentedControl<String>(
                      key: const Key('settingsTextScaleMode'),
                      options: const <AppSegmentOption<String>>[
                        AppSegmentOption('跟随系统', 'system'),
                        AppSegmentOption('标准', 'standard'),
                        AppSegmentOption('偏大', 'large'),
                      ],
                      selected: appearance.textScaleMode,
                      onChanged: (next) => unawaited(
                        cardRef
                            .read(settingsProvider.notifier)
                            .update((s) => s.setTextScaleMode(next)),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: AppSoftDivider(),
                    ),
                    const _SettingsFieldHeader(
                      icon: Icons.layers_outlined,
                      title: '分类卡配色',
                    ),
                    const SizedBox(height: 10),
                    AppSegmentedControl<String>(
                      key: const Key('settingsDeckColorStyle'),
                      options: DeckColorStyle.values
                          .map((s) => AppSegmentOption(s.label, s.storageKey))
                          .toList(growable: false),
                      selected: appearance.deckColorStyle,
                      onChanged: (next) => unawaited(
                        cardRef
                            .read(settingsProvider.notifier)
                            .update((s) => s.setDeckColorStyle(next)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _DeckStylePreviewRow(
                      style: DeckColorStyle.fromStorageKey(
                        appearance.deckColorStyle,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 18),
          const AppSectionHeader('数据管理 · 备份与恢复'),
          Consumer(
            builder: (context, cardRef, _) {
              final localCfg = cardRef.watch(localBackupSettingsProvider);
              final cloudCfg = cardRef.watch(cloudBackupSettingsProvider);
              final localBadge = localCfg.autoSchedule != AutoBackupSchedule.off
                  ? localCfg.scheduleBadgeLabel
                  : (localCfg.storageMode == LocalBackupStorageMode.safTree
                        ? '外部目录'
                        : '私有目录');
              final cloudBadge = cloudCfg.isAutoScheduled
                  ? cloudCfg.scheduleBadgeLabel
                  : (cloudCfg.isConfigured
                        ? (cloudCfg.encryptCloud ? '加密就绪' : '已配置')
                        : '未配置');
              return AppSoftCard(
                child: Column(
                  children: <Widget>[
                    _SettingsNavRow(
                      rowKey: const Key('settingsDataTransfer'),
                      icon: Icons.swap_vert_rounded,
                      title: '数据导入导出',
                      subtitle:
                          '完整备份包（.slotline.zip / .slbak.enc）导出、导入、分享与预览',
                      target: target,
                      onTap: () => unawaited(
                        Navigator.of(
                          context,
                        ).pushNamed(DataBackupTransferPage.routeName),
                      ),
                    ),
                    const AppSoftDivider(indent: 60, endIndent: 16),
                    _SettingsNavRow(
                      rowKey: const Key('settingsLocalBackup'),
                      icon: Icons.folder_copy_outlined,
                      title: '本地备份',
                      subtitle: '一键备份、私有/SAF 外部目录定时轮转与历史快照恢复',
                      badgeText: localBadge,
                      accentBadge:
                          localCfg.autoSchedule != AutoBackupSchedule.off,
                      target: target,
                      onTap: () => unawaited(
                        Navigator.of(
                          context,
                        ).pushNamed(LocalBackupPage.routeName),
                      ),
                    ),
                    const AppSoftDivider(indent: 60, endIndent: 16),
                    _SettingsNavRow(
                      rowKey: const Key('settingsCloudBackup'),
                      icon: Icons.cloud_sync_outlined,
                      title: '网盘备份',
                      subtitle: 'WebDAV / 插件云盘端到端加密定时上传、恢复码护栏与网络记录',
                      badgeText: cloudBadge,
                      accentBadge: cloudCfg.isConfigured,
                      target: target,
                      onTap: () => unawaited(
                        Navigator.of(
                          context,
                        ).pushNamed(CloudBackupPage.routeName),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 14),
          const AppSectionHeader('数据管理 · 其他导入导出'),
          AppSoftCard(
            child: Column(
              children: <Widget>[
                _SettingsNavRow(
                  rowKey: const Key('settingsOtherExchange'),
                  icon: Icons.calendar_month_outlined,
                  title: '标准日历与插件格式',
                  subtitle: 'iCalendar (.ics)、开放 JSON (v2) 及插件市场扩展格式',
                  target: target,
                  onTap: () => unawaited(
                    Navigator.of(
                      context,
                    ).pushNamed(OtherExchangePage.routeName),
                  ),
                ),
                const AppSoftDivider(indent: 60, endIndent: 16),
                _SettingsNavRow(
                  rowKey: const Key('settingsExportJson'),
                  icon: Icons.file_download_outlined,
                  neutralBadge: true,
                  title: '快速导出 JSON 快照',
                  subtitle: '即刻预览、保存或复制当前日程与全部 15 项设置 JSON',
                  target: target,
                  onTap: () => unawaited(_exportJson(context, ref)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const AppSectionHeader('数据管理 · 数据维护'),
          AppSoftCard(
            child: _SettingsNavRow(
              rowKey: const Key('settingsDataMaintenance'),
              icon: Icons.cleaning_services_outlined,
              neutralBadge: true,
              title: '存储清理与清空数据',
              subtitle: '查看存储占用、清理孤立附件、管理插件保留区与安全清空数据',
              target: target,
              onTap: () => unawaited(
                Navigator.of(
                  context,
                ).pushNamed(DataMaintenancePage.routeName),
              ),
            ),
          ),
          const SizedBox(height: 18),
          const AppSectionHeader('关于'),
          Consumer(
            builder: (context, versionRef, _) {
              final versionInfo =
                  versionRef.watch(appVersionInfoProvider).asData?.value ??
                  AppVersion.fallback;
              return AppSoftCard(
                child: Column(
                  children: <Widget>[
                    _SettingsNavRow(
                      icon: Icons.info_outline_rounded,
                      title: '版本',
                      subtitle: '${versionInfo.fullVersion} · 本地优先、零存储权限',
                      badgeText: versionInfo.displayTag,
                      accentBadge: true,
                      showChevron: false,
                      target: target,
                    ),
                    const AppSoftDivider(indent: 60, endIndent: 16),
                    _SettingsNavRow(
                      rowKey: const Key('settingsLicenses'),
                      icon: Icons.description_outlined,
                      neutralBadge: true,
                      title: '开源许可',
                      subtitle: '查看应用及全部依赖的开源许可协议',
                      target: target,
                      onTap: () => showLicensePage(
                        context: context,
                        applicationName: '轻刻（SlotLine）',
                        applicationVersion: versionInfo.fullVersion,
                        applicationLegalese:
                            '本应用为独立开发的本地离线日历工具，不收集或上传任何日程数据。',
                      ),
                    ),
                    const AppSoftDivider(indent: 60, endIndent: 16),
                    _SettingsNavRow(
                      icon: Icons.verified_user_outlined,
                      neutralBadge: true,
                      title: '独立开发声明',
                      subtitle:
                          '本应用为独立开发的本地日历工具，不收集或上传任何日程数据。',
                      subtitleMaxLines: 4,
                      showChevron: false,
                      target: target,
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 卡片内设置块标题头：32×32 柔彩图标徽章 + 主标题 + 可选柔和说明行。
class _SettingsFieldHeader extends StatelessWidget {
  const _SettingsFieldHeader({
    required this.icon,
    required this.title,
    this.subtitle,
    this.neutralBadge = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool neutralBadge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        AppRowIconBadge(
          icon: icon,
          neutral: neutralBadge,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                title,
                style: AppTextStyles.todoBody.copyWith(
                  fontWeight: FontWeight.w600,
                  color: dark ? scheme.onSurface : AppColors.textPrimary,
                ),
              ),
              if (subtitle != null) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: AppTextStyles.metaText.copyWith(
                    fontSize: 12,
                    height: 1.32,
                    color: dark
                        ? scheme.onSurfaceVariant
                        : AppColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingsSubLabel extends StatelessWidget {
  const _SettingsSubLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    return Text(
      text,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: dark ? scheme.onSurfaceVariant : AppColors.textSecondary,
      ),
    );
  }
}

/// 卡片内统一样式开关行：左侧柔彩图标徽章 + 标题/说明 + 右侧轻盈胶囊开关，整行点击命中 ≥ 48dp。
class _SettingsSwitchRow extends StatelessWidget {
  const _SettingsSwitchRow({
    this.rowKey,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.target,
    required this.onChanged,
    this.badgeColor,
    this.neutralBadge = false,
  });

  final Key? rowKey;
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final double target;
  final ValueChanged<bool>? onChanged;
  final Color? badgeColor;
  final bool neutralBadge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final enabled = onChanged != null;

    return Semantics(
      toggled: value,
      enabled: enabled,
      label: title,
      child: InkWell(
        key: rowKey,
        onTap: enabled
            ? () {
                unawaited(HapticFeedback.selectionClick());
                onChanged!(!value);
              }
            : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.max(56.0, target)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                AppRowIconBadge(
                  icon: icon,
                  color: badgeColor,
                  neutral: neutralBadge,
                  disabled: !enabled,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        title,
                        style: AppTextStyles.todoBody.copyWith(
                          fontWeight: FontWeight.w600,
                          color: enabled
                              ? (dark
                                    ? scheme.onSurface
                                    : AppColors.textPrimary)
                              : (dark
                                    ? scheme.onSurfaceVariant
                                    : AppColors.textMuted),
                        ),
                      ),
                      if (subtitle != null) ...<Widget>[
                        const SizedBox(height: 3),
                        Text(
                          subtitle!,
                          style: AppTextStyles.metaText.copyWith(
                            fontSize: 12,
                            height: 1.38,
                            color: dark
                                ? scheme.onSurfaceVariant
                                : AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                AppCompactSwitch(value: value, enabled: enabled),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 卡片内统一样式导航 / 信息行（与更多菜单、文件栏与编辑页行样式同源）。
class _SettingsNavRow extends StatelessWidget {
  const _SettingsNavRow({
    this.rowKey,
    required this.icon,
    required this.title,
    this.subtitle,
    this.subtitleMaxLines = 2,
    this.badgeText,
    this.accentBadge = false,
    this.neutralBadge = false,
    this.showChevron = true,
    required this.target,
    this.onTap,
  });

  final Key? rowKey;
  final IconData icon;
  final String title;
  final String? subtitle;
  final int subtitleMaxLines;
  final String? badgeText;
  final bool accentBadge;
  final bool neutralBadge;
  final bool showChevron;
  final double target;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final interactive = onTap != null;

    final titleColor = dark ? scheme.onSurface : AppColors.textPrimary;
    final subtitleColor = dark
        ? scheme.onSurfaceVariant
        : AppColors.textSecondary;

    final content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: math.max(54.0, target)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            AppRowIconBadge(
              icon: icon,
              neutral: neutralBadge,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    title,
                    style: AppTextStyles.todoBody.copyWith(
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                    ),
                  ),
                  if (subtitle != null) ...<Widget>[
                    const SizedBox(height: 2.5),
                    Text(
                      subtitle!,
                      maxLines: subtitleMaxLines,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.metaText.copyWith(
                        fontSize: 12,
                        height: 1.38,
                        color: subtitleColor,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (badgeText != null) ...<Widget>[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accentBadge
                      ? (dark
                            ? AppColors.primaryDarkTheme.withValues(alpha: 0.20)
                            : AppColors.primaryContainer)
                      : (dark
                            ? scheme.surfaceContainerHigh
                            : const Color(0xFFF3F6FA)),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: accentBadge
                        ? (dark
                              ? AppColors.primaryDarkTheme.withValues(
                                  alpha: 0.36,
                                )
                              : const Color(0xFFD2E3FC))
                        : (dark
                              ? scheme.outlineVariant.withValues(alpha: 0.45)
                              : const Color(0xFFE6EAF0)),
                  ),
                ),
                child: Text(
                  badgeText!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    fontFeatures: AppTextStyles.tabularFigures,
                    color: accentBadge
                        ? (dark
                              ? AppColors.primaryDarkTheme
                              : AppColors.onPrimaryContainer)
                        : (dark
                              ? scheme.onSurfaceVariant
                              : AppColors.textMuted),
                  ),
                ),
              ),
            ],
            if (showChevron && interactive) ...<Widget>[
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 19,
                color: dark ? scheme.onSurfaceVariant : AppColors.textMuted,
              ),
            ],
          ],
        ),
      ),
    );

    if (!interactive) {
      return KeyedSubtree(key: rowKey, child: content);
    }
    return InkWell(key: rowKey, onTap: onTap, child: content);
  }
}

/// 轻盈冷灰圆角步进微调按钮：视觉 34×34dp 圆角 10dp，外层命中热区保证 ≥ 48×48dp。
class _StepperIconButton extends StatelessWidget {
  const _StepperIconButton({
    required this.buttonKey,
    required this.icon,
    required this.tooltip,
    required this.target,
    required this.onPressed,
  });

  final Key buttonKey;
  final IconData icon;
  final String tooltip;
  final double target;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final enabled = onPressed != null;

    final bgColor = enabled
        ? (dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA))
        : (dark
              ? scheme.surfaceContainer.withValues(alpha: 0.5)
              : const Color(0xFFF7F8FA));
    final borderColor = enabled
        ? (dark
              ? scheme.outlineVariant.withValues(alpha: 0.55)
              : const Color(0xFFE2E8F0))
        : (dark
              ? scheme.outlineVariant.withValues(alpha: 0.25)
              : const Color(0xFFEDF0F5));
    final fgColor = enabled
        ? (dark ? scheme.onSurface : AppColors.textPrimary)
        : (dark
              ? scheme.onSurfaceVariant.withValues(alpha: 0.35)
              : AppColors.textDisabled);

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            key: buttonKey,
            borderRadius: BorderRadius.circular(12),
            onTap: enabled
                ? () {
                    unawaited(HapticFeedback.selectionClick());
                    onPressed!();
                  }
                : null,
            child: SizedBox(
              width: target,
              height: target,
              child: Center(
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: borderColor, width: 1.0),
                  ),
                  child: Icon(icon, size: 18, color: fgColor),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DefaultDurationCard extends ConsumerStatefulWidget {
  const _DefaultDurationCard({
    required this.target,
    required this.onCommit,
    required this.onPromptInput,
  });

  final double target;
  final Future<void> Function(int minutes) onCommit;
  final Future<void> Function(int current) onPromptInput;

  @override
  ConsumerState<_DefaultDurationCard> createState() =>
      _DefaultDurationCardState();
}

class _DefaultDurationCardState extends ConsumerState<_DefaultDurationCard> {
  double? _draggingMinutes;

  @override
  Widget build(BuildContext context) {
    final persisted = ref.watch(
      settingsProvider.select((s) => s.defaultDurationMinutes),
    );
    final displayed = (_draggingMinutes?.round() ?? persisted)
        .clamp(5, 120)
        .toInt();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final target = widget.target;

    final pillBg = dark
        ? AppColors.primaryDarkTheme.withValues(alpha: 0.22)
        : AppColors.primaryContainer;
    final pillBorder = dark
        ? AppColors.primaryDarkTheme.withValues(alpha: 0.40)
        : const Color(0xFFD2E3FC);
    final pillFg = dark
        ? AppColors.primaryDarkTheme
        : AppColors.onPrimaryContainer;

    return AppSoftCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              const AppRowIconBadge(icon: Icons.timer_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '默认时长：$displayed 分钟',
                  key: const Key('settingsDurationLabel'),
                  style: AppTextStyles.todoBody.copyWith(
                    fontWeight: FontWeight.w600,
                    color: dark ? scheme.onSurface : AppColors.textPrimary,
                    fontFeatures: AppTextStyles.tabularFigures,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Semantics(
                button: true,
                label: '手动输入默认时长',
                child: InkWell(
                  key: const Key('settingsDurationInputButton'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: () {
                    unawaited(HapticFeedback.selectionClick());
                    unawaited(widget.onPromptInput(persisted));
                  },
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: target,
                      minHeight: target,
                    ),
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: pillBg,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: pillBorder, width: 1.0),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.edit_outlined,
                              size: 13.5,
                              color: pillFg,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '输入',
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: pillFg,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              _StepperIconButton(
                buttonKey: const Key('settingsDurationMinus'),
                tooltip: '减少 5 分钟',
                target: target,
                onPressed: displayed > 5
                    ? () => unawaited(widget.onCommit(displayed - 5))
                    : null,
                icon: Icons.remove_rounded,
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 4.5,
                    activeTrackColor: scheme.primary,
                    inactiveTrackColor: dark
                        ? scheme.surfaceContainerHigh
                        : const Color(0xFFE6EAF0),
                    tickMarkShape: SliderTickMarkShape.noTickMark,
                    thumbColor: scheme.primary,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 8.5,
                      elevation: 2,
                      pressedElevation: 4,
                    ),
                    overlayColor: scheme.primary.withValues(alpha: 0.12),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 18,
                    ),
                    valueIndicatorShape:
                        const PaddleSliderValueIndicatorShape(),
                    valueIndicatorColor: scheme.primary,
                    valueIndicatorTextStyle: theme.textTheme.labelSmall
                        ?.copyWith(
                          color: scheme.onPrimary,
                          fontWeight: FontWeight.w600,
                          fontFeatures: AppTextStyles.tabularFigures,
                        ),
                  ),
                  child: Slider(
                    key: const Key('settingsDurationSlider'),
                    min: 5,
                    max: 120,
                    divisions: 23,
                    label: '$displayed 分钟',
                    value: displayed.toDouble(),
                    onChanged: (value) =>
                        setState(() => _draggingMinutes = value),
                    onChangeEnd: (value) {
                      final rounded = value.round();
                      setState(() => _draggingMinutes = null);
                      unawaited(widget.onCommit(rounded));
                    },
                  ),
                ),
              ),
              _StepperIconButton(
                buttonKey: const Key('settingsDurationPlus'),
                tooltip: '增加 5 分钟',
                target: target,
                onPressed: displayed < 120
                    ? () => unawaited(widget.onCommit(displayed + 5))
                    : null,
                icon: Icons.add_rounded,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HourStepperTile extends StatelessWidget {
  const _HourStepperTile({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.minusKey,
    required this.plusKey,
    required this.onChanged,
  });

  final String title;
  final int value;
  final int min;
  final int max;
  final Key minusKey;
  final Key plusKey;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final formatted = '${value.toString().padLeft(2, '0')}:00';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              title,
              style: AppTextStyles.todoBody.copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: dark ? scheme.onSurface : AppColors.textPrimary,
              ),
            ),
          ),
          _StepperIconButton(
            buttonKey: minusKey,
            tooltip: '减少 1 小时',
            target: target,
            onPressed: value > min ? () => onChanged(value - 1) : null,
            icon: Icons.remove_rounded,
          ),
          SizedBox(
            width: 54,
            child: Center(
              child: Text(
                formatted,
                style: AppTextStyles.todoBody.copyWith(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: dark ? scheme.onSurface : AppColors.titleDark,
                  fontFeatures: AppTextStyles.tabularFigures,
                ),
              ),
            ),
          ),
          _StepperIconButton(
            buttonKey: plusKey,
            tooltip: '增加 1 小时',
            target: target,
            onPressed: value < max ? () => onChanged(value + 1) : null,
            icon: Icons.add_rounded,
          ),
        ],
      ),
    );
  }
}

class _DurationInputDialog extends StatefulWidget {
  const _DurationInputDialog({required this.initial});

  final int initial;

  @override
  State<_DurationInputDialog> createState() => _DurationInputDialogState();
}

class _DurationInputDialogState extends State<_DurationInputDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.initial}',
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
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
      title: Text(
        '输入默认时长（分钟）',
        style: AppTextStyles.topBarTitle.copyWith(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: dark ? scheme.onSurface : AppColors.titleDark,
        ),
      ),
      content: TextField(
        key: const Key('settingsDurationInputField'),
        controller: _controller,
        keyboardType: TextInputType.number,
        autofocus: true,
        inputFormatters: <TextInputFormatter>[
          FilteringTextInputFormatter.digitsOnly,
        ],
        decoration: InputDecoration(
          labelText: '分钟（5–120）',
          errorText: _error,
          filled: true,
          fillColor: dark ? scheme.surfaceContainer : const Color(0xFFF6F8FB),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 12,
          ),
          constraints: BoxConstraints(minHeight: target),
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
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: scheme.error),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: scheme.error, width: 1.4),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          style: TextButton.styleFrom(minimumSize: Size(target, target)),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('settingsDurationInputConfirm'),
          style: FilledButton.styleFrom(
            minimumSize: Size(target, target),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: () {
            final parsed = int.tryParse(_controller.text.trim());
            if (parsed == null || parsed < 5 || parsed > 120) {
              setState(() => _error = '请输入 5 到 120 之间的整数');
              return;
            }
            Navigator.of(context).pop(parsed);
          },
          child: const Text('确定'),
        ),
      ],
    );
  }
}

class _DeckStylePreviewRow extends StatelessWidget {
  const _DeckStylePreviewRow({required this.style});

  final DeckColorStyle style;

  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
    final scheme = Theme.of(context).colorScheme;
    const samples = <({String name, int argb})>[
      (name: '随记', argb: 0xFFE74C3C),
      (name: '工作', argb: 0xFF4A90D9),
      (name: '节点', argb: 0xFF9B59B6),
    ];

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: dark ? scheme.surfaceContainer : const Color(0xFFF6F8FB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: dark
              ? scheme.outlineVariant.withValues(alpha: 0.45)
              : const Color(0xFFE6EAF0),
        ),
      ),
      child: Row(
        children: <Widget>[
          for (int i = 0; i < samples.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: _buildSample(
                sample: samples[i],
                selected: i == 2,
                dark: dark,
                scheme: scheme,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSample({
    required ({String name, int argb}) sample,
    required bool selected,
    required bool dark,
    required ColorScheme scheme,
  }) {
    final visual = AppColors.resolveDeckVisual(
      style: style,
      accent: Color(sample.argb),
      dark: dark,
      selected: selected,
      scheme: scheme,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: visual.fill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: visual.border,
          width: selected ? 1.5 : 0.8,
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: visual.iconBg,
              shape: visual.iconShape,
              borderRadius: visual.iconShape == BoxShape.circle
                  ? null
                  : BorderRadius.circular(4),
            ),
            child: Icon(Icons.bolt_rounded, size: 11, color: visual.iconColor),
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              sample.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: visual.textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
