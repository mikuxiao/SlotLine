import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_date_time_picker.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/backup/backup_crypto.dart';
import '../../../data/backup/backup_engine.dart';
import '../../../data/backup/backup_models.dart';
import '../../../providers/backup_provider.dart';

/// 数据管理子页面统一壳：与设置页、小组件页完全同源的浅灰画布、吸顶细线顶栏与 ≥48dp 返回按钮。
class DataManagementScaffold extends StatelessWidget {
  const DataManagementScaffold({
    super.key,
    required this.title,
    required this.children,
    this.actions,
  });

  final String title;
  final List<Widget> children;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final canvasBg = dark ? theme.scaffoldBackgroundColor : AppColors.listCanvas;
    final topDividerThickness = dark ? 1.0 : AppConstants.hairlineDivider;
    final topDividerColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.45)
        : AppColors.divider.withValues(alpha: 0.7);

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
            tooltip: '返回',
            constraints: BoxConstraints(minWidth: target, minHeight: target),
            icon: Icon(
              Icons.arrow_back_rounded,
              color: dark ? scheme.onSurface : AppColors.titleDark,
            ),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
        title: Text(
          title,
          style: AppTextStyles.topBarTitle.copyWith(
            fontSize: 17.5,
            fontWeight: FontWeight.w700,
            color: dark ? scheme.onSurface : AppColors.titleDark,
          ),
        ),
        actions: actions,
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
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppConstants.lg,
            14,
            AppConstants.lg,
            32,
          ),
          children: children,
        ),
      ),
    );
  }
}

/// 统一数据管理列表行（32dp 柔彩图标徽章 + 标题/说明 + 可选胶囊标签 + 右箭头，命中 ≥48dp）。
class DataManagementNavRow extends StatelessWidget {
  const DataManagementNavRow({
    super.key,
    this.rowKey,
    required this.icon,
    required this.title,
    this.subtitle,
    this.subtitleMaxLines = 2,
    this.badgeText,
    this.accentBadge = false,
    this.neutralBadge = false,
    this.badgeColor,
    this.disabled = false,
    this.showChevron = true,
    this.trailing,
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
  final Color? badgeColor;
  final bool disabled;
  final bool showChevron;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final interactive = !disabled && onTap != null;

    final titleColor = disabled
        ? (dark
              ? scheme.onSurfaceVariant.withValues(alpha: 0.55)
              : AppColors.textMuted)
        : (dark ? scheme.onSurface : AppColors.textPrimary);
    final subtitleColor = disabled
        ? (dark
              ? scheme.onSurfaceVariant.withValues(alpha: 0.45)
              : AppColors.textMuted)
        : (dark ? scheme.onSurfaceVariant : AppColors.textSecondary);

    final content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: math.max(54.0, target)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            AppRowIconBadge(
              icon: icon,
              color: badgeColor,
              neutral: neutralBadge,
              disabled: disabled,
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
              DataPillBadge(text: badgeText!, accent: accentBadge),
            ],
            if (trailing != null) ...<Widget>[
              const SizedBox(width: 6),
              trailing!,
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

    if (!interactive) return KeyedSubtree(key: rowKey, child: content);
    return InkWell(key: rowKey, onTap: onTap, child: content);
  }
}

/// 统一数据管理开关行。
class DataManagementSwitchRow extends StatelessWidget {
  const DataManagementSwitchRow({
    super.key,
    this.rowKey,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.badgeColor,
    this.neutralBadge = false,
  });

  final Key? rowKey;
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? badgeColor;
  final bool neutralBadge;

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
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

/// 小巧状态胶囊标签。
class DataPillBadge extends StatelessWidget {
  const DataPillBadge({
    super.key,
    required this.text,
    this.accent = false,
    this.color,
  });

  final String text;
  final bool accent;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final custom = color;

    final Color bg;
    final Color border;
    final Color fg;
    if (custom != null) {
      bg = dark
          ? custom.withValues(alpha: 0.22)
          : Color.lerp(Colors.white, custom, 0.14)!;
      border = custom.withValues(alpha: dark ? 0.42 : 0.30);
      fg = custom;
    } else if (accent) {
      bg = dark
          ? AppColors.primaryDarkTheme.withValues(alpha: 0.20)
          : AppColors.primaryContainer;
      border = dark
          ? AppColors.primaryDarkTheme.withValues(alpha: 0.36)
          : const Color(0xFFD2E3FC);
      fg = dark ? AppColors.primaryDarkTheme : AppColors.onPrimaryContainer;
    } else {
      bg = dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA);
      border = dark
          ? scheme.outlineVariant.withValues(alpha: 0.45)
          : const Color(0xFFE6EAF0);
      fg = dark ? scheme.onSurfaceVariant : AppColors.textMuted;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          fontFeatures: AppTextStyles.tabularFigures,
          color: fg,
        ),
      ),
    );
  }
}

