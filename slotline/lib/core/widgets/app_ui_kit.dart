import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_constants.dart';
import '../constants/colors.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import 'swipe_right_back_scope.dart';
import 'ui_scale.dart';

/// 全应用统一复用的 Material 3 标准 UI 组件库（§6.2 / D65 / D77）。
/// 所有可交互子控件默认遵循行业 48×48dp（含 UiScale 补偿 `m`）触控标准与 ≥4.5:1 对比度。
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader(
    this.title, {
    super.key,
    this.padding = const EdgeInsets.fromLTRB(4, 0, 4, AppConstants.sm),
  });

  final String title;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    return Padding(
      padding: padding,
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
          color: dark ? scheme.onSurfaceVariant : AppColors.textSecondary,
        ),
      ),
    );
  }
}

/// 标准 Material 3 表面容器：12dp 圆角、1dp `outlineVariant` 细边框与可选阴影。
class AppSurfaceCard extends StatelessWidget {
  const AppSurfaceCard({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.color,
    this.borderRadius = AppRadius.input,
    this.elevation = 0,
    this.showBorder = true,
    this.boxShadow,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final double borderRadius;
  final double elevation;
  final bool showBorder;
  final List<BoxShadow>? boxShadow;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(borderRadius),
      side: showBorder
          ? BorderSide(color: scheme.outlineVariant)
          : BorderSide.none,
    );
    final content = Material(
      color: color ?? scheme.surfaceContainerLow,
      elevation: elevation,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
    if (boxShadow == null || boxShadow!.isEmpty) return content;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: boxShadow,
      ),
      child: content,
    );
  }
}

/// 主界面同源纯白柔边分组卡片：16dp 圆角、1dp 极浅冷灰边框与极轻投影，
/// 与 `ProgressOverviewCard`、`FileShelfChallengeCard`、`ItemEditorPage` 视觉完全一致。
class AppSoftCard extends StatelessWidget {
  const AppSoftCard({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.borderRadius = 16.0,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final cardBg =
        color ?? (dark ? scheme.surfaceContainerLow : AppColors.cardSurface);
    final cardBorder = dark
        ? scheme.outlineVariant.withValues(alpha: 0.45)
        : const Color(0xFFE6EAF0);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: cardBorder, width: 1.0),
        boxShadow: dark
            ? null
            : const <BoxShadow>[
                BoxShadow(
                  color: Color(0x05111827),
                  blurRadius: 6,
                  offset: Offset(0, 1),
                ),
              ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(borderRadius),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// 卡片内部极浅冷灰细分割线（0.8dp），避免默认厚重灰线打断卡片轻盈感。
class AppSoftDivider extends StatelessWidget {
  const AppSoftDivider({super.key, this.indent = 0, this.endIndent = 0});

  final double indent;
  final double endIndent;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    return Divider(
      height: 1,
      thickness: 0.8,
      indent: indent,
      endIndent: endIndent,
      color: dark
          ? scheme.outlineVariant.withValues(alpha: 0.32)
          : const Color(0xFFEDF0F5),
    );
  }
}

/// 列表行前缀 32×32 圆角柔彩图标徽章（与文件栏、更多菜单及编辑页同源）。
class AppRowIconBadge extends StatelessWidget {
  const AppRowIconBadge({
    super.key,
    required this.icon,
    this.color,
    this.neutral = false,
    this.disabled = false,
  });

  final IconData icon;
  final Color? color;
  final bool neutral;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final resolvedColor = color ?? scheme.primary;
    final isPrimaryBlue =
        resolvedColor.toARGB32() == AppColors.primary.toARGB32() ||
        resolvedColor.toARGB32() == 0xFF4A90D9;

    final Color bg;
    final Color fg;
    if (disabled) {
      bg = dark
          ? scheme.surfaceContainerHigh.withValues(alpha: 0.55)
          : const Color(0xFFF4F6F9);
      fg = dark ? scheme.onSurfaceVariant.withValues(alpha: 0.5) : AppColors.textMuted;
    } else if (neutral) {
      bg = dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA);
      fg = color ?? (dark ? scheme.onSurfaceVariant : AppColors.textSecondary);
    } else {
      bg = isPrimaryBlue && !dark
          ? AppColors.primaryContainer
          : (dark
                ? resolvedColor.withValues(alpha: 0.22)
                : Color.lerp(Colors.white, resolvedColor, 0.14)!);
      fg = isPrimaryBlue && !dark ? AppColors.primary : resolvedColor;
    }

    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(icon, size: 17, color: fg),
    );
  }
}

