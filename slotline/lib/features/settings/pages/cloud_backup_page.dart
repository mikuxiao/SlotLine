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
import 'network_activity_page.dart';

/// 设置 → 数据管理 → 网盘备份（WebDAV / 插件云盘扩展 + 默认端到端加密 `.slbak.enc` + 三道防忘密码护栏）。
class CloudBackupPage extends ConsumerStatefulWidget {
  const CloudBackupPage({super.key});

  static const String routeName = '/data/cloud-backup';

  @override
  ConsumerState<CloudBackupPage> createState() => _CloudBackupPageState();
}

class _CloudBackupPageState extends ConsumerState<CloudBackupPage> {
  static const List<int> _cloudRetentionOptions = <int>[3, 7, 15, 30];

  late final TextEditingController _urlCtrl;
  late final TextEditingController _pathCtrl;
  late final TextEditingController _userCtrl;
  final TextEditingController _webDavPassCtrl = TextEditingController();

  bool _obscureWebDavPass = true;
  bool _hasEncPassphrase = false;
  bool _busy = false;
  bool _loadingRemote = false;
  String? _remoteError;
  List<BackupSnapshotEntry> _remoteSnapshots = const <BackupSnapshotEntry>[];

  @override
  void initState() {
    super.initState();
    final cfg = ref.read(cloudBackupSettingsProvider);
    _urlCtrl = TextEditingController(text: cfg.serverUrl);
    _pathCtrl = TextEditingController(text: cfg.remotePath);
    _userCtrl = TextEditingController(text: cfg.username);
    unawaited(_loadSecrets());
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _pathCtrl.dispose();
    _userCtrl.dispose();
    _webDavPassCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSecrets() async {
    final controller = ref.read(backupControllerProvider);
    final webDavPass = await controller.readWebDavPassword();
    final hasEnc = await controller.hasCloudEncryptionPassphrase();
    if (!mounted) return;
    setState(() {
      if (webDavPass != null) _webDavPassCtrl.text = webDavPass;
      _hasEncPassphrase = hasEnc;
    });
    if (ref.read(cloudBackupSettingsProvider).isConfigured) {
      unawaited(_refreshRemoteList());
    }
  }

  CloudBackupSettings _collectFormSettings() {
    final current = ref.read(cloudBackupSettingsProvider);
    return current.copyWith(
      serverUrl: _urlCtrl.text.trim(),
      remotePath: _pathCtrl.text.trim().isEmpty
          ? '/SlotLineBackups'
          : _pathCtrl.text.trim(),
      username: _userCtrl.text.trim(),
    );
  }

  Future<void> _saveConfig({bool showFeedback = true}) async {
    final next = _collectFormSettings();
    await ref
        .read(cloudBackupSettingsProvider.notifier)
        .update((_) => next);
    await ref
        .read(backupControllerProvider)
        .saveWebDavPassword(_webDavPassCtrl.text);
    if (mounted && showFeedback) {
      showDataSnackBar(context, '网盘配置已保存（账号密码仅保存在本机安全密钥库）');
    }
  }

  Future<void> _testConnection() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _saveConfig(showFeedback: false);
      final msg = await ref
          .read(backupControllerProvider)
          .testCloudConnection();
      if (!mounted) return;
      showDataSnackBar(context, msg);
      await _refreshRemoteList();
    } catch (e) {
      if (mounted) showDataSnackBar(context, '连接失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshRemoteList() async {
    if (!ref.read(cloudBackupSettingsProvider).isConfigured) return;
    setState(() {
      _loadingRemote = true;
      _remoteError = null;
    });
    try {
      final list = await ref
          .read(backupControllerProvider)
          .listCloudSnapshots();
      if (!mounted) return;
      setState(() {
        _remoteSnapshots = list;
        _loadingRemote = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _remoteError = '$e';
        _loadingRemote = false;
      });
    }
  }

  Future<void> _uploadNow() async {
    if (_busy) return;
    await _saveConfig(showFeedback: false);
    final cfg = ref.read(cloudBackupSettingsProvider);
    if (!cfg.isConfigured) {
      if (mounted) showDataSnackBar(context, '请先填写 WebDAV 服务器地址', isError: true);
      return;
    }
    if (cfg.encryptCloud && !_hasEncPassphrase) {
      final ok = await _openSetEncryptionPasswordPanel();
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final entry = await ref
          .read(backupControllerProvider)
          .uploadCloudBackupNow();
      if (!mounted) return;
      showDataSnackBar(
        context,
        '网盘备份上传成功（${entry.isEncrypted ? "已端到端加密" : "明文 ZIP"}，${formatByteSize(entry.sizeBytes)}）',
      );
      await _refreshRemoteList();
    } catch (e) {
      if (mounted) showDataSnackBar(context, '上传失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreRemote(BackupSnapshotEntry entry) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final controller = ref.read(backupControllerProvider);
      final bytes = await controller.downloadCloudSnapshotBytes(entry);
      final cachedPass = entry.isEncrypted
          ? await controller.readCloudEncryptionPassphrase()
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
      if (mounted) showDataSnackBar(context, '下载远端备份失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteRemote(BackupSnapshotEntry entry) async {
    final target = UiScale.minTouchTargetOf(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除远端快照'),
        content: Text('确定从网盘删除「${entry.name}」吗？'),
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
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await ref.read(backupControllerProvider).deleteCloudSnapshot(entry);
      if (!mounted) return;
      showDataSnackBar(context, '已删除远端备份');
      await _refreshRemoteList();
    } catch (e) {
      if (mounted) showDataSnackBar(context, '删除失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _openSetEncryptionPasswordPanel() async {
    final cfg = ref.read(cloudBackupSettingsProvider);
    final passCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    final hintCtrl = TextEditingController(text: cfg.passwordHint);
    String? error;
    bool obscure = true;
    bool saved = false;

    try {
      await showAppFloatingPanel<void>(
        context: context,
        barrierLabel: '设置网盘端到端加密密码',
        maxWidth: 400,
        builder: (sheetContext) => StatefulBuilder(
          builder: (ctx, setModalState) {
            final target = UiScale.minTouchTargetOf(ctx);
            final scheme = Theme.of(ctx).colorScheme;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppFloatingPanelHeader(
                  icon: Icons.enhanced_encryption_outlined,
                  title: _hasEncPassphrase ? '修改网盘加密密码' : '设置网盘加密密码',
                  onClose: () => Navigator.of(sheetContext).pop(),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Text(
                          _hasEncPassphrase
                              ? '新密码仅作用于后续新上传的加密备份，历史快照仍需使用当时的密码解锁；本机密钥存于硬件密钥库，日常上传免重复输入。'
                              : '端到端加密在本地打包后统一执行（AES-256-GCM），网盘与第三方插件仅接触密文流。换机恢复时需输入此密码，强烈建议复制保存 24 位恢复码。',
                          style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            height: 1.45,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: passCtrl,
                          obscureText: obscure,
                          decoration: InputDecoration(
                            labelText: '备份密码（至少 6 位）或 24 位恢复码',
                            errorText: error,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            suffixIcon: IconButton(
                              onPressed: () =>
                                  setModalState(() => obscure = !obscure),
                              icon: Icon(
                                obscure
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: confirmCtrl,
                          obscureText: obscure,
                          decoration: InputDecoration(
                            labelText: '再次确认密码',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: hintCtrl,
                          decoration: InputDecoration(
                            labelText: '密码提示语（可选，明文保存在包头帮助回忆）',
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
                            setModalState(() {
                              passCtrl.text = key;
                              confirmCtrl.text = key;
                              obscure = false;
                              error = null;
                            });
                            unawaited(
                              Clipboard.setData(ClipboardData(text: key)),
                            );
                            showDataSnackBar(
                              context,
                              '已生成 24 位恢复码并复制到剪贴板，请妥善存入密码管理器',
                            );
                          },
                          icon: const Icon(Icons.key_rounded, size: 17),
                          label: const Text('一键生成并复制 24 位恢复码'),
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
                              style: FilledButton.styleFrom(
                                minimumSize: Size(target, target),
                              ),
                              onPressed: () async {
                                final p1 = passCtrl.text.trim();
                                final p2 = confirmCtrl.text.trim();
                                if (p1.length < 6) {
                                  setModalState(() => error = '密码长度至少 6 位字符');
                                  return;
                                }
                                if (p1 != p2) {
                                  setModalState(() => error = '两次输入的密码不一致');
                                  return;
                                }
                                await ref
                                    .read(backupControllerProvider)
                                    .saveCloudEncryptionPassphrase(
                                      p1,
                                      passwordHint: hintCtrl.text.trim(),
                                    );
                                saved = true;
                                if (!sheetContext.mounted) return;
                                Navigator.of(sheetContext).pop();
                              },
                              child: const Text('保存至安全密钥库'),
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
    } finally {
      passCtrl.dispose();
      confirmCtrl.dispose();
      hintCtrl.dispose();
    }

    if (saved && mounted) {
      setState(() => _hasEncPassphrase = true);
      showDataSnackBar(context, '端到端加密密码已保存至本机硬件密钥库');
    }
    return saved;
  }

  Future<void> _openVerifyPassphrasePanel() async {
    final ctrl = TextEditingController();
    String? feedback;
    bool? matched;
    try {
      await showAppFloatingPanel<void>(
        context: context,
        barrierLabel: '验证备份密码',
        maxWidth: 384,
        builder: (sheetContext) => StatefulBuilder(
          builder: (ctx, setModalState) {
            final target = UiScale.minTouchTargetOf(ctx);
            final scheme = Theme.of(ctx).colorScheme;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                AppFloatingPanelHeader(
                  icon: Icons.verified_outlined,
                  title: '验证备份密码记忆',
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
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText: '输入您记住的网盘加密密码或恢复码',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      if (feedback != null) ...<Widget>[
                        const SizedBox(height: 8),
                        Text(
                          feedback!,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: matched == true
                                ? const Color(0xFF059669)
                                : scheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: <Widget>[
                          TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: Size(target, target),
                            ),
                            onPressed: () => Navigator.of(sheetContext).pop(),
                            child: const Text('关闭'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: Size(target, target),
                            ),
                            onPressed: () async {
                              final ok = await ref
                                  .read(backupControllerProvider)
                                  .verifyCloudPassphrase(ctrl.text);
                              setModalState(() {
                                matched = ok;
                                feedback = ok
                                    ? '验证通过！该密码可正确解锁新设备恢复的网盘备份。'
                                    : '密码不匹配，请重新回忆或核对您的 24 位恢复码。';
                              });
                            },
                            child: const Text('立即校验'),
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

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final cfg = ref.watch(cloudBackupSettingsProvider);
    final pluginTransports = ref
        .watch(pluginBackupTransportsProvider)
        .cloudTransports;
    final logCount = ref.read(networkActivityLogProvider).loadAll().length;
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final okColor = dark ? const Color(0xFF34D399) : const Color(0xFF059669);

    return DataManagementScaffold(
      title: '网盘备份',
      actions: <Widget>[
        IconButton(
          tooltip: '刷新远端列表',
          constraints: BoxConstraints(minWidth: target, minHeight: target),
          onPressed: _loadingRemote || !cfg.isConfigured
              ? null
              : () => unawaited(_refreshRemoteList()),
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
      children: <Widget>[
        const AppSectionHeader('端到端加密（推荐默认开启）'),
        AppSoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              DataManagementSwitchRow(
                rowKey: const Key('cloudEncryptSwitch'),
                icon: Icons.enhanced_encryption_outlined,
                badgeColor: cfg.encryptCloud ? okColor : null,
                title: '网盘端到端加密（.slbak.enc）',
                subtitle: cfg.encryptCloud
                    ? (_hasEncPassphrase
                          ? '已就绪 · 密钥存本机安全区，日常上传免输密码；第三方网盘仅接触密文'
                          : '已开启 · 首次上传前请点击下方设置备份密码或恢复码')
                    : '当前为「暂不加密（明文 ZIP）」，网盘服务端可直接查看文件内容',
                value: cfg.encryptCloud,
                onChanged: (next) async {
                  await ref
                      .read(cloudBackupSettingsProvider.notifier)
                      .update((s) => s.copyWith(encryptCloud: next));
                  if (next && !_hasEncPassphrase && mounted) {
                    unawaited(_openSetEncryptionPasswordPanel());
                  }
                },
              ),
              if (cfg.encryptCloud) ...<Widget>[
                const AppSoftDivider(indent: 60, endIndent: 16),
                DataManagementNavRow(
                  icon: Icons.key_outlined,
                  title: _hasEncPassphrase ? '修改加密密码 / 提示语' : '设置加密密码与恢复码',
                  subtitle: cfg.passwordHint.isNotEmpty
                      ? '当前提示语：${cfg.passwordHint}'
                      : '支持 24 位恢复码一键复制与密码提示语防忘护栏',
                  badgeText: _hasEncPassphrase ? '已保护' : '待设置',
                  accentBadge: _hasEncPassphrase,
                  onTap: () => unawaited(_openSetEncryptionPasswordPanel()),
                ),
                if (_hasEncPassphrase) ...<Widget>[
                  const AppSoftDivider(indent: 60, endIndent: 16),
                  DataManagementNavRow(
                    icon: Icons.verified_outlined,
                    neutralBadge: true,
                    title: '验证备份密码',
                    subtitle: '随时自测密码记忆，避免换机恢复时遗忘',
                    onTap: () => unawaited(_openVerifyPassphrasePanel()),
                  ),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        const AppSectionHeader('WebDAV 服务配置'),
        AppSoftCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextField(
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: 'WebDAV 服务器地址（强制 HTTPS）',
                  hintText: 'https://dav.jianguoyun.com/dav/',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _pathCtrl,
                decoration: InputDecoration(
                  labelText: '远端目录路径',
                  hintText: '/SlotLineBackups',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _userCtrl,
                decoration: InputDecoration(
                  labelText: '账号 / 用户名',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _webDavPassCtrl,
                obscureText: _obscureWebDavPass,
                decoration: InputDecoration(
                  labelText: '应用专用密码（仅存本机硬件密钥库，不进备份包）',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  suffixIcon: IconButton(
                    tooltip: _obscureWebDavPass ? '显示密码' : '隐藏密码',
                    onPressed: () => setState(
                      () => _obscureWebDavPass = !_obscureWebDavPass,
                    ),
                    icon: Icon(
                      _obscureWebDavPass
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  '允许局域网内网 HTTP（自建 NAS 例外）',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  '默认关闭强制 HTTPS；开启后仅放行 192.168.x.x / 10.x / .local 内网地址',
                  style: TextStyle(fontSize: 12),
                ),
                value: cfg.allowInsecureLanHttp,
                onChanged: (v) => unawaited(
                  ref
                      .read(cloudBackupSettingsProvider.notifier)
                      .update((s) => s.copyWith(allowInsecureLanHttp: v)),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size.fromHeight(target),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _busy ? null : () => unawaited(_saveConfig()),
                      child: const Text('保存配置'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size.fromHeight(target),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _busy
                          ? null
                          : () => unawaited(_testConnection()),
                      child: const Text('测试连接'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                key: const Key('cloudUploadNowButton'),
                style: FilledButton.styleFrom(
                  minimumSize: Size.fromHeight(target),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: _busy ? null : () => unawaited(_uploadNow()),
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.cloud_upload_outlined, size: 19),
                label: Text(
                  cfg.encryptCloud ? '立即加密上传网盘备份' : '立即上传明文备份（不推荐）',
                ),
              ),
              if (cfg.lastSyncAt != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  '最近上传：${formatBackupDateTime(cfg.lastSyncAt!)}',
                  style: AppTextStyles.metaText.copyWith(
                    fontSize: 12,
                    color: dark
                        ? scheme.onSurfaceVariant
                        : AppColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        const AppSectionHeader('定时自动上传'),
        AppSoftCard(
          padding: const EdgeInsets.all(16),
          child: ScheduledBackupConfigCard(
            title: '网盘定时备份',
            description:
                '通过 Android 系统级 WorkManager 后台定时上传 + 切后台过期补跑；端到端加密在本地完成后仅上传密文流，网络失败自动指数退避重试。',
            schedule: cfg.autoSchedule,
            scheduleHour: cfg.scheduleHour,
            scheduleMinute: cfg.scheduleMinute,
            scheduleWeekday: cfg.scheduleWeekday,
            customIntervalMinutes: cfg.customIntervalMinutes,
            onlyWhenChanged: cfg.onlyWhenChanged,
            showWifiOnly: true,
            wifiOnly: cfg.wifiOnly,
            retentionCount: cfg.retentionCount,
            retentionOptions: _cloudRetentionOptions,
            lastAutoBackupAt: cfg.lastAutoBackupAt,
            lastAutoAttemptAt: cfg.lastAutoAttemptAt,
            lastAutoError: cfg.lastAutoError,
            nextScheduledAt: cfg.nextScheduledAt(),
            prerequisiteHint: !cfg.isConfigured
                ? '请先在上方保存 WebDAV 服务器地址，定时上传将自动生效'
                : (cfg.encryptCloud && !_hasEncPassphrase
                      ? '请先在上方设置网盘端到端加密密码，定时上传将自动生效'
                      : null),
            timePickerTitle: '网盘定时上传时刻',
            onScheduleChanged: (next) async {
              await _saveConfig(showFeedback: false);
              await ref
                  .read(cloudBackupSettingsProvider.notifier)
                  .update(
                    (s) => s.copyWith(
                      autoSchedule: next,
                      clearLastAutoError: true,
                    ),
                  );
            },
            onTimeChanged: (h, m) => unawaited(
              ref
                  .read(cloudBackupSettingsProvider.notifier)
                  .update(
                    (s) => s.copyWith(scheduleHour: h, scheduleMinute: m),
                  ),
            ),
            onWeekdayChanged: (dow) => unawaited(
              ref
                  .read(cloudBackupSettingsProvider.notifier)
                  .update((s) => s.copyWith(scheduleWeekday: dow)),
            ),
            onCustomIntervalChanged: (minutes) => unawaited(
              ref
                  .read(cloudBackupSettingsProvider.notifier)
                  .update((s) => s.copyWith(customIntervalMinutes: minutes)),
            ),
            onWifiOnlyChanged: (v) => unawaited(
              ref
                  .read(cloudBackupSettingsProvider.notifier)
                  .update((s) => s.copyWith(wifiOnly: v)),
            ),
            onOnlyWhenChanged: (v) => unawaited(
              ref
                  .read(cloudBackupSettingsProvider.notifier)
                  .update((s) => s.copyWith(onlyWhenChanged: v)),
            ),
            onRetentionChanged: (next) => unawaited(
              ref
                  .read(cloudBackupSettingsProvider.notifier)
                  .update((s) => s.copyWith(retentionCount: next)),
            ),
          ),
        ),
        if (pluginTransports.isNotEmpty) ...<Widget>[
          const SizedBox(height: 18),
          const AppSectionHeader('已安装网盘插件通道'),
          AppSoftCard(
            child: Column(
              children: <Widget>[
                for (int i = 0; i < pluginTransports.length; i++) ...<Widget>[
                  if (i > 0) const AppSoftDivider(indent: 60, endIndent: 16),
                  DataManagementNavRow(
                    icon: Icons.extension_outlined,
                    title: pluginTransports[i].displayName,
                    subtitle: '插件 ID：${pluginTransports[i].transportId} · 仅传输密文流',
                    badgeText: cfg.transportId == pluginTransports[i].transportId
                        ? '使用中'
                        : '切换',
                    accentBadge:
                        cfg.transportId == pluginTransports[i].transportId,
                    onTap: () => unawaited(
                      ref
                          .read(cloudBackupSettingsProvider.notifier)
                          .update(
                            (s) => s.copyWith(
                              transportId: pluginTransports[i].transportId,
                            ),
                          ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        AppSectionHeader('远端快照（${_remoteSnapshots.length}）'),
        AppSoftCard(
          child: !cfg.isConfigured
              ? Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    '完成上方 WebDAV 地址与凭据配置后，可在此拉取与一键恢复历史云端备份。未来插件市场安装的第三方云盘插件也将自动挂载于此。',
                    style: AppTextStyles.metaText.copyWith(
                      height: 1.48,
                      color: dark
                          ? scheme.onSurfaceVariant
                          : AppColors.textSecondary,
                    ),
                  ),
                )
              : _loadingRemote
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              : _remoteError != null
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    '拉取远端列表失败：$_remoteError',
                    style: TextStyle(color: scheme.error),
                  ),
                )
              : _remoteSnapshots.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    '远端目录暂无轻刻备份文件。',
                    style: AppTextStyles.metaText.copyWith(
                      color: dark
                          ? scheme.onSurfaceVariant
                          : AppColors.textSecondary,
                    ),
                  ),
                )
              : Column(
                  children: <Widget>[
                    for (int i = 0; i < _remoteSnapshots.length; i++) ...<Widget>[
                      if (i > 0)
                        const AppSoftDivider(indent: 60, endIndent: 16),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                        child: Row(
                          children: <Widget>[
                            AppRowIconBadge(
                              icon: _remoteSnapshots[i].isEncrypted
                                  ? Icons.enhanced_encryption_outlined
                                  : Icons.cloud_outlined,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    _remoteSnapshots[i].name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.todoBody.copyWith(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: <Widget>[
                                      Text(
                                        '${formatBackupDateTime(_remoteSnapshots[i].createdAt)} · ${formatByteSize(_remoteSnapshots[i].sizeBytes)}',
                                        style: AppTextStyles.metaText.copyWith(
                                          fontSize: 11.5,
                                          color: dark
                                              ? scheme.onSurfaceVariant
                                              : AppColors.textSecondary,
                                        ),
                                      ),
                                      DataPillBadge(
                                        text: _remoteSnapshots[i].isAuto
                                            ? '定时'
                                            : '手动',
                                        accent: !_remoteSnapshots[i].isAuto,
                                      ),
                                      if (_remoteSnapshots[i].isEncrypted)
                                        const DataPillBadge(
                                          text: '加密',
                                          accent: true,
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: '下载并恢复',
                              constraints: BoxConstraints(
                                minWidth: target,
                                minHeight: target,
                              ),
                              onPressed: _busy
                                  ? null
                                  : () => unawaited(
                                      _restoreRemote(_remoteSnapshots[i]),
                                    ),
                              icon: Icon(
                                Icons.cloud_download_outlined,
                                color: scheme.primary,
                              ),
                            ),
                            IconButton(
                              tooltip: '删除远端备份',
                              constraints: BoxConstraints(
                                minWidth: target,
                                minHeight: target,
                              ),
                              onPressed: _busy
                                  ? null
                                  : () => unawaited(
                                      _deleteRemote(_remoteSnapshots[i]),
                                    ),
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                color: scheme.error,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
        ),
        const SizedBox(height: 18),
        const AppSectionHeader('隐私与网络透明'),
        AppSoftCard(
          child: DataManagementNavRow(
            rowKey: const Key('cloudNetworkActivityRow'),
            icon: Icons.radar_rounded,
            neutralBadge: true,
            title: '网络活动记录',
            subtitle: '只读审计最近 20 次请求域名、状态码与流量；未配置网盘恒为 0 请求',
            badgeText: '$logCount 条记录',
            onTap: () async {
              await Navigator.of(
                context,
              ).pushNamed(NetworkActivityPage.routeName);
              if (mounted) setState(() {});
            },
          ),
        ),
      ],
    );
  }
}