/// 统一格式化本地时间戳 `YYYY-MM-DD HH:mm`。
String formatBackupDateTime(DateTime dt) {
  final local = dt.toLocal();
  return '${local.year}-${TimeUtils.twoDigit(local.month)}-${TimeUtils.twoDigit(local.day)} '
      '${TimeUtils.twoDigit(local.hour)}:${TimeUtils.twoDigit(local.minute)}';
}

/// 统一轻提示。
void showDataSnackBar(
  BuildContext context,
  String message, {
  bool isError = false,
}) {
  if (!context.mounted) return;
  final scheme = Theme.of(context).colorScheme;
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? scheme.error : null,
        behavior: SnackBarBehavior.floating,
      ),
    );
}

/// 弹出加密备份解锁密码输入框（展示明文头中的创建时间、来源设备与密码提示语）。
Future<String?> showBackupPasswordPromptPanel(
  BuildContext context, {
  required EncryptedBackupHeader header,
  String? errorMessage,
}) async {
  return showAppFloatingPanel<String>(
    context: context,
    barrierLabel: '输入备份密码',
    maxWidth: 384,
    builder: (sheetContext) => _PasswordPromptPanel(
      header: header,
      initialError: errorMessage,
    ),
  );
}

class _PasswordPromptPanel extends StatefulWidget {
  const _PasswordPromptPanel({
    required this.header,
    this.initialError,
  });

  final EncryptedBackupHeader header;
  final String? initialError;

  @override
  State<_PasswordPromptPanel> createState() => _PasswordPromptPanelState();
}