/// 与主界面清透风格统一的轻盈胶囊开关（替代默认厚重 M3 Switch）：
/// 视觉尺寸 44×26dp；独立使用时可传 [onChanged]，嵌入整行 InkWell 时置空并由外层处理点击与无障碍。
class AppCompactSwitch extends StatelessWidget {
  const AppCompactSwitch({
    super.key,
    required this.value,
    this.enabled = true,
    this.onChanged,
  });

  final bool value;
  final bool enabled;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = context.isDark;
    final duration = AppMotion.resolve(context, AppMotion.fast);

    final trackColor = value
        ? scheme.primary
        : (dark ? scheme.surfaceContainerHigh : const Color(0xFFE2E8F0));
    final trackBorderColor = value
        ? Colors.transparent
        : (dark
              ? scheme.outlineVariant.withValues(alpha: 0.7)
              : const Color(0xFFD5DCE6));
    final thumbColor = value
        ? (dark ? scheme.onPrimary : Colors.white)
        : (dark ? const Color(0xFFC4CCD8) : Colors.white);

    final visual = Opacity(
      opacity: enabled ? 1.0 : 0.48,
      child: AnimatedContainer(
        duration: duration,
        curve: AppMotion.emphasized,
        width: 44,
        height: 26,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: trackColor,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: trackBorderColor, width: 1.0),
        ),
        child: AnimatedAlign(
          duration: duration,
          curve: AppMotion.emphasized,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: thumbColor,
              shape: BoxShape.circle,
              boxShadow: dark
                  ? null
                  : const <BoxShadow>[
                      BoxShadow(
                        color: Color(0x22111827),
                        blurRadius: 3,
                        offset: Offset(0, 1),
                      ),
                    ],
            ),
          ),
        ),
      ),
    );

    if (onChanged == null) return visual;
    return Semantics(
      toggled: value,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                unawaited(HapticFeedback.selectionClick());
                onChanged!(!value);
              }
            : null,
        child: visual,
      ),
    );
  }
}

/// 分段选项模型，供 [AppSegmentedControl] 复用。
class AppSegmentOption<T> {
  const AppSegmentOption(this.label, this.value);

  final String label;
  final T value;
}

/// 统一主界面同源柔和分段控制器：浅冷灰底槽 + 浮起高亮选中块，
/// 强制最小屏幕触控高度 ≥ 48dp，支持值不在选项内时全未选中。
class AppSegmentedControl<T> extends StatelessWidget {
  const AppSegmentedControl({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.emptySelectionAllowed = false,
  });

  final List<AppSegmentOption<T>> options;
  final T? selected;
  final ValueChanged<T> onChanged;
  final bool emptySelectionAllowed;

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final duration = AppMotion.resolve(context, AppMotion.fast);

