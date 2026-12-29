import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/backup/backup_models.dart';
import '../../../data/backup/exchange_codec.dart';
import '../../../providers/backup_provider.dart';
import '../widgets/data_management_widgets.dart';

/// 设置 → 数据管理 → 其他导入导出（标准日历 `.ics`、开放 JSON v2 与第三方插件市场扩展格式区）。
class OtherExchangePage extends ConsumerStatefulWidget {
  const OtherExchangePage({super.key});

  static const String routeName = '/data/other-exchange';

  @override
  ConsumerState<OtherExchangePage> createState() => _OtherExchangePageState();
}

class _OtherExchangePageState extends ConsumerState<OtherExchangePage> {
  static const int _maxPreviewChars = 12000;
  bool _busy = false;

  Future<void> _exportWithCodec(ExchangeCodec codec) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final controller = ref.read(backupControllerProvider);
      final output = await controller.exportWithCodec(codec);
      if (!mounted) return;
      final target = UiScale.minTouchTargetOf(context);
      final previewRaw = output.textPreview;
      final isTruncated =
          previewRaw != null && previewRaw.length > _maxPreviewChars;
      final displayPreview = previewRaw == null
          ? null
          : (isTruncated
                ? '${previewRaw.substring(0, _maxPreviewChars)}\n\n…（预览省略剩余 ${previewRaw.length - _maxPreviewChars} 字符）'
                : previewRaw);