class _PasswordPromptPanelState extends State<_PasswordPromptPanel> {
  final TextEditingController _ctrl = TextEditingController();
  bool _obscure = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _error = widget.initialError;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final val = _ctrl.text.trim();
    if (val.isEmpty) {
      setState(() => _error = '请输入备份密码或 24 位恢复码');
      return;
    }
    Navigator.of(context).pop(val);
  }

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final h = widget.header;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppFloatingPanelHeader(
          icon: Icons.lock_outline_rounded,
          title: '解密加密备份包',
          onClose: () => Navigator.of(context).pop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppFloatingPanelCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '备份时间：${formatBackupDateTime(h.createdAt)}',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '来源设备：${h.deviceLabel}  ·  原包约 ${formatByteSize(h.plainBytes)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: dark
                              ? scheme.onSurfaceVariant
                              : AppColors.textSecondary,
                        ),
                      ),
                      if (h.passwordHint.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 6),
                        Text(
                          '密码提示：${h.passwordHint}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _ctrl,
                  obscureText: _obscure,
                  autofocus: true,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: '备份密码 / 24 位恢复码',
                    errorText: _error,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    suffixIcon: IconButton(
                      tooltip: _obscure ? '显示密码' : '隐藏密码',
                      onPressed: () => setState(() => _obscure = !_obscure),
                      icon: Icon(
                        _obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: Size(target, target),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: Size(target, target),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: _submit,
                      child: const Text('解锁并预览'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 弹出备份包导入前预览与恢复模式确认面板（返回用户选择的 [RestoreMode]，取消返回 null）。
Future<RestoreMode?> showBackupPreviewAndRestorePanel(
  BuildContext context, {
  required BackupPreview preview,
}) {
  return showAppFloatingPanel<RestoreMode>(
    context: context,
    barrierLabel: '预览备份内容',
    maxWidth: 400,
    builder: (sheetContext) => _BackupPreviewPanel(preview: preview),
  );
}

class _BackupPreviewPanel extends StatefulWidget {
  const _BackupPreviewPanel({required this.preview});

  final BackupPreview preview;

  @override
  State<_BackupPreviewPanel> createState() => _BackupPreviewPanelState();
}

class _BackupPreviewPanelState extends State<_BackupPreviewPanel> {
  RestoreMode _mode = RestoreMode.merge;

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final m = widget.preview.manifest;
    final s = m.summary;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppFloatingPanelHeader(
          icon: Icons.inventory_2_outlined,
          title: '备份包预览与恢复',
          trailing: DataPillBadge(
            text: widget.preview.isEncrypted ? '已解密校验' : 'SHA-256 通过',
            accent: true,
          ),
          onClose: () => Navigator.of(context).pop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppFloatingPanelCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '备份时间：${formatBackupDateTime(m.createdAt)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '来源：${m.deviceLabel} (${m.devicePlatform})  ·  大小 ${formatByteSize(widget.preview.fileSizeBytes)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: dark
                              ? scheme.onSurfaceVariant
                              : AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: <Widget>[
                          DataPillBadge(text: '日程 ${s.eventsCount} 条', accent: true),
                          DataPillBadge(
                            text: '文件栏 ${s.shelfFoldersCount} 夹 / ${s.shelfTodosCount} 待办',
                          ),
                          DataPillBadge(text: '附件 ${s.attachmentsCount} 个'),
                          DataPillBadge(text: '插件 ${s.pluginsCount} 个'),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '日程比对：预计新增 ${widget.preview.newEventCount} 条，与本机同 ID 冲突 ${widget.preview.conflictingEventCount} 条。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: dark
                              ? scheme.onSurfaceVariant
                              : AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.preview.pluginItems.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  AppFloatingPanelCard(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '包含插件数据（${widget.preview.pluginItems.length}）',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final item in widget.preview.pluginItems) ...<Widget>[
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    '${item.meta.displayName} (v${item.meta.pluginVersion})',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                                DataPillBadge(
                                  text: switch (item.status) {
                                    PluginCompatStatus.ready => '可恢复',
                                    PluginCompatStatus.notInstalled => '未安装·无损保留',
                                    PluginCompatStatus.versionTooLow => '版本偏低·暂存',
                                  },
                                  accent: item.status == PluginCompatStatus.ready,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (widget.preview.warnings.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  AppFloatingPanelCard(
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      widget.preview.warnings.join('\n'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  '恢复方式',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: dark
                        ? scheme.onSurfaceVariant
                        : AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                AppSegmentedControl<RestoreMode>(
                  options: const <AppSegmentOption<RestoreMode>>[
                    AppSegmentOption('合并导入', RestoreMode.merge),
                    AppSegmentOption('完全覆盖', RestoreMode.replace),
                  ],
                  selected: _mode,
                  onChanged: (next) => setState(() => _mode = next),
                ),
                const SizedBox(height: 8),
                Text(
                  _mode == RestoreMode.merge
                      ? '合并导入：保留本机现有日程与设置，仅补充备份包中的新增记录（同 ID 冲突保留本机）。'
                      : '完全覆盖：用备份包完整还原日程、文件栏、节点、扩展属性、图片与全部 15 项设置；执行前会自动生成一份本地安全回滚快照。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    height: 1.4,
                    color: dark
                        ? scheme.onSurfaceVariant
                        : AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: Size(target, target),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: Size(target, target),
                        backgroundColor: _mode == RestoreMode.replace
                            ? scheme.error
                            : null,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () => Navigator.of(context).pop(_mode),
                      child: Text(
                        _mode == RestoreMode.replace ? '确认覆盖恢复' : '开始合并导入',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 恢复完成后的分项结果报告面板。
Future<void> showBackupRestoreReportPanel(
  BuildContext context, {
  required BackupRestoreReport report,
}) {
  final target = UiScale.minTouchTargetOf(context);
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final dark = context.isDark;

  return showAppFloatingPanel<void>(
    context: context,
    barrierLabel: '恢复结果报告',
    maxWidth: 400,
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppFloatingPanelHeader(
          icon: Icons.check_circle_outline_rounded,
          title: '恢复完成（${report.mode.label}）',
          onClose: () => Navigator.of(sheetContext).pop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppFloatingPanelCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      for (final sec in report.sectionOutcomes)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  sec.displayName,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              Text(
                                sec.message ??
                                    '导入 ${sec.importedCount} · 跳过 ${sec.skippedCount}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: AppTextStyles.tabularFigures,
                                ),
                              ),
                            ],
                          ),
                        ),
                      const Divider(height: 14),
                      Text(
                        '持久化附件已还原 ${report.attachmentsRestored} 个；桌面小组件已自动同步刷新。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: dark
                              ? scheme.onSurfaceVariant
                              : AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (report.vaultedPlugins.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  AppFloatingPanelCard(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '已无损保留未安装插件数据（${report.vaultedPlugins.length}）',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: scheme.primary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '后续从插件市场安装对应插件后将自动认领激活，下次备份也会原样携带：\n'
                          '${report.vaultedPlugins.map((p) => '· ${p.displayName} (${p.marketId ?? p.pluginId})').join('\n')}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
                if (report.versionBlockedPlugins.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  AppFloatingPanelCard(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      '以下插件本机版本低于备份最低要求，已保护性转入保留区（请先升级插件）：\n'
                      '${report.versionBlockedPlugins.map((p) => '· ${p.displayName}（需 ≥ v${p.minPluginVersion}）').join('\n')}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ),
                ],
                if (report.isolatedPluginErrors.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  AppFloatingPanelCard(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      '部分插件恢复失败已隔离（未影响核心数据）：\n${report.isolatedPluginErrors.join('\n')}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: Size(target, target),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: const Text('完成'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// 桌面端/无原生 SAF 时的文件路径兜底输入弹窗。
Future<Uint8List?> showManualFilePathPickPanel(
  BuildContext context, {
  required String title,
  required String hint,
}) async {
  final ctrl = TextEditingController();
  String? error;
  try {
    return await showAppFloatingPanel<Uint8List>(
      context: context,
      barrierLabel: title,
      maxWidth: 400,
      builder: (sheetContext) => StatefulBuilder(
        builder: (ctx, setState) {
          final target = UiScale.minTouchTargetOf(ctx);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppFloatingPanelHeader(
                icon: Icons.folder_open_outlined,
                title: title,
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TextField(
                      controller: ctrl,
                      autofocus: true,
                      decoration: InputDecoration(
                        labelText: '本机文件完整路径',
                        hintText: hint,
                        errorText: error,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: Size(target, target),
                          ),
                          onPressed: () => Navigator.of(sheetContext).pop(),
                          child: const Text('取消'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: Size(target, target),
                          ),
                          onPressed: () async {
                            final path = ctrl.text.trim().replaceAll('"', '');
                            if (path.isEmpty) {
                              setState(() => error = '请输入文件路径');
                              return;
                            }
                            final f = File(path);
                            if (!f.existsSync()) {
                              setState(() => error = '文件不存在：$path');
                              return;
                            }
                            final bytes = await f.readAsBytes();
                            if (!sheetContext.mounted) return;
                            Navigator.of(sheetContext).pop(bytes);
                          },
                          child: const Text('读取文件'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  } finally {
    ctrl.dispose();
  }
}

/// 统一执行「选文件字节流 → 自动解密（含重试） → 预览确认 → 原子恢复 → 展示报告」全闭环。
Future<void> runInteractiveBackupRestoreFlow({
  required BuildContext context,
  required BackupController controller,
  required Uint8List bytes,
  String? prefilledPassphrase,
}) async {
  String? passphrase = prefilledPassphrase;
  BackupPreview? preview;

  while (preview == null) {
    try {
      preview = await controller.previewBackupBytes(
        bytes,
        passphrase: passphrase,
      );
    } on BackupPasswordRequiredException catch (e) {
      if (!context.mounted) return;
      final entered = await showBackupPasswordPromptPanel(
        context,
        header: e.header,
      );
      if (entered == null) return;
      passphrase = entered;
    } on BackupCryptoException catch (e) {
      if (!context.mounted) return;
      if (e.isWrongPassphrase) {
        final header = BackupCrypto.tryReadHeader(bytes);
        if (header == null) {
          showDataSnackBar(context, e.message, isError: true);
          return;
        }
        final entered = await showBackupPasswordPromptPanel(
          context,
          header: header,
          errorMessage: e.message,
        );
        if (entered == null) return;
        passphrase = entered;
      } else {
        showDataSnackBar(context, e.message, isError: true);
        return;
      }
    } catch (e) {
      if (!context.mounted) return;
      showDataSnackBar(context, '解析备份包失败：$e', isError: true);
      return;
    }
  }

  if (!context.mounted) return;
  final chosenMode = await showBackupPreviewAndRestorePanel(
    context,
    preview: preview,
  );
  if (chosenMode == null || !context.mounted) return;

  try {
    final report = await controller.restoreBackupBytes(
      bytes,
      mode: chosenMode,
      passphrase: passphrase,
    );
    if (!context.mounted) return;
    await showBackupRestoreReportPanel(context, report: report);
  } catch (e) {
    if (!context.mounted) return;
    showDataSnackBar(context, '恢复失败：$e', isError: true);
  }
}

/// 统一的定时备份配置面板（同时服务于本地备份页与网盘备份页）：
/// - 支持关闭 / 每 6 小时 / 每 12 小时 / 每日定时 / 每周定时；
/// - 每日/每周支持自选计划时刻（复用轻刻中文时间面板）与星期；
/// - 支持「仅在 Wi-Fi 下自动上传」（网盘）、「仅在数据有变更时执行」与自动保留份数轮转；
/// - 透明展示下次计划时间、上次定时结果及错误原因。
class ScheduledBackupConfigCard extends StatelessWidget {
  const ScheduledBackupConfigCard({
    super.key,
    required this.title,
    required this.description,
    required this.schedule,
    required this.scheduleHour,
    required this.scheduleMinute,
    required this.scheduleWeekday,
    this.customIntervalMinutes =
        BackupScheduleCalculator.defaultCustomIntervalMinutes,
    required this.onlyWhenChanged,
    required this.retentionCount,
    required this.retentionOptions,
    required this.onScheduleChanged,
    required this.onTimeChanged,
    required this.onWeekdayChanged,
    this.onCustomIntervalChanged,
    required this.onOnlyWhenChanged,
    required this.onRetentionChanged,
    this.showWifiOnly = false,
    this.wifiOnly = true,
    this.onWifiOnlyChanged,
    this.lastAutoBackupAt,
    this.lastAutoAttemptAt,
    this.lastAutoError,
    this.nextScheduledAt,
    this.prerequisiteHint,
    this.timePickerTitle = '选择定时备份时间',
  });

  final String title;
  final String description;
  final AutoBackupSchedule schedule;
  final int scheduleHour;
  final int scheduleMinute;
  final int scheduleWeekday;
  final int customIntervalMinutes;
  final bool onlyWhenChanged;
  final int retentionCount;
  final List<int> retentionOptions;
  final ValueChanged<AutoBackupSchedule> onScheduleChanged;
  final void Function(int hour, int minute) onTimeChanged;
  final ValueChanged<int> onWeekdayChanged;
  final ValueChanged<int>? onCustomIntervalChanged;
  final ValueChanged<bool> onOnlyWhenChanged;
  final ValueChanged<int> onRetentionChanged;
  final bool showWifiOnly;
  final bool wifiOnly;
  final ValueChanged<bool>? onWifiOnlyChanged;
  final DateTime? lastAutoBackupAt;
  final DateTime? lastAutoAttemptAt;
  final String? lastAutoError;
  final DateTime? nextScheduledAt;
  final String? prerequisiteHint;
  final String timePickerTitle;

  static const List<int> _customIntervalPresets = <int>[
    15,
    30,
    60,
    120,
    180,
    48 * 60,
    72 * 60,
  ];

  Future<void> _pickClockTime(BuildContext context) async {
    final picked = await showAppTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: scheduleHour, minute: scheduleMinute),
      title: timePickerTitle,
    );
    if (picked != null) {
      onTimeChanged(picked.hour, picked.minute);
    }
  }

  Future<void> _pickCustomInterval(BuildContext context) async {
    final callback = onCustomIntervalChanged;
    if (callback == null) return;
    final picked = await _showCustomBackupIntervalPanel(
      context: context,
      initialMinutes: customIntervalMinutes,
    );
    if (picked != null) {
      callback(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final secondaryColor = dark
        ? scheme.onSurfaceVariant
        : AppColors.textSecondary;
    final isEnabled = schedule != AutoBackupSchedule.off;
    final clockText = BackupScheduleCalculator.formatClock(
      scheduleHour,
      scheduleMinute,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                title,
                style: AppTextStyles.todoBody.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (isEnabled)
              DataPillBadge(
                text: BackupScheduleCalculator.formatShortBadge(
                  schedule: schedule,
                  hour: scheduleHour,
                  minute: scheduleMinute,
                  weekday: scheduleWeekday,
                  customIntervalMinutes: customIntervalMinutes,
                ),
                accent: true,
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          description,
          style: AppTextStyles.metaText.copyWith(
            fontSize: 12,
            height: 1.4,
            color: secondaryColor,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final option in AutoBackupSchedule.values)
              _ScheduleOptionChip(
                label: option.label,
                selected: schedule == option,
                minHeight: math.max(38.0, target - 8),
                onTap: () => onScheduleChanged(option),
              ),
          ],
        ),
        if (isEnabled) ...<Widget>[
          if (schedule.usesCustomInterval &&
              onCustomIntervalChanged != null) ...<Widget>[
            const SizedBox(height: 12),
            InkWell(
              key: const Key('customBackupIntervalRow'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => unawaited(_pickCustomInterval(context)),
              child: Container(
                constraints: BoxConstraints(minHeight: target),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: dark
                      ? scheme.surfaceContainerHigh
                      : AppColors.listCanvas,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: dark
                        ? scheme.outlineVariant.withValues(alpha: 0.45)
                        : AppColors.divider.withValues(alpha: 0.8),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.timer_outlined,
                      size: 18,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            '自定义备份间隔',
                            style: AppTextStyles.todoBody.copyWith(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            '支持 15 分钟 ～ 30 天自由设置（点击输入任意数值）',
                            style: AppTextStyles.metaText.copyWith(
                              fontSize: 11.5,
                              color: secondaryColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    DataPillBadge(
                      text:
                          '每 ${BackupScheduleCalculator.formatCustomInterval(customIntervalMinutes)}',
                      accent: true,
                    ),
                    const SizedBox(width: 4),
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
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final preset in _customIntervalPresets)
                  _ScheduleOptionChip(
                    label:
                        '每 ${BackupScheduleCalculator.formatCustomInterval(preset)}',
                    selected: customIntervalMinutes == preset,
                    minHeight: math.max(34.0, target - 12),
                    horizontalPadding: 10,
                    onTap: () => onCustomIntervalChanged!(preset),
                  ),
              ],
            ),
          ],
          if (schedule.usesWeekday) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              '每周执行日',
              style: AppTextStyles.todoBody.copyWith(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (int dow = 1; dow <= 7; dow++)
                  _ScheduleOptionChip(
                    label: BackupScheduleCalculator.weekdayLabel(dow),
                    selected: scheduleWeekday == dow,
                    minHeight: math.max(36.0, target - 10),
                    horizontalPadding: 11,
                    onTap: () => onWeekdayChanged(dow),
                  ),
              ],
            ),
          ],
          if (schedule.usesClockTime) ...<Widget>[
            const SizedBox(height: 12),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => unawaited(_pickClockTime(context)),
              child: Container(
                constraints: BoxConstraints(minHeight: target),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: dark
                      ? scheme.surfaceContainerHigh
                      : AppColors.listCanvas,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: dark
                        ? scheme.outlineVariant.withValues(alpha: 0.45)
                        : AppColors.divider.withValues(alpha: 0.8),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.schedule_rounded,
                      size: 18,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            '计划备份时刻',
                            style: AppTextStyles.todoBody.copyWith(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            '系统会在该时刻附近自动唤醒（省电对齐）',
                            style: AppTextStyles.metaText.copyWith(
                              fontSize: 11.5,
                              color: secondaryColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    DataPillBadge(text: clockText, accent: true),
                    const SizedBox(width: 4),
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
          ],
          const SizedBox(height: 10),
          if (showWifiOnly && onWifiOnlyChanged != null)
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(
                '仅在 Wi-Fi 下自动上传',
                style: AppTextStyles.todoBody.copyWith(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                '走系统网络约束，移动数据下自动推迟至连上 Wi-Fi 后上传',
                style: AppTextStyles.metaText.copyWith(
                  fontSize: 12,
                  color: secondaryColor,
                ),
              ),
              value: wifiOnly,
              onChanged: onWifiOnlyChanged,
            ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: Text(
              '仅在数据有变更时备份',
              style: AppTextStyles.todoBody.copyWith(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              '含桌面小组件与悬浮窗写入；关闭则每次到点均留存一份快照',
              style: AppTextStyles.metaText.copyWith(
                fontSize: 12,
                color: secondaryColor,
              ),
            ),
            value: onlyWhenChanged,
            onChanged: onOnlyWhenChanged,
          ),
          const SizedBox(height: 8),
          Text(
            '自动快照保留份数',
            style: AppTextStyles.todoBody.copyWith(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '超出份数时自动清理最旧的定时快照，绝不删除手动创建的备份。',
            style: AppTextStyles.metaText.copyWith(
              fontSize: 11.5,
              color: secondaryColor,
            ),
          ),
          const SizedBox(height: 8),
          AppSegmentedControl<int>(
            options: retentionOptions
                .map((n) => AppSegmentOption('$n 份', n))
                .toList(growable: false),
            selected: retentionOptions.contains(retentionCount)
                ? retentionCount
                : retentionOptions.first,
            onChanged: onRetentionChanged,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: dark
                  ? scheme.surfaceContainerHigh.withValues(alpha: 0.72)
                  : AppColors.listCanvas,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (prerequisiteHint != null) ...<Widget>[
                  Text(
                    prerequisiteHint!,
                    style: AppTextStyles.metaText.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: scheme.primary,
                    ),
                  ),
                ] else ...<Widget>[
                  Text(
                    '下次计划：${BackupScheduleCalculator.formatNextRunLabel(nextScheduledAt)}',
                    style: AppTextStyles.metaText.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: dark ? scheme.onSurface : AppColors.textPrimary,
                    ),
                  ),
                ],
                const SizedBox(height: 3),
                Text(
                  lastAutoBackupAt != null
                      ? '上次定时成功：${formatBackupDateTime(lastAutoBackupAt!)}'
                      : '尚无定时备份记录（系统将在计划时间自动执行）',
                  style: AppTextStyles.metaText.copyWith(
                    fontSize: 11.5,
                    color: secondaryColor,
                  ),
                ),
                if (lastAutoError != null &&
                    lastAutoError!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 5),
                  Text(
                    '上次异常${lastAutoAttemptAt != null ? "（${formatBackupDateTime(lastAutoAttemptAt!)}）" : ""}：$lastAutoError',
                    style: AppTextStyles.metaText.copyWith(
                      fontSize: 11.5,
                      height: 1.38,
                      color: scheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _ScheduleOptionChip extends StatelessWidget {
  const _ScheduleOptionChip({
    required this.label,
    required this.selected,
    required this.minHeight,
    required this.onTap,
    this.horizontalPadding = 13,
  });

  final String label;
  final bool selected;
  final double minHeight;
  final double horizontalPadding;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final bg = selected
        ? scheme.primary.withValues(alpha: dark ? 0.24 : 0.14)
        : (dark ? scheme.surfaceContainerHigh : AppColors.listCanvas);
    final borderColor = selected
        ? scheme.primary
        : (dark
              ? scheme.outlineVariant.withValues(alpha: 0.45)
              : AppColors.divider.withValues(alpha: 0.85));
    final fg = selected
        ? scheme.primary
        : (dark ? scheme.onSurface : AppColors.textPrimary);

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: borderColor, width: selected ? 1.4 : 1.0),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: horizontalPadding,
              vertical: 6,
            ),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: AppTextStyles.metaText.copyWith(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _CustomIntervalUnit {
  minutes('分钟', 1, 15, 720),
  hours('小时', 60, 1, 168),
  days('天', 24 * 60, 1, 30);

  const _CustomIntervalUnit(
    this.label,
    this.minutesPerUnit,
    this.minValue,
    this.maxValue,
  );

  final String label;
  final int minutesPerUnit;
  final int minValue;
  final int maxValue;
}

Future<int?> _showCustomBackupIntervalPanel({
  required BuildContext context,
  required int initialMinutes,
}) async {
  final safeInitial = BackupScheduleCalculator.clampCustomMinutes(
    initialMinutes,
  );
  _CustomIntervalUnit unit;
  int value;
  if (safeInitial % (24 * 60) == 0) {
    unit = _CustomIntervalUnit.days;
    value = (safeInitial ~/ (24 * 60)).clamp(1, 30);
  } else if (safeInitial % 60 == 0 && safeInitial ~/ 60 <= 168) {
    unit = _CustomIntervalUnit.hours;
    value = (safeInitial ~/ 60).clamp(1, 168);
  } else {
    unit = _CustomIntervalUnit.minutes;
    value = safeInitial.clamp(15, 720);
  }

  final ctrl = TextEditingController(text: '$value');
  String? errorText;
  try {
    return await showAppFloatingPanel<int>(
      context: context,
      barrierLabel: '关闭自定义定时备份间隔面板',
      maxWidth: 380,
      builder: (sheetContext) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final target = UiScale.minTouchTargetOf(ctx);
          final scheme = Theme.of(ctx).colorScheme;
          final dark = ctx.isDark;

          void applyAndSubmit() {
            final parsed = int.tryParse(ctrl.text.trim());
            if (parsed == null || parsed <= 0) {
              setModalState(() => errorText = '请输入正整数');
              return;
            }
            if (parsed < unit.minValue || parsed > unit.maxValue) {
              setModalState(
                () => errorText =
                    '${unit.label}范围需在 ${unit.minValue} ~ ${unit.maxValue} 之间',
              );
              return;
            }
            final totalMinutes = BackupScheduleCalculator.clampCustomMinutes(
              parsed * unit.minutesPerUnit,
            );
            Navigator.of(sheetContext).pop(totalMinutes);
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppFloatingPanelHeader(
                icon: Icons.timer_outlined,
                title: '自定义定时备份间隔',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    AppSegmentedControl<_CustomIntervalUnit>(
                      options: const <AppSegmentOption<_CustomIntervalUnit>>[
                        AppSegmentOption('分钟', _CustomIntervalUnit.minutes),
                        AppSegmentOption('小时', _CustomIntervalUnit.hours),
                        AppSegmentOption('天', _CustomIntervalUnit.days),
                      ],
                      selected: unit,
                      onChanged: (nextUnit) {
                        setModalState(() {
                          unit = nextUnit;
                          final cur = int.tryParse(ctrl.text.trim());
                          final clamped = (cur ?? nextUnit.minValue).clamp(
                            nextUnit.minValue,
                            nextUnit.maxValue,
                          );
                          ctrl.text = '$clamped';
                          ctrl.selection = TextSelection.collapsed(
                            offset: ctrl.text.length,
                          );
                          errorText = null;
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('customBackupIntervalInput'),
                      controller: ctrl,
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      inputFormatters: <TextInputFormatter>[
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      decoration: InputDecoration(
                        labelText: '间隔数值（${unit.minValue} ~ ${unit.maxValue}）',
                        suffixText: unit.label,
                        errorText: errorText,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onChanged: (_) {
                        if (errorText != null) {
                          setModalState(() => errorText = null);
                        }
                      },
                      onSubmitted: (_) => applyAndSubmit(),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '受 Android 系统省电机制限制，后台周期最短支持 15 分钟。',
                      style: AppTextStyles.metaText.copyWith(
                        fontSize: 11.5,
                        color: dark
                            ? scheme.onSurfaceVariant
                            : AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: Size(target, target),
                          ),
                          onPressed: () => Navigator.of(sheetContext).pop(),
                          child: const Text('取消'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          key: const Key('customBackupIntervalSaveBtn'),
                          style: FilledButton.styleFrom(
                            minimumSize: Size(target, target),
                          ),
                          onPressed: applyAndSubmit,
                          child: const Text('确定'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  } finally {
    ctrl.dispose();
  }
}