    final trayBg = dark ? const Color(0xFF14161A) : const Color(0xFFF1F4F8);
    final trayBorder = dark
        ? scheme.outlineVariant.withValues(alpha: 0.45)
        : const Color(0xFFE6EAF0);
    final activeBg = dark ? scheme.primaryContainer : AppColors.cardSurface;
    final activeBorder = dark
        ? AppColors.primaryDarkTheme.withValues(alpha: 0.42)
        : const Color(0xFFD2E3FC);
    final activeFg = dark ? scheme.onPrimaryContainer : AppColors.primary;
    final inactiveFg = dark ? scheme.onSurfaceVariant : AppColors.textSecondary;
    final innerMinHeight = math.max(39.0, target - 9.0);

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: target),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: trayBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: trayBorder, width: 1.0),
        ),
        child: Padding(
          padding: const EdgeInsets.all(3.5),
          child: Row(
            children: <Widget>[
              for (int i = 0; i < options.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(width: 3),
                Expanded(
                  child: _buildSegment(
                    context: context,
                    option: options[i],
                    isSelected: options[i].value == selected,
                    innerMinHeight: innerMinHeight,
                    duration: duration,
                    dark: dark,
                    activeBg: activeBg,
                    activeBorder: activeBorder,
                    activeFg: activeFg,
                    inactiveFg: inactiveFg,
                    theme: theme,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSegment({
    required BuildContext context,
    required AppSegmentOption<T> option,
    required bool isSelected,
    required double innerMinHeight,
    required Duration duration,
    required bool dark,
    required Color activeBg,
    required Color activeBorder,
    required Color activeFg,
    required Color inactiveFg,
    required ThemeData theme,
  }) {
    return Semantics(
      button: true,
      selected: isSelected,
      label: option.label,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: () {
            if (!isSelected) {
              unawaited(HapticFeedback.selectionClick());
              onChanged(option.value);
            }
          },
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.emphasized,
            constraints: BoxConstraints(minHeight: innerMinHeight),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isSelected ? activeBg : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: isSelected ? activeBorder : Colors.transparent,
                width: 1.0,
              ),
              boxShadow: (isSelected && !dark)
                  ? const <BoxShadow>[
                      BoxShadow(
                        color: Color(0x101A73E8),
                        blurRadius: 5,
                        offset: Offset(0, 1),
                      ),
                    ]
                  : null,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                option.label,
                maxLines: 1,
                softWrap: false,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 13.5,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  color: isSelected ? activeFg : inactiveFg,
                  fontFeatures: AppTextStyles.tabularFigures,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 统一底部弹层顶部标题行（含标准 ≥48dp 关闭按钮）。
class AppSheetHeader extends StatelessWidget {
  const AppSheetHeader({
    super.key,
    required this.title,
    this.onClose,
    this.closeTooltip = '关闭',
  });

  final String title;
  final VoidCallback? onClose;
  final String closeTooltip;

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleLarge,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (onClose != null)
          IconButton(
            tooltip: closeTooltip,
            style: IconButton.styleFrom(minimumSize: Size(target, target)),
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    );
  }
}

/// 全应用统一的「更多」同款悬浮卡片面板：
/// - 四周留白悬浮 + 20dp 全圆角 + 1dp `outlineVariant` 细描边 + 轻柔投影 + 0.18 清透遮罩；
/// - 统一淡入 + 轻上滑 + 轻缩放动效（遵循 [AppMotion] 与无障碍减动画降级）；
/// - 自动处理软键盘避让（并移除内层重复 viewInsets）与任意位置右滑关闭（[SwipeRightBackScope]）。
Future<T?> showAppFloatingPanel<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  String barrierLabel = '关闭面板',
  double maxWidth = 384,
  double maxHeightFactor = 0.86,
  double? bottomOffset,
  bool aboveBottomNav = false,
  AlignmentGeometry alignment = Alignment.bottomCenter,
  Color? backgroundColor,
  Key? panelKey,
  bool enableSwipeBack = true,
  VoidCallback? beforeSwipePop,
  bool barrierDismissible = true,
}) {
  final duration = AppMotion.resolve(context, AppMotion.medium);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel,
    barrierColor: Colors.black.withValues(alpha: 0.18),
    transitionDuration: duration,
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return _FloatingPanelShell(
        maxWidth: maxWidth,
        maxHeightFactor: maxHeightFactor,
        bottomOffset: bottomOffset,
        aboveBottomNav: aboveBottomNav,
        alignment: alignment,
        backgroundColor: backgroundColor,
        panelKey: panelKey,
        enableSwipeBack: enableSwipeBack,
        beforeSwipePop: beforeSwipePop,
        builder: builder,
      );
    },
    transitionBuilder: (ctx, animation, secondaryAnimation, child) {
      if (MediaQuery.disableAnimationsOf(ctx)) {
        return child;
      }
      return _FloatingPanelTransition(animation: animation, child: child);
    },
  );
}

/// 隔离键盘 viewInsets 与内部面板构建：
/// - 外层仅监听细粒度 `viewInsetsOf` / `sizeOf` / `paddingOf`，直接紧跟系统键盘帧曲线
///   （去除双重 140ms `AnimatedPadding` 追赶抖动）；
/// - 面板主体包裹在 `RepaintBoundary` 中并通过独立子组件复用，键盘升降期间 0 次重建内部月历/滚轮。
class _FloatingPanelShell extends StatelessWidget {
  const _FloatingPanelShell({
    required this.maxWidth,
    required this.maxHeightFactor,
    required this.bottomOffset,
    required this.aboveBottomNav,
    required this.alignment,
    required this.backgroundColor,
    required this.panelKey,
    required this.enableSwipeBack,
    required this.beforeSwipePop,
    required this.builder,
  });

  final double maxWidth;
  final double maxHeightFactor;
  final double? bottomOffset;
  final bool aboveBottomNav;
  final AlignmentGeometry alignment;
  final Color? backgroundColor;
  final Key? panelKey;
  final bool enableSwipeBack;
  final VoidCallback? beforeSwipePop;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final keyboardOpen = viewInsetsBottom > 0;
    final defaultBottom = aboveBottomNav
        ? math.max(80.0, UiScale.minTouchTargetOf(context)) + AppConstants.md
        : 24.0;
    final resolvedBottom = keyboardOpen
        ? AppConstants.md
        : (bottomOffset ?? defaultBottom);
    final availableHeight = math.max(
      220.0,
      size.height -
          viewInsetsBottom -
          padding.top -
          (keyboardOpen ? 0.0 : padding.bottom) -
          resolvedBottom -
          AppConstants.lg,
    );
    final maxHeight = math.min(availableHeight, size.height * maxHeightFactor);
    final scheme = Theme.of(context).colorScheme;

    final panelCard = RepaintBoundary(
      child: Material(
        key: panelKey,
        color: backgroundColor ?? scheme.surfaceContainerHigh,
        elevation: 6,
        shadowColor: scheme.shadow.withValues(alpha: 0.18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: scheme.outlineVariant, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          removeBottom: true,
          removeLeft: true,
          removeRight: true,
          child: MediaQuery.removeViewInsets(
            context: context,
            removeBottom: true,
            child: Builder(builder: builder),
          ),
        ),
      ),
    );

    final wrapped = enableSwipeBack
        ? SwipeRightBackScope.pop(
            context: context,
            beforePop: beforeSwipePop,
            child: panelCard,
          )
        : panelCard;

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsetsBottom),
      child: SafeArea(
        bottom: !keyboardOpen,
        child: Align(
          alignment: alignment,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              AppConstants.lg,
              AppConstants.md,
              AppConstants.lg,
              resolvedBottom,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: maxWidth,
                maxHeight: maxHeight,
              ),
              child: wrapped,
            ),
          ),
        ),
      ),
    );
  }
}

