import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/backup/backup_contributor.dart';
import '../../../providers/backup_provider.dart';
import '../widgets/data_management_widgets.dart';

/// 设置 → 数据管理 → 数据维护（存储统计、孤立附件清理、未知插件保留区与安全清空数据）。
class DataMaintenancePage extends ConsumerStatefulWidget {
  const DataMaintenancePage({super.key});

  static const String routeName = '/data/maintenance';

  @override
  ConsumerState<DataMaintenancePage> createState() =>
      _DataMaintenancePageState();
}

class _DataMaintenancePageState extends ConsumerState<DataMaintenancePage> {
  StorageUsageSummary? _usage;
  List<VaultedPluginEntry> _vaulted = const <VaultedPluginEntry>[];
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final controller = ref.read(backupControllerProvider);
      final usage = await controller.measureStorageUsage();
      final vaulted = ref
          .read(unknownExtensionVaultProvider)
          .loadAll()
          .values
          .toList(growable: false);
      if (!mounted) return;
      setState(() {
        _usage = usage;
        _vaulted = vaulted;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _cleanOrphans() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final res = await ref
          .read(backupControllerProvider)
          .cleanOrphanAttachments();
      if (!mounted) return;
      showDataSnackBar(
        context,
        res.deletedCount == 0
            ? '当前没有可清理的孤立附件'
            : '已清理 ${res.deletedCount} 个孤立附件，释放 ${formatByteSize(res.freedBytes)}',
      );
      await _refresh();
    } catch (e) {
      if (mounted) showDataSnackBar(context, '清理失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearAllData() async {
    if (_busy) return;
    final target = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空全部日程与数据'),
        content: const Text(
          '此操作将清空本机全部日程事件、文件栏、节点与模板、扩展属性、暂存条目及持久化图片附件。\n\n'
          '为防误操作，执行前轻刻会自动在应用私有目录生成一份安全回滚快照（可在「本地备份」历史列表中找回）。确定继续吗？',
        ),
        actions: <Widget>[
          TextButton(
            style: TextButton.styleFrom(minimumSize: Size(target, target)),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: Size(target, target),
              backgroundColor: scheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final res = await ref
          .read(backupControllerProvider)
          .clearAllUserData();
      if (!mounted) return;
      showDataSnackBar(
        context,
        '已清空 ${res.deletedEvents} 条日程与 ${res.deletedAttachments} 个附件（已自动留存安全回滚点）',
      );
      await _refresh();
    } catch (e) {
      if (mounted) showDataSnackBar(context, '清空失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final usage = _usage;

    return DataManagementScaffold(
      title: '数据维护',
      actions: <Widget>[
        IconButton(
          tooltip: '重新统计',
          constraints: BoxConstraints(minWidth: target, minHeight: target),
          onPressed: _loading ? null : () => unawaited(_refresh()),
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
      children: <Widget>[
        const AppSectionHeader('本机存储占用'),
        AppSoftCard(
          child: _loading || usage == null
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              : Column(
                  children: <Widget>[
                    DataManagementNavRow(
                      icon: Icons.storage_outlined,
                      title: '日程数据库 (SQLite WAL)',
                      badgeText: formatByteSize(usage.databaseBytes),
                      showChevron: false,
                    ),
                    const AppSoftDivider(indent: 60, endIndent: 16),
                    DataManagementNavRow(
                      icon: Icons.inventory_2_outlined,
                      neutralBadge: true,
                      title: '私有本地备份快照（${usage.localBackupsCount} 份）',
                      badgeText: formatByteSize(usage.localBackupsBytes),
                      showChevron: false,
                    ),
                    const AppSoftDivider(indent: 60, endIndent: 16),
                    DataManagementNavRow(
                      icon: Icons.photo_library_outlined,
                      neutralBadge: true,
                      title: '持久化图片附件（${usage.attachmentsCount} 个）',
                      subtitle: usage.orphanAttachmentsCount > 0
                          ? '检测到 ${usage.orphanAttachmentsCount} 个孤立附件（约 ${formatByteSize(usage.orphanAttachmentsBytes)}）可安全清理'
                          : '全部附件均处于有效引用状态',
                      badgeText: formatByteSize(usage.attachmentsBytes),
                      showChevron: false,
                    ),
                    const AppSoftDivider(indent: 16, endIndent: 16),
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: Size.fromHeight(target),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed:
                            _busy || usage.orphanAttachmentsCount == 0
                            ? null
                            : () => unawaited(_cleanOrphans()),
                        icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                        label: Text(
                          usage.orphanAttachmentsCount > 0
                              ? '一键清理孤立附件（释放 ${formatByteSize(usage.orphanAttachmentsBytes)}）'
                              : '暂无孤立附件需要清理',
                        ),
                      ),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 18),
        AppSectionHeader('未知插件数据保留区（${_vaulted.length}）'),
        AppSoftCard(
          child: _vaulted.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    '当前没有待认领的未安装插件数据。\n当您从历史备份恢复包含尚未安装插件的数据时，原始数据与附件会在此无损保留，待装回插件后自动激活。',
                    style: AppTextStyles.metaText.copyWith(
                      fontSize: 12.5,
                      height: 1.5,
                      color: dark
                          ? scheme.onSurfaceVariant
                          : AppColors.textSecondary,
                    ),
                  ),
                )
              : Column(
                  children: <Widget>[
                    for (int i = 0; i < _vaulted.length; i++) ...<Widget>[
                      if (i > 0)
                        const AppSoftDivider(indent: 60, endIndent: 16),
                      DataManagementNavRow(
                        icon: Icons.extension_off_outlined,
                        title: _vaulted[i].meta.displayName,
                        subtitle:
                            '${_vaulted[i].meta.marketId ?? _vaulted[i].meta.pluginId} · v${_vaulted[i].meta.pluginVersion}',
                        badgeText: _vaulted[i].reason == 'version_too_low'
                            ? '待升级插件'
                            : '待安装插件',
                        showChevron: false,
                      ),
                    ],
                  ],
                ),
        ),
        const SizedBox(height: 18),
        const AppSectionHeader('危险操作'),
        AppSoftCard(
          child: DataManagementNavRow(
            rowKey: const Key('dataMaintenanceClearAll'),
            icon: Icons.delete_forever_outlined,
            badgeColor: scheme.error,
            title: '清空全部数据',
            subtitle: '强确认并在清空前自动生成本地安全回滚快照，防误删丢数',
            onTap: _busy ? null : () => unawaited(_clearAllData()),
          ),
        ),
      ],
    );
  }
}
