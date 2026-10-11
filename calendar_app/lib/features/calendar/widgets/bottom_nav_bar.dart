import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';

/// 底部导航（T52 外观部分，D38/D45④）：5 项 × 82dp ＝ 410dp > 390dp → 可横滑＋snap 居中。
/// 当前项＝主色描字 w600＋图标同色＋20×2dp 指示条，未选＝textDisabled。
/// 栏高 60dp ＋ safe-area；无角标、无「今天」按钮。跳转逻辑属 M5。
class BottomNavBar extends StatefulWidget {
  const BottomNavBar({
    super.key,
    required this.currentIndex,
    required this.onTapItem,
  });

  final int currentIndex;
  final ValueChanged<int> onTapItem;

  static const items = <_NavItem>[
    _NavItem('计时', Icons.timer_outlined),
    _NavItem('时间轴', Icons.schedule),
    _NavItem('已完成', Icons.task_alt),
    _NavItem('统计', Icons.bar_chart),
    _NavItem('设置', Icons.settings_outlined),
  ];

  @override
  State<BottomNavBar> createState() => _BottomNavBarState();
}

class _NavItem {
  const _NavItem(this.label, this.icon);

  final String label;
  final IconData icon;
}

class _BottomNavBarState extends State<BottomNavBar> {
  static const _settle = Duration(milliseconds: 120);

  final _controller = ScrollController();
  Timer? _settleTimer;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScrollChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _centerCurrent());
  }

  @override
  void didUpdateWidget(BottomNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentIndex != oldWidget.currentIndex) _centerCurrent();
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _controller
      ..removeListener(_onScrollChanged)
      ..dispose();
    super.dispose();
  }

  bool get _ready =>
      _controller.hasClients && _controller.position.hasContentDimensions;

  double _offsetOf(int index) {
    if (!_ready) return 0;
    final viewport = _controller.position.viewportDimension;
    final center = index * AppConstants.bottomNavItemWidth +
        AppConstants.bottomNavItemWidth / 2 -
        viewport / 2;
    return center.clamp(0.0, _controller.position.maxScrollExtent).toDouble();
  }

  /// 当前项居中（D38 snap 口径）
  void _centerCurrent() {
    if (!_ready) return;
    _controller.jumpTo(_offsetOf(widget.currentIndex));
  }

  /// 滚动真正停住（含惯性结束）后才吸附到最近一项
  void _onScrollChanged() {
    _settleTimer?.cancel();
    _settleTimer = Timer(_settle, _snapToNearest);
  }

  void _snapToNearest() {
    if (!_ready) return;
    final viewport = _controller.position.viewportDimension;
    final nearest =
        ((_controller.offset + viewport / 2) / AppConstants.bottomNavItemWidth)
            .round()
            .clamp(0, BottomNavBar.items.length - 1);
    final target = _offsetOf(nearest);
    if ((target - _controller.offset).abs() < 0.5) return;
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final unselected = context.timelineTokens.unselectedText;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ColoredBox(
      color: scheme.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: AppConstants.bottomNavHeight,
            child: ListView.builder(
              controller: _controller,
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: BottomNavBar.items.length,
              itemBuilder: (context, i) {
                final item = BottomNavBar.items[i];
                final selected = i == widget.currentIndex;
                final color = selected ? scheme.primary : unselected;
                return SizedBox(
                  width: AppConstants.bottomNavItemWidth,
                  child: InkWell(
                    onTap: () => widget.onTapItem(i),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Icon(item.icon, size: 17, color: color),
                        const SizedBox(height: 3),
                        Text(
                          item.label,
                          style: (selected
                                  ? AppTextStyles.navLabelSelected
                                  : AppTextStyles.navLabel)
                              .copyWith(color: color),
                        ),
                        const SizedBox(height: 3),
                        // 20×2dp 主色指示条；未选保留占位避免文字跳动
                        SizedBox(
                          width: 20,
                          height: 2,
                          child:
                              selected ? ColoredBox(color: scheme.primary) : null,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          // 60dp 之外的 safe-area 同色填满（D38）
          SizedBox(height: bottomInset),
        ],
      ),
    );
  }
}