/// 妥善管理 `CurvedAnimation` 生命周期的悬浮面板入场/退场过渡组件，避免每次重建泄漏动画监听。
class _FloatingPanelTransition extends StatefulWidget {
  const _FloatingPanelTransition({
    required this.animation,
    required this.child,
  });

  final Animation<double> animation;
  final Widget child;

  @override
  State<_FloatingPanelTransition> createState() =>
      _FloatingPanelTransitionState();
}

class _FloatingPanelTransitionState extends State<_FloatingPanelTransition> {
  static final _slideTween = Tween<Offset>(
    begin: const Offset(0, 0.08),
    end: Offset.zero,
  );
  static final _scaleTween = Tween<double>(begin: 0.95, end: 1.0);

  late CurvedAnimation _curved;
  late Animation<Offset> _slide;
  late Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _initCurve();
  }

  @override
  void didUpdateWidget(covariant _FloatingPanelTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _curved.dispose();
      _initCurve();
    }
  }

  void _initCurve() {
    _curved = CurvedAnimation(
      parent: widget.animation,
      curve: AppMotion.emphasized,
      reverseCurve: AppMotion.exit,
    );
    _slide = _slideTween.animate(_curved);
    _scale = _scaleTween.animate(_curved);
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curved,
      child: SlideTransition(
        position: _slide,
        child: ScaleTransition(
          scale: _scale,
          alignment: Alignment.bottomCenter,
          child: widget.child,
        ),
      ),
    );
  }
}

/// 与「更多」面板完全一致的悬浮面板顶栏：左侧可选图标 + 标题 + 可选尾标 + 右侧关闭按钮 + 1dp 底部分割线。
class AppFloatingPanelHeader extends StatelessWidget {
  const AppFloatingPanelHeader({
    super.key,
    required this.title,
    this.icon,
    this.trailing,
    this.onClose,
    this.closeButtonKey,
    this.closeTooltip = '关闭',
    this.showDivider = true,
  });

