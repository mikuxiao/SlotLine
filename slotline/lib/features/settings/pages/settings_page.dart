import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/file_shelf_provider.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import '../../calendar/widgets/bottom_nav_bar.dart';
import '../../calendar/widgets/more_menu_panel.dart';

/// 设置页（§6.4，T17/T70/T77）：
/// 所有设置改动即时生效并回写 SharedPreferences，无保存按钮；
/// 交互控件命中均 ≥ `m = max(48, 48 / UiScale.factor)`，连续滑杆提供步进点选与数值输入。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  static const routeName = '/settings';
  static const _fixedSnapOptions = <int>[5, 10, 15, 30];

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
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.all(AppConstants.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'JSON 导出预览',
              style: Theme.of(sheetContext).textTheme.titleMedium,
            ),
            const SizedBox(height: AppConstants.sm),
            Text(
              '当前已生成本地 JSON 快照；系统文件保存/分享面板将在引入 file_picker 与 share_plus 后接通。',
              style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(
                color: sheetContext.timelineTokens.axisLabel,
              ),
            ),
            const SizedBox(height: AppConstants.md),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Theme.of(sheetContext).colorScheme.surface,
                  borderRadius: BorderRadius.circular(AppRadius.input),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppConstants.sm),
                  child: SelectableText(
                    json,
                    key: const Key('exportJsonPreview'),
                    style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppConstants.md),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: AppConstants.sm,
              children: <Widget>[
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: Size(target, target),
                  ),
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  child: const Text('关闭'),
                ),
                FilledButton(
                  key: const Key('copyExportJson'),
                  style: FilledButton.styleFrom(
                    minimumSize: Size(target, target),
                  ),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: json));
                    if (!sheetContext.mounted) return;
                    Navigator.of(sheetContext).pop();
                    ScaffoldMessenger.of(context)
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
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final zoom = ref.watch(zoomLevelProvider);
    final target = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;
    final customStart = settings.customStartHour ?? 8;
    final customEnd = settings.customEndHour ?? 22;

    return Scaffold(
      appBar: AppBar(
        leadingWidth: target + 8,
        leading: Center(
          child: IconButton(
            key: const ValueKey<String>('settingsBackButton'),
            tooltip: '返回时间轴',
            constraints: BoxConstraints(
              minWidth: target,
              minHeight: target,
            ),
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
        title: const Text('设置'),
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
          AppConstants.sm,
          AppConstants.lg,
          AppConstants.xl,
        ),
        children: <Widget>[
          const AppSectionHeader('默认事件'),
          AppSurfaceCard(
            color: scheme.surfaceContainerLowest,
            padding: const EdgeInsets.all(AppConstants.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '默认时长：${settings.defaultDurationMinutes} 分钟',
                        key: const Key('settingsDurationLabel'),
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                    ),
                    TextButton(
                      key: const Key('settingsDurationInputButton'),
                      style: TextButton.styleFrom(
                        minimumSize: Size(target, target),
                      ),
                      onPressed: () => _promptDurationInput(
                        context,
                        ref,
                        settings.defaultDurationMinutes,
                      ),
                      child: const Text('输入'),
                    ),
                  ],
                ),
                Row(
                  children: <Widget>[
                    IconButton(
                      key: const Key('settingsDurationMinus'),
                      tooltip: '减少 5 分钟',
                      style: IconButton.styleFrom(
                        minimumSize: Size(target, target),
                      ),
                      onPressed: settings.defaultDurationMinutes > 5
                          ? () => unawaited(
                              _setDuration(
                                ref,
                                settings.defaultDurationMinutes - 5,
                              ),
                            )
                          : null,
                      icon: const Icon(Icons.remove_rounded),
                    ),
                    Expanded(
                      child: Slider(
                        key: const Key('settingsDurationSlider'),
                        min: 5,
                        max: 120,
                        divisions: 23,
                        label: '${settings.defaultDurationMinutes} 分钟',
                        value: settings.defaultDurationMinutes
                            .clamp(5, 120)
                            .toDouble(),
                        onChanged: (value) =>
                            unawaited(_setDuration(ref, value.round())),
                      ),
                    ),
                    IconButton(
                      key: const Key('settingsDurationPlus'),
                      tooltip: '增加 5 分钟',
                      style: IconButton.styleFrom(
                        minimumSize: Size(target, target),
                      ),
                      onPressed: settings.defaultDurationMinutes < 120
                          ? () => unawaited(
                              _setDuration(
                                ref,
                                settings.defaultDurationMinutes + 5,
                              ),
                            )
                          : null,
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppConstants.lg),
          const AppSectionHeader('拖拽与吸附'),
          AppSurfaceCard(
            color: scheme.surfaceContainerLowest,
            padding: const EdgeInsets.all(AppConstants.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppSegmentedControl<String>(
                  key: const Key('settingsSnapMode'),
                  options: const <AppSegmentOption<String>>[
                    AppSegmentOption('固定粒度', 'fixed'),
                    AppSegmentOption('跟随缩放', 'zoom_based'),
                  ],
                  selected: settings.snapGranularity,
                  onChanged: (next) => unawaited(
                    ref
                        .read(settingsProvider.notifier)
                        .update((s) => s.setSnapGranularity(next)),
                  ),
                ),
                if (settings.snapGranularity == 'fixed') ...<Widget>[
                  const SizedBox(height: AppConstants.md),
                  Text(
                    '固定吸附粒度（分钟）',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: context.timelineTokens.axisLabel,
                    ),
                  ),
                  const SizedBox(height: AppConstants.sm),
                  AppSegmentedControl<int>(
                    key: const Key('settingsFixedSnap'),
                    options: _fixedSnapOptions
                        .map((m) => AppSegmentOption('$m', m))
                        .toList(growable: false),
                    selected: settings.fixedSnapMinutes,
                    onChanged: (next) => unawaited(
                      ref
                          .read(settingsProvider.notifier)
                          .update((s) => s.setFixedSnapMinutes(next)),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppConstants.lg),
          const AppSectionHeader('时间轴'),
          AppSurfaceCard(
            color: scheme.surfaceContainerLowest,
            padding: const EdgeInsets.all(AppConstants.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  '显示范围',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: context.timelineTokens.axisLabel,
                  ),
                ),
                const SizedBox(height: AppConstants.sm),
                AppSegmentedControl<String>(
                  key: const Key('settingsTimelineRange'),
                  options: const <AppSegmentOption<String>>[
                    AppSegmentOption('24 小时', 'full_24h'),
                    AppSegmentOption('自定义', 'custom'),
                  ],
                  selected: settings.isFull24h ? 'full_24h' : 'custom',
                  onChanged: (next) => unawaited(
                    ref.read(settingsProvider.notifier).update((s) {
                      s.setTimelineRange(next);
                      if (next == 'custom') {
                        s.setCustomStartHour(settings.customStartHour ?? 8);
                        s.setCustomEndHour(settings.customEndHour ?? 22);
                      }
                    }),
                  ),
                ),
                if (!settings.isFull24h) ...<Widget>[
                  const SizedBox(height: AppConstants.sm),
                  _HourStepperTile(
                    title: '起始小时',
                    value: customStart,
                    min: 0,
                    max: customEnd - 1,
                    minusKey: const Key('settingsStartHourMinus'),
                    plusKey: const Key('settingsStartHourPlus'),
                    onChanged: (v) => unawaited(
                      ref
                          .read(settingsProvider.notifier)
                          .update((s) => s.setCustomStartHour(v)),
                    ),
                  ),
                  _HourStepperTile(
                    title: '结束小时',
                    value: customEnd,
                    min: customStart + 1,
                    max: 24,
                    minusKey: const Key('settingsEndHourMinus'),
                    plusKey: const Key('settingsEndHourPlus'),
                    onChanged: (v) => unawaited(
                      ref
                          .read(settingsProvider.notifier)
                          .update((s) => s.setCustomEndHour(v)),
                    ),
                  ),
                ],
                const SizedBox(height: AppConstants.md),
                Text(
                  '时间轴密度',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: context.timelineTokens.axisLabel,
                  ),
                ),
                const SizedBox(height: AppConstants.sm),
                AppSegmentedControl<double>(
                  key: const Key('settingsDensity'),
                  emptySelectionAllowed: true,
                  options: const <AppSegmentOption<double>>[
                    AppSegmentOption('标准 70dp', AppConstants.defaultZoom),
                    AppSegmentOption('紧凑 23dp', AppConstants.denseZoom),
                  ],
                  selected: (zoom - AppConstants.defaultZoom).abs() < 0.01
                      ? AppConstants.defaultZoom
                      : (zoom - AppConstants.denseZoom).abs() < 0.01
                      ? AppConstants.denseZoom
                      : null,
                  onChanged: (next) {
                    ref.read(zoomLevelProvider.notifier).state = next;
                    unawaited(
                      ref
                          .read(settingsProvider.notifier)
                          .update((s) => s.setZoomLevel(next)),
                    );
                  },
                ),
                const SizedBox(height: AppConstants.md),
                const Divider(height: 1),
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: target),
                  child: SwitchListTile(
                    key: const Key('settingsTimelineSwipeDay'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('页内左右滑动切换日期'),
                    subtitle: const Text('默认开启，时间轴页内左右滑优先切天；关闭后内容区左滑切换至文件栏'),
                    value: settings.timelineSwipeDayEnabled,
                    onChanged: (next) => unawaited(
                      ref
                          .read(settingsProvider.notifier)
                          .update((s) => s.setTimelineSwipeDayEnabled(next)),
                    ),
                  ),
                ),
                const Divider(height: 1),
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: target),
                  child: SwitchListTile(
                    key: const Key('settingsCheckinStats'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('打卡统计'),
                    subtitle: const Text('默认关闭；开启后在「更多」与日程清单顶部展示连续打卡与近 7 日完成统计'),
                    value: settings.checkinStatsEnabled,
                    onChanged: (next) => unawaited(
                      ref
                          .read(settingsProvider.notifier)
                          .update((s) => s.setCheckinStatsEnabled(next)),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppConstants.lg),
          const AppSectionHeader('外观'),
          AppSurfaceCard(
            color: scheme.surfaceContainerLowest,
            padding: const EdgeInsets.all(AppConstants.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppSegmentedControl<String>(
                  key: const Key('settingsThemeMode'),
                  options: const <AppSegmentOption<String>>[
                    AppSegmentOption('跟随系统', 'system'),
                    AppSegmentOption('亮色', 'light'),
                    AppSegmentOption('暗色', 'dark'),
                  ],
                  selected: settings.themeMode,
                  onChanged: (next) => unawaited(
                    ref
                        .read(settingsProvider.notifier)
                        .update((s) => s.setThemeMode(next)),
                  ),
                ),
                const SizedBox(height: AppConstants.md),
                Text(
                  '文字大小',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: context.timelineTokens.axisLabel,
                  ),
                ),
                const SizedBox(height: AppConstants.sm),
                AppSegmentedControl<String>(
                  key: const Key('settingsTextScaleMode'),
                  options: const <AppSegmentOption<String>>[
                    AppSegmentOption('跟随系统', 'system'),
                    AppSegmentOption('标准', 'standard'),
                    AppSegmentOption('偏大', 'large'),
                  ],
                  selected: settings.textScaleMode,
                  onChanged: (next) => unawaited(
                    ref
                        .read(settingsProvider.notifier)
                        .update((s) => s.setTextScaleMode(next)),
                  ),
                ),
                const SizedBox(height: AppConstants.xs),
                Text(
                  '跟随系统时自动限幅，避免大字体挤占布局',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.timelineTokens.axisLabel,
                  ),
                ),
                const SizedBox(height: AppConstants.md),
                Text(
                  '分类卡配色',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: context.timelineTokens.axisLabel,
                  ),
                ),
                const SizedBox(height: AppConstants.sm),
                AppSegmentedControl<String>(
                  key: const Key('settingsDeckColorStyle'),
                  options: DeckColorStyle.values
                      .map((s) => AppSegmentOption(s.label, s.storageKey))
                      .toList(growable: false),
                  selected: settings.deckColorStyle,
                  onChanged: (next) => unawaited(
                    ref
                        .read(settingsProvider.notifier)
                        .update((s) => s.setDeckColorStyle(next)),
                  ),
                ),
                const SizedBox(height: AppConstants.sm),
                _DeckStylePreviewRow(
                  style: DeckColorStyle.fromStorageKey(settings.deckColorStyle),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppConstants.lg),
          const AppSectionHeader('数据'),
          AppSurfaceCard(
            color: scheme.surfaceContainerLowest,
            child: Column(
              children: <Widget>[
                ListTile(
                  key: const Key('settingsExportJson'),
                  minTileHeight: target,
                  leading: const Icon(Icons.file_download_rounded),
                  title: const Text('导出 JSON'),
                  subtitle: const Text('生成本地 JSON 快照并支持复制'),
                  onTap: () => unawaited(_exportJson(context, ref)),
                ),
                const Divider(height: 1),
                ListTile(
                  minTileHeight: target,
                  enabled: false,
                  leading: const Icon(Icons.file_upload_rounded),
                  title: const Text('导入 JSON（后续版本）'),
                ),
                const Divider(height: 1),
                ListTile(
                  minTileHeight: target,
                  enabled: false,
                  leading: const Icon(Icons.delete_outline_rounded),
                  title: const Text('清空数据（后续版本）'),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppConstants.lg),
          const AppSectionHeader('关于'),
          AppSurfaceCard(
            color: scheme.surfaceContainerLowest,
            child: Column(
              children: <Widget>[
                ListTile(
                  minTileHeight: target,
                  title: const Text('版本'),
                  subtitle: const Text('0.1.0+1 · 本地优先、零权限离线'),
                ),
                const Divider(height: 1),
                ListTile(
                  key: const Key('settingsLicenses'),
                  minTileHeight: target,
                  leading: const Icon(Icons.description_outlined),
                  title: const Text('开源许可'),
                  subtitle: const Text('查看应用及全部依赖的开源许可协议'),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: '轻刻（SlotLine）',
                    applicationVersion: '0.1.0+1',
                    applicationLegalese: '本应用为独立开发的本地离线日历工具，不收集或上传任何日程数据。',
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  minTileHeight: target,
                  title: const Text('独立开发声明'),
                  subtitle: const Text(
                    '本应用为独立开发的本地日历工具，不收集或上传任何日程数据，与任何第三方日历品牌无关联。',
                  ),
                ),
              ],
            ),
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
    final formatted = '${value.toString().padLeft(2, '0')}:00';
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            '$title：$formatted',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        IconButton(
          key: minusKey,
          tooltip: '减少 1 小时',
          style: IconButton.styleFrom(minimumSize: Size(target, target)),
          onPressed: value > min ? () => onChanged(value - 1) : null,
          icon: const Icon(Icons.remove),
        ),
        IconButton(
          key: plusKey,
          tooltip: '增加 1 小时',
          style: IconButton.styleFrom(minimumSize: Size(target, target)),
          onPressed: value < max ? () => onChanged(value + 1) : null,
          icon: const Icon(Icons.add),
        ),
      ],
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
    return AlertDialog(
      title: const Text('输入默认时长（分钟）'),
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
          constraints: BoxConstraints(minHeight: target),
          border: const OutlineInputBorder(),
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
          style: FilledButton.styleFrom(minimumSize: Size(target, target)),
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

    return Row(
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
