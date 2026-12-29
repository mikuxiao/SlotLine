import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/backup/backup_crypto.dart';
import '../../../data/backup/backup_models.dart';
import '../../../providers/backup_provider.dart';
import '../widgets/data_management_widgets.dart';

/// 设置 → 数据管理 → 本地备份（应用私有轮转 / Android SAF 外部目录授权 + 历史管理）。
class LocalBackupPage extends ConsumerStatefulWidget {
  const LocalBackupPage({super.key});

  static const String routeName = '/data/local-backup';

  @override
  ConsumerState<LocalBackupPage> createState() => _LocalBackupPageState();
}

class _LocalBackupPageState extends ConsumerState<LocalBackupPage> {
  static const List<int> _retentionOptions = <int>[3, 7, 15, 30];

  List<BackupSnapshotEntry> _snapshots = const <BackupSnapshotEntry>[];
  bool _loadingList = true;
  bool _busy = false;
  String? _listError;

  @override
  void initState() {
    super.initState();
    unawaited(_reloadSnapshots());
  }

  Future<void> _reloadSnapshots() async {
    setState(() {
      _loadingList = true;
      _listError = null;
    });
    try {
      final list = await ref
          .read(backupControllerProvider)
          .listLocalSnapshots();
      if (!mounted) return;
      setState(() {
        _snapshots = list;
        _loadingList = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _listError = '$e';
        _loadingList = false;
      });
    }
  }

  Future<void> _pickSafFolder() async {
    if (_busy) return;
    final controller = ref.read(backupControllerProvider);
    final res = await controller.bridge.pickSafTree();
    if (!mounted) return;
    if (!res.supported) {
      showDataSnackBar(context, '仅 Android 支持 SAF 外部文件夹授权；桌面端默认使用应用私有目录');
      return;
    }
    final grant = res.grant;
    if (grant == null) return;
    await ref
        .read(localBackupSettingsProvider.notifier)
        .update(
          (s) => s.copyWith(
            storageMode: LocalBackupStorageMode.safTree,
            safTreeUri: grant.treeUri,
            safDisplayName: grant.displayName,
          ),
        );
    if (!mounted) return;
    showDataSnackBar(context, '已授权外部目录：${grant.displayName}');
    await _reloadSnapshots();
  }

  Future<void> _toggleLocalEncrypt(bool next) async {
    final controller = ref.read(backupControllerProvider);
    if (!next) {
      await ref
          .read(localBackupSettingsProvider.notifier)
          .update((s) => s.copyWith(encryptLocal: false));
      return;
    }
    final existing = await controller.bridge.secureRead(
      BackupSecretKeys.localEncryptPassphrase,
    );
    if (existing != null && existing.isNotEmpty) {
      await ref
          .read(localBackupSettingsProvider.notifier)
          .update((s) => s.copyWith(encryptLocal: true));
      return;
    }
    if (!mounted) return;
    final setPass = await _promptSetLocalPassphrase();
    if (setPass == null || setPass.isEmpty) return;
    await controller.bridge.secureWrite(
      BackupSecretKeys.localEncryptPassphrase,
      setPass,
    );
    await ref
        .read(localBackupSettingsProvider.notifier)
        .update((s) => s.copyWith(encryptLocal: true));
    if (mounted) {
      showDataSnackBar(context, '本地加密密码已存入本机安全密钥库，日常轮转免重复输入');
    }
  }