  final String title;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onClose;
  final Key? closeButtonKey;
  final String closeTooltip;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final minTarget = UiScale.minTouchTargetOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: EdgeInsets.fromLTRB(16, 8, onClose != null ? 8 : 16, 6),
          child: Row(
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(icon, size: 19, color: scheme.primary),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              if (trailing != null) ...<Widget>[
                const SizedBox(width: 6),
                trailing!,
              ],
              if (onClose != null)
                IconButton(
                  key: closeButtonKey,
                  tooltip: closeTooltip,
                  constraints: BoxConstraints(
                    minWidth: minTarget,
                    minHeight: minTarget,
                  ),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  onPressed: onClose,
                ),
            ],
          ),
        ),
        if (showDivider)
          Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
      ],
    );
  }
}

/// 悬浮面板内部的标准浅/纯白分组卡片容器（14dp 圆角 + 1dp 细描边，与「更多」面板内卡一致）。
class AppFloatingPanelCard extends StatelessWidget {
  const AppFloatingPanelCard({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.borderRadius = 14,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: dark ? scheme.surfaceContainerLow : scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

/// 可复用的选中态顶/底拉伸胶囊条：视觉条居中压在块边线上，外层由调用方提供 ≥48dp 触控热区。
class AppResizeHandleBar extends StatelessWidget {
  const AppResizeHandleBar({
    super.key,
    required this.color,
    required this.isTop,
    required this.edgeOffset,
  });

  final Color color;
  final bool isTop;
  final double edgeOffset;

  /// 供拖拽浮层复用同款胶囊条视觉。
  static Widget buildPill(BuildContext context, Color color) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(AppConstants.resizeBarHeight / 2),
      border: Border.all(
        color: Theme.of(context).colorScheme.surface,
        width: AppConstants.resizeBarBorderWidth,
      ),
      boxShadow: const <BoxShadow>[
        BoxShadow(
          color: Color(0x33000000),
          blurRadius: 4,
          offset: Offset(0, 1),
        ),
      ],
    ),
    child: const SizedBox(
      width: AppConstants.resizeBarWidth,
      height: AppConstants.resizeBarHeight,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final pillOffset = edgeOffset - AppConstants.resizeBarHeight / 2;
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: <Widget>[
        Positioned(
          top: isTop ? null : pillOffset,
          bottom: isTop ? pillOffset : null,
          child: buildPill(context, color),
        ),
      ],
    );
  }
}

/// 拖拽起拖时浮出的红色删除投放区：
/// - 悬停前呈柔红浅底 + 细红框；
/// - 拖入悬停态切为 `errorContainer` 高亮底 + 2dp `error` 边框。
class DragDeleteDropZone extends StatelessWidget {
  const DragDeleteDropZone({
    super.key,
    required this.hovered,
    this.idleLabel = '拖到此处删除',
    this.hoveredLabel = '松手删除',
    this.borderRadius = 999,
    this.minHeight,
    this.expandWidth = false,
  });

  final bool hovered;
  final String idleLabel;
  final String hoveredLabel;
  final double borderRadius;
  final double? minHeight;
  final bool expandWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;

    final bg = hovered
        ? scheme.errorContainer
        : Color.alphaBlend(
            scheme.error.withValues(alpha: dark ? 0.16 : 0.08),
            dark ? scheme.surfaceContainerHigh : scheme.surface,
          );
    final borderColor = hovered
        ? scheme.error
        : scheme.error.withValues(alpha: dark ? 0.55 : 0.48);
    final fg = hovered ? scheme.onErrorContainer : scheme.error;

    return AnimatedContainer(
      duration: AppMotion.resolve(context, AppMotion.fast),
      curve: AppMotion.emphasized,
      constraints: minHeight != null
          ? BoxConstraints(minHeight: minHeight!)
          : null,
      padding: expandWidth
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
          : EdgeInsets.symmetric(
              horizontal: hovered ? 22 : 18,
              vertical: hovered ? 11 : 10,
            ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: borderColor,
          width: hovered ? 2.0 : 1.2,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: hovered
                ? scheme.error.withValues(alpha: dark ? 0.30 : 0.22)
                : const Color(0x26111827),
            // 固定 blurRadius 避免悬停过渡期间逐帧重算高斯模糊缓存
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: expandWidth ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(
            hovered
                ? Icons.delete_forever_rounded
                : Icons.delete_outline_rounded,
            size: 18,
            color: fg,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              hovered ? hoveredLabel : idleLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
