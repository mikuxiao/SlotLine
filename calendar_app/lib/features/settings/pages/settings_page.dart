import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import '../../calendar/widgets/bottom_nav_bar.dart';

/// 设置页（§6.4，T17/T70/T77）：
/// 所有设置改动即时生效并回写 SharedPreferences，无保存按钮；
/// 交互控件命中均 ≥ `m = max(48, 48 / UiScale.factor)`，连续滑杆提供步进点选与数值输入。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  static const routeName = '/settings';
  static const _settingsNavIndex = 4;
  static const _timelineNavIndex = 1;
  static const _fixedSnapOptions = <int>[5, 10, 15, 30];

  void _onNavTap(BuildContext context, int index) {
    if (index == _settingsNavIndex) return;
    if (index == _timelineNavIndex) {
      Navigator.of(context).maybePop();
      return;
    }
    final label = BottomNavBar.items[index].label;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$label 将在后续里程碑开放'),
          behavior: SnackBarBehavior.floating,
          duration: AppConstants.undoSnackbarDuration,
        ),
      );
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
    final segStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(target, target)),
      tapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
    );
    Widget minTarget(Widget child) => ConstrainedBox(
      constraints: BoxConstraints(minHeight: target),
      child: child,
    );
    final customStart = settings.customStartHour ?? 8;
    final customEnd = settings.customEndHour ?? 22;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      bottomNavigationBar: BottomNavBar(
        currentIndex: _settingsNavIndex,
        onTapItem: (index) => _onNavTap(context, index),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.lg,
          AppConstants.sm,
          AppConstants.lg,
          AppConstants.xl,
        ),
        children: <Widget>[
          const _GroupTitle('默认事件'),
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
                style: TextButton.styleFrom(minimumSize: Size(target, target)),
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
                style: IconButton.styleFrom(minimumSize: Size(target, target)),
                onPressed: settings.defaultDurationMinutes > 5
                    ? () => unawaited(
                        _setDuration(ref, settings.defaultDurationMinutes - 5),
                      )
                    : null,
                icon: const Icon(Icons.remove),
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
                style: IconButton.styleFrom(minimumSize: Size(target, target)),
                onPressed: settings.defaultDurationMinutes < 120
                    ? () => unawaited(
                        _setDuration(ref, settings.defaultDurationMinutes + 5),
                      )
                    : null,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          const Divider(height: AppConstants.xl),
          const _GroupTitle('拖拽与吸附'),
          minTarget(
            SegmentedButton<String>(
              key: const Key('settingsSnapMode'),
              showSelectedIcon: false,
              style: segStyle,
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(value: 'fixed', label: Text('固定粒度')),
                ButtonSegment<String>(
                  value: 'zoom_based',
                  label: Text('跟随缩放'),
                ),
              ],
              selected: <String>{settings.snapGranularity},
              onSelectionChanged: (set) => unawaited(
                ref
                    .read(settingsProvider.notifier)
                    .update((s) => s.setSnapGranularity(set.first)),
              ),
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
            minTarget(
              SegmentedButton<int>(
                key: const Key('settingsFixedSnap'),
                showSelectedIcon: false,
                style: segStyle,
                segments: _fixedSnapOptions
                    .map(
                      (minutes) => ButtonSegment<int>(
                        value: minutes,
                        label: Text('$minutes'),
                      ),
                    )
                    .toList(growable: false),
                selected: <int>{settings.fixedSnapMinutes},
                onSelectionChanged: (set) => unawaited(
                  ref
                      .read(settingsProvider.notifier)
                      .update((s) => s.setFixedSnapMinutes(set.first)),
                ),
              ),
            ),
          ],
          const Divider(height: AppConstants.xl),
          const _GroupTitle('时间轴'),
          Text(
            '显示范围',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: context.timelineTokens.axisLabel,
            ),
          ),
          const SizedBox(height: AppConstants.sm),
          minTarget(
            SegmentedButton<String>(
              key: const Key('settingsTimelineRange'),
              showSelectedIcon: false,
              style: segStyle,
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(value: 'full_24h', label: Text('24 小时')),
                ButtonSegment<String>(value: 'custom', label: Text('自定义')),
              ],
              selected: <String>{settings.isFull24h ? 'full_24h' : 'custom'},
              onSelectionChanged: (set) {
                final next = set.first;
                unawaited(
                  ref.read(settingsProvider.notifier).update((s) {
                    s.setTimelineRange(next);
                    if (next == 'custom') {
                      s.setCustomStartHour(settings.customStartHour ?? 8);
                      s.setCustomEndHour(settings.customEndHour ?? 22);
                    }
                  }),
                );
              },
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
          minTarget(
            SegmentedButton<double>(
              key: const Key('settingsDensity'),
              showSelectedIcon: false,
              emptySelectionAllowed: true,
              style: segStyle,
              segments: const <ButtonSegment<double>>[
                ButtonSegment<double>(
                  value: AppConstants.defaultZoom,
                  label: Text('标准 70dp'),
                ),
                ButtonSegment<double>(
                  value: AppConstants.denseZoom,
                  label: Text('紧凑 23dp'),
                ),
              ],
              selected: <double>{
                if ((zoom - AppConstants.defaultZoom).abs() < 0.01)
                  AppConstants.defaultZoom,
                if ((zoom - AppConstants.denseZoom).abs() < 0.01)
                  AppConstants.denseZoom,
              },
              onSelectionChanged: (set) {
                if (set.isEmpty) return;
                final next = set.first;
                ref.read(zoomLevelProvider.notifier).state = next;
                unawaited(
                  ref
                      .read(settingsProvider.notifier)
                      .update((s) => s.setZoomLevel(next)),
                );
              },
            ),
          ),
          const Divider(height: AppConstants.xl),
          const _GroupTitle('外观'),
          minTarget(
            SegmentedButton<String>(
              key: const Key('settingsThemeMode'),
              showSelectedIcon: false,
              style: segStyle,
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(value: 'system', label: Text('跟随系统')),
                ButtonSegment<String>(value: 'light', label: Text('亮色')),
                ButtonSegment<String>(value: 'dark', label: Text('暗色')),
              ],
              selected: <String>{settings.themeMode},
              onSelectionChanged: (set) => unawaited(
                ref
                    .read(settingsProvider.notifier)
                    .update((s) => s.setThemeMode(set.first)),
              ),
            ),
          ),
          const Divider(height: AppConstants.xl),
          const _GroupTitle('数据'),
          ListTile(
            key: const Key('settingsExportJson'),
            contentPadding: EdgeInsets.zero,
            minTileHeight: target,
            leading: const Icon(Icons.file_download_outlined),
            title: const Text('导出 JSON'),
            subtitle: const Text('生成本地 JSON 快照并支持复制'),
            onTap: () => unawaited(_exportJson(context, ref)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: target,
            enabled: false,
            leading: const Icon(Icons.file_upload_outlined),
            title: const Text('导入 JSON（后续版本）'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: target,
            enabled: false,
            leading: const Icon(Icons.delete_outline),
            title: const Text('清空数据（后续版本）'),
          ),
          const Divider(height: AppConstants.xl),
          const _GroupTitle('关于'),
          ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: target,
            title: const Text('版本'),
            subtitle: const Text('1.0.0+1 · 本地优先、零权限离线'),
          ),
          ListTile(
            key: const Key('settingsLicenses'),
            contentPadding: EdgeInsets.zero,
            minTileHeight: target,
            leading: const Icon(Icons.description_outlined),
            title: const Text('开源许可'),
            subtitle: const Text('查看应用及全部依赖的开源许可协议'),
            onTap: () => showLicensePage(
              context: context,
              applicationName: '日程',
              applicationVersion: '1.0.0+1',
              applicationLegalese: '本应用为独立开发的本地离线日历工具，不收集或上传任何日程数据。',
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: target,
            title: const Text('独立开发声明'),
            subtitle: const Text('本应用为独立开发的本地日历工具，不收集或上传任何日程数据，与任何第三方日历品牌无关联。'),
          ),
        ],
      ),
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppConstants.sm),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        color: context.timelineTokens.axisLabel,
      ),
    ),
  );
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
