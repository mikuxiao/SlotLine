import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/backup/backup_models.dart';
import '../../../providers/backup_provider.dart';
import '../widgets/data_management_widgets.dart';

/// 设置 → 数据管理 → 网盘备份 → 网络活动记录（只读隐私审计页，最近 20 条，绝不含凭据）。
class NetworkActivityPage extends ConsumerStatefulWidget {
  const NetworkActivityPage({super.key});

  static const String routeName = '/data/network-activity';

  @override
  ConsumerState<NetworkActivityPage> createState() =>
      _NetworkActivityPageState();
}

class _NetworkActivityPageState extends ConsumerState<NetworkActivityPage> {
  late List<NetworkActivityRecord> _records;

  @override
  void initState() {
    super.initState();
    _records = ref.read(networkActivityLogProvider).loadAll();
  }

  Future<void> _clear() async {
    await ref.read(networkActivityLogProvider).clear();
    if (!mounted) return;
    setState(() => _records = const <NetworkActivityRecord>[]);
    showDataSnackBar(context, '已清空本地网络活动记录');
  }

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;

    return DataManagementScaffold(
      title: '网络活动记录',
      actions: <Widget>[
        if (_records.isNotEmpty)
          IconButton(
            tooltip: '清空记录',
            constraints: BoxConstraints(minWidth: target, minHeight: target),
            onPressed: () => unawaited(_clear()),
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
      ],
      children: <Widget>[
        AppSoftCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const AppRowIconBadge(icon: Icons.verified_user_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '隐私透明承诺：轻刻无自建数据收集服务器、零埋点。仅在您主动配置并触发网盘备份时连接您指定的地址，此处记录最近 20 次只读请求域名、状态码与流量大小（未配置网盘为 0 次请求）。',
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
        ),
        const SizedBox(height: 18),
        AppSectionHeader('最近请求（${_records.length} / 20）'),
        AppSoftCard(
          child: _records.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(22),
                  child: Text(
                    '当前网络请求数为 0。\n轻刻尚未向外发起过任何网络连接。',
                    style: AppTextStyles.metaText.copyWith(
                      height: 1.5,
                      color: dark
                          ? scheme.onSurfaceVariant
                          : AppColors.textSecondary,
                    ),
                  ),
                )
              : Column(
                  children: <Widget>[
                    for (int i = 0; i < _records.length; i++) ...<Widget>[
                      if (i > 0)
                        const AppSoftDivider(indent: 60, endIndent: 16),
                      _RecordRow(record: _records[i]),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _RecordRow extends StatelessWidget {
  const _RecordRow({required this.record});

  final NetworkActivityRecord record;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final okColor = dark ? const Color(0xFF34D399) : const Color(0xFF059669);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          AppRowIconBadge(
            icon: record.success
                ? Icons.cloud_done_outlined
                : Icons.error_outline_rounded,
            color: record.success ? okColor : scheme.error,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    DataPillBadge(
                      text: record.method,
                      accent: record.success,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        record.host,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.todoBody.copyWith(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    DataPillBadge(
                      text: record.statusCode > 0
                          ? 'HTTP ${record.statusCode}'
                          : '网络错误',
                      color: record.success ? okColor : scheme.error,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${record.path}\n${formatBackupDateTime(record.timestamp)} · ↑ ${formatByteSize(record.requestBytes)} / ↓ ${formatByteSize(record.responseBytes)}'
                  '${record.errorSummary != null ? ' · ${record.errorSummary}' : ''}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.metaText.copyWith(
                    fontSize: 11.5,
                    height: 1.4,
                    color: dark
                        ? scheme.onSurfaceVariant
                        : AppColors.textSecondary,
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
