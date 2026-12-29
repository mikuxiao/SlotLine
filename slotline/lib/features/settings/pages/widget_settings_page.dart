import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../providers/agenda_widget.dart';
import '../../calendar/widgets/node_category_deck.dart' show periodSlotIconAt;

/// 供桌面小组件直达主页或组件设置页复用的全局导航键。
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

bool _navigateFromWidget(String route) {
  final nav = appNavigatorKey.currentState;
  if (nav == null) return false;
  if (route == '/') {
    nav.popUntil((r) => r.isFirst);
    return true;
  }
  if (route == WidgetSettingsPage.routeName) {
    var alreadyTop = false;
    nav.popUntil((r) {
      if (r.settings.name == WidgetSettingsPage.routeName) {
        alreadyTop = true;
        return true;
      }
      return r.isFirst;
    });
    if (!alreadyTop) {
      unawaited(nav.pushNamed(WidgetSettingsPage.routeName));
    }
    return true;
  }
  return false;
}

final widgetBridgeProvider = Provider.autoDispose<void>((ref) {
  ref.listen(agendaPreviewProvider, (_, preview) {
    if (preview != null) unawaited(publishPreview(preview));
  }, fireImmediately: true);
  bool disposed = false;
  widgetChannel.setMethodCallHandler((call) async {
    final now = DateTime.now();
    if (call.method == 'openRoute') {
      final route = call.arguments as String?;
      if (route == null || route.isEmpty) return false;
      return _navigateFromWidget(route);
    }
    if (call.method == 'switchNode') {
      final args = call.arguments as Map;
      await selectDesktopNode(ref, now, args['key'] as String?);
      return true;
    }
    if (call.method == 'refresh') {
      final args = (call.arguments as Map?) ?? const <Object?, Object?>{};
      return refreshDesktopAgenda(
        ref,
        now,
        date: args['date'] as String?,
        key: args['key'] as String?,
        id: args['id'] as String?,
      );
    }
    throw MissingPluginException();
  });
  // 无界面冷启动时可能没有显示帧回调，微任务即可在两个通道都就绪后通知宿主。
  scheduleMicrotask(() async {
    if (disposed) return;
    try {
      await widgetChannel.invokeMethod<void>('ready');
      final pending = await widgetChannel.invokeMethod<String?>(
        'consumePendingRoute',
      );
      if (!disposed && pending != null && pending.isNotEmpty) {
        if (!_navigateFromWidget(pending)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!disposed) _navigateFromWidget(pending);
          });
        }
      }
    } on MissingPluginException {
      // Flutter 测试环境无 Android 宿主。
    }
  });
  ref.onDispose(() {
    disposed = true;
    widgetChannel.setMethodCallHandler(null);
  });
});

class WidgetSettingsPage extends ConsumerWidget {
  const WidgetSettingsPage({super.key});
  static const routeName = '/desktop-widget';

