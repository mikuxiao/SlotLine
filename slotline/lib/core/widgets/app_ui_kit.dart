import 'package:flutter/material.dart';

import '../constants/app_constants.dart';
import '../theme/app_theme.dart';
import 'ui_scale.dart';

/// 全应用统一复用的 Material 3 标准 UI 组件库（§6.2 / D65 / D77）。
/// 所有可交互子控件默认遵循行业 48×48dp（含 UiScale 补偿 `m`）触控标准与 ≥4.5:1 对比度。
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader(
    this.title, {
    super.key,
    this.padding = const EdgeInsets.only(bottom: AppConstants.sm),
  });

  final String title;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: context.timelineTokens.axisLabel,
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

/// 分段选项模型，供 [AppSegmentedControl] 复用。
class AppSegmentOption<T> {
  const AppSegmentOption(this.label, this.value);

  final String label;
  final T value;
}

/// 统一 Material 3 分段控制器：强制最小屏幕触控高度 ≥ 48dp，支持值不在选项内时全未选中。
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
    final active = options
        .where((o) => o.value == selected)
        .map((o) => o.value)
        .toSet();
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: target),
      child: SegmentedButton<T>(
        showSelectedIcon: false,
        emptySelectionAllowed: emptySelectionAllowed,
        style: ButtonStyle(
          minimumSize: WidgetStatePropertyAll(Size(target, target)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 8),
          ),
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
        ),
        segments: options
            .map(
              (o) => ButtonSegment<T>(
                value: o.value,
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(o.label, maxLines: 1, softWrap: false),
                ),
              ),
            )
            .toList(growable: false),
        selected: active,
        onSelectionChanged: (next) {
          if (next.isNotEmpty) onChanged(next.first);
        },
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
