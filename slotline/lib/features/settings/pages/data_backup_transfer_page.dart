import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/backup/backup_crypto.dart';
import '../../../providers/backup_provider.dart';
import '../widgets/data_management_widgets.dart';

/// 设置 → 数据管理 → 数据导入导出（完整无损备份包 `.slotline.zip` / `.slbak.enc`）。
class DataBackupTransferPage extends ConsumerStatefulWidget {
  const DataBackupTransferPage({super.key});

  static const String routeName = '/data/transfer';

  @override
  ConsumerState<DataBackupTransferPage> createState() =>
      _DataBackupTransferPageState();
}

class _DataBackupTransferPageState
    extends ConsumerState<DataBackupTransferPage> {
  bool _encryptExport = false;
  bool _busy = false;
  bool _obscurePass = true;
  final TextEditingController _passCtrl = TextEditingController();
  final TextEditingController _hintCtrl = TextEditingController();

  @override
  void dispose() {
    _passCtrl.dispose();
    _hintCtrl.dispose();
    super.dispose();
  }

  Future<void> _exportPackage({required bool share}) async {
    if (_busy) return;
    if (_encryptExport && _passCtrl.text.trim().isEmpty) {
      showDataSnackBar(context, '已开启加密导出，请先输入备份密码或点击生成恢复码', isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final controller = ref.read(backupControllerProvider);
      final pkg = await controller.buildFullBackup(
        encrypt: _encryptExport,
        passphrase: _encryptExport ? _passCtrl.text.trim() : null,
        passwordHint: _hintCtrl.text.trim(),
      );
      final mime = pkg.isEncrypted
          ? 'application/octet-stream'
          : 'application/zip';

      if (share) {
        final shared = await controller.shareBytes(
          bytes: pkg.bytes,
          fileName: pkg.suggestedFileName,
          mimeType: mime,
          subject: '轻刻完整备份包',
        );
        if (!mounted) return;
        if (!shared) {
          final fallback = await controller.exportBytesToUserFile(
            bytes: pkg.bytes,
            fileName: pkg.suggestedFileName,
            mimeType: mime,
          );
          if (!mounted) return;
          showDataSnackBar(
            context,
            '当前平台不支持系统分享，已保存至：${fallback.locationLabel}',
          );
        }
      } else {
        final saved = await controller.exportBytesToUserFile(
          bytes: pkg.bytes,
          fileName: pkg.suggestedFileName,
          mimeType: mime,
        );
        if (!mounted) return;
        if (saved.savedViaSaf && saved.locationLabel.isEmpty) {
          return; // 用户取消另存为
        }
        showDataSnackBar(
          context,
          '完整备份包已导出（${formatByteSize(pkg.bytes.length)}）：${saved.locationLabel}',
        );
      }
    } catch (e) {
      if (mounted) {
        showDataSnackBar(context, '导出失败：$e', isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _inspectCurrentPackage() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final controller = ref.read(backupControllerProvider);
      final pkg = await controller.buildFullBackup(encrypt: false);
      if (!mounted) return;
      final m = pkg.manifest;
      final s = m.summary;
      final target = UiScale.minTouchTargetOf(context);
      await showAppFloatingPanel<void>(
        context: context,
        barrierLabel: '备份清单预览',
        maxWidth: 400,
        builder: (sheetContext) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AppFloatingPanelHeader(
              icon: Icons.fact_check_outlined,
              title: '当前数据全量清单',
              trailing: DataPillBadge(
                text: formatByteSize(pkg.bytes.length),
                accent: true,
              ),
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
                          Text('· 日程事件：${s.eventsCount} 条'),
                          Text(
                            '· 文件栏：${s.shelfFoldersCount} 个文件夹 / ${s.shelfTodosCount} 条待办',
                          ),
                          Text('· 扩展属性与标签记录：${s.metaCount} 条'),
                          Text('· 悬浮暂存面板：${s.stashCount} 条'),
                          Text('· 持久化附件（去重）：${s.attachmentsCount} 个'),
                          Text('· 核心数据节：${m.sections.length} 个（含全部 15 项设置与小组件偏好）'),
                          Text('· 插件数据节（含保留区）：${s.pluginsCount} 个'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: Size(target, target),
                        ),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        child: const Text('知道了'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) showDataSnackBar(context, '生成清单失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFromFile() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final controller = ref.read(backupControllerProvider);
      final picked = await controller.bridge.openDocument();
      Uint8List? bytes;
      if (picked.supported) {
        final doc = picked.picked;
        if (doc == null) return;
        final tmpFile = File(doc.tempPath);
        try {
          bytes = await tmpFile.readAsBytes();
        } finally {
          if (tmpFile.existsSync()) {
            try {
              await tmpFile.delete();
            } catch (_) {}
          }
        }
      } else {
        if (!mounted) return;
        bytes = await showManualFilePathPickPanel(
          context,
          title: '选择完整备份包',
          hint: '例如 F:\\backups\\slotline-backup-20261228.slotline.zip',
        );
      }
      if (bytes == null || !mounted) return;
      setState(() => _busy = false);
      await runInteractiveBackupRestoreFlow(
        context: context,
        controller: controller,
        bytes: bytes,
      );
    } catch (e) {
      if (mounted) showDataSnackBar(context, '读取文件失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;

    return DataManagementScaffold(
      title: '数据导入导出',
      children: <Widget>[
        const AppSectionHeader('导出完整备份包'),
        AppSoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              DataManagementSwitchRow(
                icon: Icons.enhanced_encryption_outlined,
                title: '加密本次导出（.slbak.enc）',
                subtitle: '本地导出默认明文 .slotline.zip；开启后采用 AES-256-GCM 端到端加密',
                value: _encryptExport,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _encryptExport = v),
              ),
              if (_encryptExport) ...<Widget>[
                const AppSoftDivider(indent: 16, endIndent: 16),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      TextField(
                        controller: _passCtrl,
                        obscureText: _obscurePass,
                        decoration: InputDecoration(
                          labelText: '设置加密密码（或生成 24 位恢复码）',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          suffixIcon: IconButton(
                            tooltip: _obscurePass ? '显示密码' : '隐藏密码',
                            onPressed: () =>
                                setState(() => _obscurePass = !_obscurePass),
                            icon: Icon(
                              _obscurePass
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _hintCtrl,
                        decoration: InputDecoration(
                          labelText: '密码提示语（可选，明文保存在包头以便回忆）',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: Size(target, target),
                            ),
                            onPressed: () {
                              final key = BackupCrypto.generateRecoveryKey();
                              setState(() {
                                _passCtrl.text = key;
                                _obscurePass = false;
                              });
                              unawaited(
                                Clipboard.setData(ClipboardData(text: key)),
                              );
                              showDataSnackBar(context, '已生成 24 位恢复码并复制到剪贴板');
                            },
                            icon: const Icon(Icons.key_rounded, size: 17),
                            label: const Text('生成并复制恢复码'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              const AppSoftDivider(indent: 16, endIndent: 16),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    FilledButton.icon(
                      key: const Key('exportFullPackageSave'),
                      style: FilledButton.styleFrom(
                        minimumSize: Size.fromHeight(target),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _busy
                          ? null
                          : () => unawaited(_exportPackage(share: false)),
                      icon: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_alt_rounded, size: 19),
                      label: Text(
                        _encryptExport
                            ? '导出加密备份包 (.slbak.enc)'
                            : '导出完整备份包 (.slotline.zip)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: Size.fromHeight(target),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: _busy
                                ? null
                                : () => unawaited(_exportPackage(share: true)),
                            icon: const Icon(Icons.share_outlined, size: 18),
                            label: const Text('系统分享'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: Size.fromHeight(target),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: _busy
                                ? null
                                : () => unawaited(_inspectCurrentPackage()),
                            icon: const Icon(Icons.list_alt_rounded, size: 18),
                            label: const Text('预览清单'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const AppSectionHeader('从备份包恢复'),
        AppSoftCard(
          child: DataManagementNavRow(
            rowKey: const Key('importFullPackageButton'),
            icon: Icons.unarchive_outlined,
            title: '选择备份文件导入',
            subtitle:
                '支持 .slotline.zip 与加密 .slbak.enc；导入前校验 SHA-256 并预览冲突，支持合并或覆盖',
            subtitleMaxLines: 3,
            onTap: _busy ? null : () => unawaited(_importFromFile()),
          ),
        ),
        const SizedBox(height: 18),
        const AppSectionHeader('完整备份涵盖范围'),
        AppSoftCard(
          padding: const EdgeInsets.all(14),
          child: Text(
            '· 日程事件、完成态/时间戳、显式时刻/时长、时段与行为链触发点、模板库\n'
            '· 文件栏文件夹树、待办与今日挑战、16 项扩展属性/标签/关联与持久化图片附件\n'
            '· 全部 15 项应用设置、视图偏好、桌面小组件偏好与实体扩展槽位\n'
            '· 第三方插件数据（新设备未安装对应插件时无损转入保留区，永不丢数）\n'
            '· 零凭据落盘：网盘密码与加密密钥绝不写入任何备份包',
            style: AppTextStyles.metaText.copyWith(
              fontSize: 12.5,
              height: 1.55,
              color: dark ? scheme.onSurfaceVariant : AppColors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}