      await showAppFloatingPanel<void>(
        context: context,
        barrierLabel: '导出 ${codec.displayName}',
        maxWidth: 400,
        builder: (sheetContext) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AppFloatingPanelHeader(
              icon: Icons.file_download_outlined,
              title: '导出 ${codec.displayName}',
              trailing: DataPillBadge(
                text: '${output.itemCount} 项 · ${formatByteSize(output.bytes.length)}',
                accent: true,
              ),
              onClose: () => Navigator.of(sheetContext).pop(),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (displayPreview != null) ...<Widget>[
                      AppFloatingPanelCard(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 210),
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(AppConstants.md),
                            child: SelectableText(
                              displayPreview,
                              style: Theme.of(sheetContext).textTheme.bodySmall
                                  ?.copyWith(fontFamily: 'monospace'),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: Size.fromHeight(target),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () async {
                        final saved = await controller.exportBytesToUserFile(
                          bytes: output.bytes,
                          fileName: output.suggestedFileName,
                          mimeType: output.mimeType,
                        );
                        if (!sheetContext.mounted) return;
                        Navigator.of(sheetContext).pop();
                        if (!mounted) return;
                        if (saved.locationLabel.isNotEmpty) {
                          showDataSnackBar(
                            context,
                            '已导出至：${saved.locationLabel}',
                          );
                        }
                      },
                      icon: const Icon(Icons.save_alt_rounded, size: 18),
                      label: Text('保存为 ${output.suggestedFileName}'),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: Size.fromHeight(target),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: () async {
                              final ok = await controller.shareBytes(
                                bytes: output.bytes,
                                fileName: output.suggestedFileName,
                                mimeType: output.mimeType,
                              );
                              if (!sheetContext.mounted) return;
                              Navigator.of(sheetContext).pop();
                              if (!mounted) return;
                              if (!ok) {
                                showDataSnackBar(context, '当前平台不支持系统分享，请点击「保存」');
                              }
                            },
                            icon: const Icon(Icons.share_outlined, size: 17),
                            label: const Text('系统分享'),
                          ),
                        ),
                        if (previewRaw != null) ...<Widget>[
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: Size.fromHeight(target),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: previewRaw),
                                );
                                if (!sheetContext.mounted) return;
                                Navigator.of(sheetContext).pop();
                                if (!mounted) return;
                                showDataSnackBar(context, '已复制全文到剪贴板');
                              },
                              icon: const Icon(Icons.copy_rounded, size: 17),
                              label: const Text('复制文本'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) showDataSnackBar(context, '导出失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importWithCodec(ExchangeCodec codec) async {
    if (_busy) return;
    final choice = await _chooseImportSource(codec);
    if (choice == null || !mounted) return;

    Uint8List? bytes;
    if (choice == 'paste') {
      final pasted = await _promptPasteText(codec);
      if (pasted == null || pasted.trim().isEmpty) return;
      bytes = Uint8List.fromList(utf8.encode(pasted));
    } else {
      final controller = ref.read(backupControllerProvider);
      final picked = await controller.bridge.openDocument(
        mimeTypes: codec.mimeTypes,
      );
      if (picked.supported) {
        final doc = picked.picked;
        if (doc == null) return;
        final tmp = File(doc.tempPath);
        try {
          bytes = await tmp.readAsBytes();
        } finally {
          if (tmp.existsSync()) {
            try {
              await tmp.delete();
            } catch (_) {}
          }
        }
      } else {
        if (!mounted) return;
        bytes = await showManualFilePathPickPanel(
          context,
          title: '选择 ${codec.displayName} 文件',
          hint: '支持 ${codec.fileExtensions.join(' / ')}',
        );
      }
    }

    if (bytes == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final controller = ref.read(backupControllerProvider);
      final preview = await controller.previewExchangeImport(
        codec: codec,
        bytes: bytes,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      final confirmed = await _confirmExchangeImport(preview);
      if (confirmed == null || !mounted) return;

      setState(() => _busy = true);
      final result = await controller.applyExchangeImport(
        preview.draft,
        mode: confirmed.mode,
        applyImportedSettings: confirmed.applySettings,
      );
      if (!mounted) return;
      showDataSnackBar(
        context,
        '导入完成：新增/写入日程 ${result.importedEvents} 条（跳过冲突 ${result.skippedEvents} 条）'
        '${result.importedTodos > 0 ? '，文件栏待办 ${result.importedTodos} 条' : ''}',
      );
    } catch (e) {
      if (mounted) showDataSnackBar(context, '解析或导入失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _chooseImportSource(ExchangeCodec codec) {
    final target = UiScale.minTouchTargetOf(context);
    return showAppFloatingPanel<String>(
      context: context,
      barrierLabel: '选择导入来源',
      maxWidth: 360,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AppFloatingPanelHeader(
            icon: Icons.file_upload_outlined,
            title: '导入 ${codec.displayName}',
            onClose: () => Navigator.of(sheetContext).pop(),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: Size.fromHeight(target),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () => Navigator.of(sheetContext).pop('file'),
                  icon: const Icon(Icons.folder_open_rounded, size: 19),
                  label: Text(
                    '从文件选择 (${codec.fileExtensions.join(' / ')})',
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size.fromHeight(target),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () => Navigator.of(sheetContext).pop('paste'),
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                  label: const Text('直接粘贴文本内容'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<String?> _promptPasteText(ExchangeCodec codec) async {
    final ctrl = TextEditingController();
    try {
      return await showAppFloatingPanel<String>(
        context: context,
        barrierLabel: '粘贴文本内容',
        maxWidth: 400,
        builder: (sheetContext) {
          final target = UiScale.minTouchTargetOf(sheetContext);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppFloatingPanelHeader(
                icon: Icons.content_paste_rounded,
                title: '粘贴 ${codec.displayName} 内容',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TextField(
                      controller: ctrl,
                      maxLines: 8,
                      autofocus: true,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                      ),
                      decoration: InputDecoration(
                        hintText: codec.codecId == 'builtin.icalendar'
                            ? '粘贴以 BEGIN:VCALENDAR 开头的内容…'
                            : '粘贴轻刻导出的 JSON v1 / v2 内容…',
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
                          onPressed: () =>
                              Navigator.of(sheetContext).pop(ctrl.text),
                          child: const Text('解析并预览'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      );
    } finally {
      ctrl.dispose();
    }
  }

  Future<({RestoreMode mode, bool applySettings})?> _confirmExchangeImport(
    ExchangeImportPreview preview,
  ) {
    var mode = RestoreMode.merge;
    var applySettings = false;
    final hasSettings = preview.draft.importedSettings != null;

    return showAppFloatingPanel<({RestoreMode mode, bool applySettings})>(
      context: context,
      barrierLabel: '确认外部格式导入',
      maxWidth: 400,
      builder: (sheetContext) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final target = UiScale.minTouchTargetOf(ctx);
          final theme = Theme.of(ctx);
          final scheme = theme.colorScheme;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppFloatingPanelHeader(
                icon: Icons.preview_outlined,
                title: '导入预览 · ${preview.codecName}',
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
                            Text(
                              '解析到日程 ${preview.draft.events.length} 条（预计新增 ${preview.newEventCount} 条，ID 冲突 ${preview.conflictingEventCount} 条）',
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (preview.draft.shelfTodos.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 4),
                              Text(
                                '文件栏：${preview.draft.shelfFolders.length} 个文件夹 / ${preview.draft.shelfTodos.length} 条待办（新增 ${preview.newShelfTodoCount} 条）',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                            if (preview.draft.warnings.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 6),
                              Text(
                                preview.draft.warnings.take(4).join('\n'),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.error,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      AppSegmentedControl<RestoreMode>(
                        options: const <AppSegmentOption<RestoreMode>>[
                          AppSegmentOption('合并导入', RestoreMode.merge),
                          AppSegmentOption('覆盖日程', RestoreMode.replace),
                        ],
                        selected: mode,
                        onChanged: (next) => setModalState(() => mode = next),
                      ),
                      if (hasSettings) ...<Widget>[
                        const SizedBox(height: 6),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: applySettings,
                          onChanged: (v) =>
                              setModalState(() => applySettings = v == true),
                          title: const Text(
                            '同时覆盖本机应用设置（15 项）',
                            style: TextStyle(fontSize: 13.5),
                          ),
                        ),
                      ],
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
                              backgroundColor: mode == RestoreMode.replace
                                  ? scheme.error
                                  : null,
                            ),
                            onPressed: () => Navigator.of(sheetContext).pop((
                              mode: mode,
                              applySettings: applySettings,
                            )),
                            child: const Text('开始导入'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCodecCard(ExchangeCodec codec) {
    final target = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              AppRowIconBadge(
                icon: codec.codecId == 'builtin.icalendar'
                    ? Icons.calendar_month_outlined
                    : codec.codecId == 'builtin.open_json_v2'
                    ? Icons.data_object_rounded
                    : Icons.extension_outlined,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      codec.displayName,
                      style: AppTextStyles.todoBody.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      codec.subtitle,
                      style: AppTextStyles.metaText.copyWith(
                        fontSize: 12,
                        color: dark
                            ? scheme.onSurfaceVariant
                            : AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              DataPillBadge(text: codec.fileExtensions.join(' ')),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              if (codec.capability.canExport)
                Expanded(
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      minimumSize: Size.fromHeight(target),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: _busy
                        ? null
                        : () => unawaited(_exportWithCodec(codec)),
                    icon: const Icon(Icons.file_download_outlined, size: 18),
                    label: const Text('导出'),
                  ),
                ),
              if (codec.capability.canExport && codec.capability.canImport)
                const SizedBox(width: 10),
              if (codec.capability.canImport)
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size.fromHeight(target),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: _busy
                        ? null
                        : () => unawaited(_importWithCodec(codec)),
                    icon: const Icon(Icons.file_upload_outlined, size: 18),
                    label: const Text('导入'),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final registry = ref.watch(exchangeCodecRegistryProvider);
    final builtins = registry.builtinCodecs;
    final plugins = registry.pluginCodecs;
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;

    return DataManagementScaffold(
      title: '其他导入导出',
      children: <Widget>[
        const AppSectionHeader('内置开放格式'),
        AppSoftCard(
          child: Column(
            children: <Widget>[
              for (int i = 0; i < builtins.length; i++) ...<Widget>[
                if (i > 0) const AppSoftDivider(indent: 16, endIndent: 16),
                _buildCodecCard(builtins[i]),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        AppSectionHeader('插件市场扩展格式（${plugins.length}）'),
        AppSoftCard(
          child: plugins.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const AppRowIconBadge(
                        icon: Icons.extension_outlined,
                        neutral: true,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '尚未安装第三方格式扩展插件。\n未来通过插件市场安装的 Markdown / Obsidian / CSV / 第三方日历迁移插件（实现 ExchangeCodec 契约）将自动挂载于此，支持即装即用。',
                          style: AppTextStyles.metaText.copyWith(
                            fontSize: 12.5,
                            height: 1.5,
                            color: dark
                                ? scheme.onSurfaceVariant
                                : AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: <Widget>[
                    for (int i = 0; i < plugins.length; i++) ...<Widget>[
                      if (i > 0) const AppSoftDivider(indent: 16, endIndent: 16),
                      _buildCodecCard(plugins[i]),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}