  Future<void> _pin(BuildContext context, AgendaPreview preview) async {
    try {
      await publishPreview(preview);
      if (await widgetChannel.invokeMethod<bool>('pin') == true) return;
    } on PlatformException {
      // 部分桌面启动器仅支持手动添加。
    } on MissingPluginException {
      // 当前平台不支持固定小组件。
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('长按桌面空白处，选择「小组件 → 轻刻 → 今日安排」添加')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = ref.watch(widgetOptionsProvider);
    final prefs = ref.read(widgetOptionsProvider.notifier);
    final preview = ref.watch(agendaPreviewProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pageDark = context.isDark;
    final target = UiScale.minTouchTargetOf(context);
    final canvasBg = pageDark
        ? theme.scaffoldBackgroundColor
        : AppColors.listCanvas;
    final topDividerThickness = pageDark ? 1.0 : AppConstants.hairlineDivider;
    final topDividerColor = pageDark
        ? scheme.outlineVariant.withValues(alpha: 0.45)
        : AppColors.divider.withValues(alpha: 0.7);
    final widgetDark = options.dark;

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
              color: pageDark ? scheme.onSurface : AppColors.titleDark,
            ),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
        title: Text(
          '桌面小组件',
          style: AppTextStyles.topBarTitle.copyWith(
            fontSize: 17.5,
            fontWeight: FontWeight.w700,
            color: pageDark ? scheme.onSurface : AppColors.titleDark,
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
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppConstants.lg,
            14,
            AppConstants.lg,
            32,
          ),
          children: [
            const AppSectionHeader('今日安排 · 实时预览'),
            _WidgetCardPreview(preview: preview, dark: widgetDark),
            const SizedBox(height: 18),
            const AppSectionHeader('显示设置'),
            AppSoftCard(
              child: Column(
                children: [
                  _WidgetSwitchRow(
                    icon: Icons.dark_mode_outlined,
                    title: '深色背景',
                    subtitle: '柔和深石板配色，保证桌面暗色高对比可读性',
                    value: options.dark,
                    target: target,
                    onChanged: (v) => prefs.update(dark: v),
                  ),
                  const AppSoftDivider(indent: 60, endIndent: 16),
                  _WidgetSwitchRow(
                    icon: Icons.visibility_outlined,
                    neutralBadge: true,
                    title: '显示日程标题',
                    subtitle: '关闭后隐藏桌面待办文字，仅保留节点与进度提示',
                    value: options.titles,
                    target: target,
                    onChanged: (v) => prefs.update(titles: v),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: Size.fromHeight(math.max(48.0, target)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: preview == null ? null : () => _pin(context, preview),
              icon: const Icon(Icons.add_rounded, size: 20),
              label: const Text('添加到桌面'),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '桌面即可直接操作：点圆圈完成，点文字原位改标题，点虚线行或下方空白区新增，点节点名称展开二级面板切换、新建节点或进入组件设置，右上角支持刷新与直达主页。',
                style: AppTextStyles.metaText.copyWith(
                  fontSize: 12,
                  height: 1.48,
                  color: pageDark
                      ? scheme.onSurfaceVariant
                      : AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WidgetSwitchRow extends StatelessWidget {
  const _WidgetSwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.target,
    required this.onChanged,
    this.neutralBadge = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final double target;
  final ValueChanged<bool> onChanged;
  final bool neutralBadge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    return Semantics(
      toggled: value,
      label: title,
      child: InkWell(
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          onChanged(!value);
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.max(56.0, target)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                AppRowIconBadge(icon: icon, neutral: neutralBadge),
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
                          color: dark
                              ? scheme.onSurface
                              : AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: AppTextStyles.metaText.copyWith(
                          fontSize: 12,
                          height: 1.38,
                          color: dark
                              ? scheme.onSurfaceVariant
                              : AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                AppCompactSwitch(value: value),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WidgetCardPreview extends StatelessWidget {
  const _WidgetCardPreview({required this.preview, required this.dark});

  final AgendaPreview? preview;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final surface = dark ? widgetDarkCanvas : widgetLightCanvas;
    final border = Color(dark ? 0xff3b4658 : 0xffe2e8f0);
    final ink = Color(dark ? 0xfff8fafc : 0xff1f2937);
    final muted = Color(dark ? 0xffcbd5e1 : 0xff6b7280);
    final dashFill = Color(dark ? 0xff252d3b : 0xffffffff);
    final dashStroke = Color(dark ? 0xff7b8ba6 : 0xffbdc6d3);
    final shortcutBg = Color(dark ? 0xff2c3647 : 0xffffffff);
    final shortcutBorder = Color(dark ? 0xff46546b : 0xffe2e8f0);

    final node = preview?.node;
    final rows = preview?.rows ?? const <WidgetRow>[];
    final count = preview?.count ?? 0;
    final titles = preview?.titles ?? true;
    final accentColor = Color(preview?.accent ?? (dark ? 0xff7cb8ff : 0xff1a73e8));
    final addHint = node == null
        ? '新建节点'
        : node.isPeriod
        ? '点击写下${node.title}安排…'
        : '在「${node.title}」添加动作…';

    final pageDark = context.isDark;
    final pageScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: pageDark
            ? pageScheme.surfaceContainer
            : const Color(0xFFEAEFF5),
        border: Border.all(
          color: pageDark
              ? pageScheme.outlineVariant.withValues(alpha: 0.45)
              : const Color(0xFFE2E8F0),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Container(
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: border),
            ),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 14,
                          backgroundColor: Color(
                            preview?.badge ?? (dark ? 0xff2a3c55 : 0xffe8f0fe),
                          ),
                          child: Icon(
                            node == null
                                ? Icons.layers_outlined
                                : periodSlotIconAt(node.iconIndex),
                            size: 16,
                            color: accentColor,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      preview?.heading ?? '今日安排',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15,
                                        height: 1.2,
                                        fontWeight: FontWeight.bold,
                                        color: ink,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  Icon(
                                    Icons.expand_more_rounded,
                                    size: 17,
                                    color: muted,
                                  ),
                                ],
                              ),
                              if (node?.rangeLabel case final String range
                                  when range.isNotEmpty) ...[
                                const SizedBox(height: 1),
                                Text(
                                  range,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    height: 1.2,
                                    color: muted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 34,
                          height: 36,
                          child: Icon(
                            Icons.refresh_rounded,
                            size: 19,
                            color: muted,
                          ),
                        ),
                        SizedBox(
                          width: 34,
                          height: 36,
                          child: Icon(
                            Icons.open_in_new_rounded,
                            size: 18,
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                for (final row in rows.take(3))
                  Container(
                    constraints: const BoxConstraints(minHeight: 42),
                    margin: const EdgeInsets.only(bottom: 5),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Color(row.fill),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Color(row.border)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.radio_button_unchecked_rounded,
                          size: 18,
                          color: Color(row.circle),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Text(
                            row.display,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              color: Color(row.ink),
                              fontWeight: row.isNext
                                  ? FontWeight.w500
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                        if (row.isNext)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Color(row.badgeBg),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              '下一步',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: Color(row.badgeInk),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                CustomPaint(
                  painter: _PreviewDashedBorderPainter(
                    color: dashStroke,
                    radius: 8,
                  ),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 42),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: dashFill,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.add_rounded, size: 18, color: muted),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Text(
                            addHint,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: muted),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 34),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                    children: [
                      Expanded(
                        child: rows.isNotEmpty
                            ? const SizedBox.shrink()
                            : Text(
                                !titles && count > 0
                                    ? (preview?.summary ?? '$count 项待办')
                                    : count > 0
                                    ? '$count 项待办'
                                    : '暂无待办',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: muted),
                              ),
                      ),
                      Container(
                        width: 30,
                        height: 28,
                        decoration: BoxDecoration(
                          color: shortcutBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: shortcutBorder),
                        ),
                        child: Icon(
                          Icons.lightbulb_outline_rounded,
                          size: 16,
                          color: ink,
                        ),
                      ),
                    ],
                  ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewDashedBorderPainter extends CustomPainter {
  const _PreviewDashedBorderPainter({
    required this.color,
    required this.radius,
  });

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    const dash = 4.5;
    const gap = 3.5;
    for (final metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final end = (distance + dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_PreviewDashedBorderPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}