  Future<String?> _promptSetLocalPassphrase() async {
    final ctrl = TextEditingController();
    String? error;
    try {
      return await showAppFloatingPanel<String>(
        context: context,
        barrierLabel: '设置本地备份密码',
        maxWidth: 384,
        builder: (sheetContext) => StatefulBuilder(
          builder: (ctx, setModalState) {
            final target = UiScale.minTouchTargetOf(ctx);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppFloatingPanelHeader(
                  icon: Icons.lock_outline_rounded,
                  title: '设置本地备份加密密码',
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
                          labelText: '本地加密密码或恢复码',
                          errorText: error,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: Size(target, target),
                        ),
                        onPressed: () {
                          final key = BackupCrypto.generateRecoveryKey();
                          ctrl.text = key;
                          unawaited(
                            Clipboard.setData(ClipboardData(text: key)),
                          );
                          showDataSnackBar(context, '已生成恢复码并复制');
                        },
                        icon: const Icon(Icons.key_rounded, size: 17),
                        label: const Text('生成 24 位恢复码并复制'),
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
                            onPressed: () {
                              final v = ctrl.text.trim();
                              if (v.length < 4) {
                                setModalState(() => error = '密码至少 4 位字符');
                                return;
                              }
                              Navigator.of(sheetContext).pop(v);
                            },
                            child: const Text('保存并启用'),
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

  Future<void> _backupNow() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final entry = await ref
          .read(backupControllerProvider)
          .createLocalBackupNow(isAuto: false);
      if (!mounted) return;
      showDataSnackBar(
        context,
        '本地备份已创建（${formatByteSize(entry.sizeBytes)}）',
      );
      await _reloadSnapshots();
    } catch (e) {
      if (mounted) showDataSnackBar(context, '本地备份失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreSnapshot(BackupSnapshotEntry entry) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final controller = ref.read(backupControllerProvider);
      final bytes = await controller.readLocalSnapshotBytes(entry);
      final cachedPass = entry.isEncrypted
          ? await controller.bridge.secureRead(
              BackupSecretKeys.localEncryptPassphrase,
            )
          : null;
      if (!mounted) return;
      setState(() => _busy = false);
      await runInteractiveBackupRestoreFlow(
        context: context,
        controller: controller,
        bytes: bytes,
        prefilledPassphrase: cachedPass,
      );
    } catch (e) {
      if (mounted) showDataSnackBar(context, '读取快照失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareSnapshot(BackupSnapshotEntry entry) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final controller = ref.read(backupControllerProvider);
      final bytes = await controller.readLocalSnapshotBytes(entry);
      final shared = await controller.shareBytes(
        bytes: bytes,
        fileName: entry.name,
        mimeType: entry.isEncrypted
            ? 'application/octet-stream'
            : 'application/zip',
      );
      if (!mounted) return;
      if (!shared) {
        final saved = await controller.exportBytesToUserFile(
          bytes: bytes,
          fileName: entry.name,
          mimeType: entry.isEncrypted
              ? 'application/octet-stream'
              : 'application/zip',
        );
        if (mounted && saved.locationLabel.isNotEmpty) {
          showDataSnackBar(context, '已导出至：${saved.locationLabel}');
        }
      }
    } catch (e) {
      if (mounted) showDataSnackBar(context, '分享失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteSnapshot(BackupSnapshotEntry entry) async {
    final target = UiScale.minTouchTargetOf(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除本地备份'),
        content: Text('确定删除「${entry.name}」吗？删除后无法恢复。'),
        actions: <Widget>[
          TextButton(
            style: TextButton.styleFrom(minimumSize: Size(target, target)),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: Size(target, target),
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await ref.read(backupControllerProvider).deleteLocalSnapshot(entry);
    if (mounted) {
      showDataSnackBar(context, '已删除备份快照');
      await _reloadSnapshots();
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final settings = ref.watch(localBackupSettingsProvider);
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;

    return DataManagementScaffold(
      title: '本地备份',
      actions: <Widget>[
        IconButton(
          tooltip: '刷新快照列表',
          constraints: BoxConstraints(minWidth: target, minHeight: target),
          onPressed: _loadingList ? null : () => unawaited(_reloadSnapshots()),
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
      children: <Widget>[
        AppSoftCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              FilledButton.icon(
                key: const Key('localBackupNowButton'),
                style: FilledButton.styleFrom(
                  minimumSize: Size.fromHeight(target),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: _busy ? null : () => unawaited(_backupNow()),
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.backup_outlined, size: 19),
                label: const Text('立即创建本地备份'),
              ),
              const SizedBox(height: 8),
              Text(
                settings.autoSchedule != AutoBackupSchedule.off
                    ? '定时计划：${settings.scheduleBadgeLabel} · 下次 ${BackupScheduleCalculator.formatNextRunLabel(settings.nextScheduledAt())}'
                    : (settings.lastAutoBackupAt != null
                          ? '最近定时备份：${formatBackupDateTime(settings.lastAutoBackupAt!)}'
                          : '零存储权限，备份包含全部日程、文件栏、设置与持久化图片附件。'),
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
        const SizedBox(height: 18),
        const AppSectionHeader('存储位置与定时自动备份'),
        AppSoftCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                '备份存储位置',
                style: AppTextStyles.todoBody.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              AppSegmentedControl<LocalBackupStorageMode>(
                options: const <AppSegmentOption<LocalBackupStorageMode>>[
                  AppSegmentOption('应用私有目录', LocalBackupStorageMode.privateDir),
                  AppSegmentOption('外部目录 (SAF)', LocalBackupStorageMode.safTree),
                ],
                selected: settings.storageMode,
                onChanged: (mode) async {
                  if (mode == LocalBackupStorageMode.safTree &&
                      !settings.hasSafFolder) {
                    await _pickSafFolder();
                    return;
                  }
                  await ref
                      .read(localBackupSettingsProvider.notifier)
                      .update((s) => s.copyWith(storageMode: mode));
                  await _reloadSnapshots();
                },
              ),
              if (settings.storageMode ==
                  LocalBackupStorageMode.safTree) ...<Widget>[
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        settings.hasSafFolder
                            ? '当前目录：${settings.safDisplayName ?? "已授权文件夹"}（卸载后仍保留，可搭配 Syncthing / 坚果云同步）'
                            : '尚未授权外部文件夹',
                        style: AppTextStyles.metaText.copyWith(
                          fontSize: 12,
                          color: dark
                              ? scheme.onSurfaceVariant
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size(target, target),
                      ),
                      onPressed: () => unawaited(_pickSafFolder()),
                      child: const Text('更换目录'),
                    ),
                  ],
                ),
              ],
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: AppSoftDivider(),
              ),
              ScheduledBackupConfigCard(
                title: '本地定时备份',
                description:
                    '使用 Android 系统级 WorkManager 定时唤醒 + 切后台过期补跑，零常驻前台服务、重启后自动续期。',
                schedule: settings.autoSchedule,
                scheduleHour: settings.scheduleHour,
                scheduleMinute: settings.scheduleMinute,
                scheduleWeekday: settings.scheduleWeekday,
                customIntervalMinutes: settings.customIntervalMinutes,
                onlyWhenChanged: settings.onlyWhenChanged,
                retentionCount: settings.retentionCount,
                retentionOptions: _retentionOptions,
                lastAutoBackupAt: settings.lastAutoBackupAt,
                lastAutoAttemptAt: settings.lastAutoAttemptAt,
                lastAutoError: settings.lastAutoError,
                nextScheduledAt: settings.nextScheduledAt(),
                timePickerTitle: '本地定时备份时刻',
                onScheduleChanged: (next) => unawaited(
                  ref
                      .read(localBackupSettingsProvider.notifier)
                      .update(
                        (s) => s.copyWith(
                          autoSchedule: next,
                          clearLastAutoError: true,
                        ),
                      ),
                ),
                onTimeChanged: (h, m) => unawaited(
                  ref
                      .read(localBackupSettingsProvider.notifier)
                      .update(
                        (s) => s.copyWith(scheduleHour: h, scheduleMinute: m),
                      ),
                ),
                onWeekdayChanged: (dow) => unawaited(
                  ref
                      .read(localBackupSettingsProvider.notifier)
                      .update((s) => s.copyWith(scheduleWeekday: dow)),
                ),
                onCustomIntervalChanged: (minutes) => unawaited(
                  ref
                      .read(localBackupSettingsProvider.notifier)
                      .update((s) => s.copyWith(customIntervalMinutes: minutes)),
                ),
                onOnlyWhenChanged: (v) => unawaited(
                  ref
                      .read(localBackupSettingsProvider.notifier)
                      .update((s) => s.copyWith(onlyWhenChanged: v)),
                ),
                onRetentionChanged: (next) => unawaited(
                  ref
                      .read(localBackupSettingsProvider.notifier)
                      .update((s) => s.copyWith(retentionCount: next)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        AppSoftCard(
          child: DataManagementSwitchRow(
            icon: Icons.lock_outline_rounded,
            neutralBadge: true,
            title: '本地备份默认加密（.slbak.enc）',
            subtitle: '默认关闭（明文 ZIP 方便本机抢救）；开启后本机密钥存入安全密钥库，自动备份免输密码',
            value: settings.encryptLocal,
            onChanged: (v) => unawaited(_toggleLocalEncrypt(v)),
          ),
        ),
        const SizedBox(height: 18),
        AppSectionHeader('历史快照（${_snapshots.length}）'),
        AppSoftCard(
          child: _loadingList
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              : _listError != null
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    '读取历史快照失败：$_listError',
                    style: TextStyle(color: scheme.error),
                  ),
                )
              : _snapshots.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    '当前目录暂无本地备份快照。点击上方「立即创建本地备份」即可生成第一份完整备份。',
                    style: AppTextStyles.metaText.copyWith(
                      color: dark
                          ? scheme.onSurfaceVariant
                          : AppColors.textSecondary,
                    ),
                  ),
                )
              : Column(
                  children: <Widget>[
                    for (int i = 0; i < _snapshots.length; i++) ...<Widget>[
                      if (i > 0)
                        const AppSoftDivider(indent: 60, endIndent: 16),
                      _SnapshotItemRow(
                        entry: _snapshots[i],
                        onRestore: () =>
                            unawaited(_restoreSnapshot(_snapshots[i])),
                        onShare: () => unawaited(_shareSnapshot(_snapshots[i])),
                        onDelete: () =>
                            unawaited(_deleteSnapshot(_snapshots[i])),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _SnapshotItemRow extends StatelessWidget {
  const _SnapshotItemRow({
    required this.entry,
    required this.onRestore,
    required this.onShare,
    required this.onDelete,
  });

  final BackupSnapshotEntry entry;
  final VoidCallback onRestore;
  final VoidCallback onShare;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final isSafety = entry.name.startsWith('pre-');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          AppRowIconBadge(
            icon: entry.isEncrypted
                ? Icons.enhanced_encryption_outlined
                : Icons.archive_outlined,
            neutral: isSafety,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.todoBody.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: dark ? scheme.onSurface : AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      '${formatBackupDateTime(entry.createdAt)} · ${formatByteSize(entry.sizeBytes)}',
                      style: AppTextStyles.metaText.copyWith(
                        fontSize: 11.5,
                        color: dark
                            ? scheme.onSurfaceVariant
                            : AppColors.textSecondary,
                      ),
                    ),
                    DataPillBadge(
                      text: isSafety
                          ? '安全回滚点'
                          : (entry.isAuto ? '自动' : '手动'),
                      accent: !entry.isAuto && !isSafety,
                    ),
                    if (entry.isEncrypted)
                      const DataPillBadge(text: '加密', accent: true),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '恢复此快照',
            constraints: BoxConstraints(minWidth: target, minHeight: target),
            onPressed: onRestore,
            icon: Icon(Icons.restore_rounded, color: scheme.primary),
          ),
          PopupMenuButton<String>(
            tooltip: '更多操作',
            onSelected: (action) {
              if (action == 'share') onShare();
              if (action == 'delete') onDelete();
            },
            itemBuilder: (_) => const <PopupMenuEntry<String>>[
              PopupMenuItem<String>(value: 'share', child: Text('导出 / 分享')),
              PopupMenuItem<String>(value: 'delete', child: Text('删除')),
            ],
          ),
        ],
      ),
    );
  }
}
