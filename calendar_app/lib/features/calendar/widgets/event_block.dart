import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/drag_provider.dart';
import '../../../providers/events_provider.dart';

/// 记录块（D42 两套配方 ＋ D41/D42 短块降级档位，生效稿 `外观稿/备案5.html`）。
/// 图标默认不画（D46）。
///
/// 手势（§十）：只有一个 `LongPressGestureRecognizer`（200ms）＋一个 tap。
/// tap 必须显式给，否则点块会输给库挂在「整天父层」的 onSlotTap（D49）；
/// 长按同理——块上不接长按，就会被库的长按拖选（约 500ms）抢去弹创建界面。
class EventBlock extends ConsumerWidget {
  const EventBlock({
    super.key,
    required this.event,
    required this.height,
    required this.width,
    this.heightPerMinute = 0,
    this.draggable = true,
    this.onTap,
  });

  final Event event;
  final double height;
  final double width;

  /// 拖拽换算用＝每分钟像素高；`draggable: false` 的副本用不上
  final double heightPerMinute;

  /// 浮层副本为 false：不挂手势，也不受原块压淡影响
  final bool draggable;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = UiScale.minTouchTargetOf(context);
    final canInteract = width >= target && height >= target;
    final showGrip = width >= target && height >= target * 3;
    final visual = _visual(
      context,
      // 三点手柄只在够高的块上出现；浮层副本（draggable: false）只画点不接手势
      grip: showGrip
          ? (draggable
                ? _buildGrip(context, ref)
                : _GripDots(base: Color(event.color)))
          : null,
    );
    if (!draggable) return visual;
    final rangeLabel =
        '${TimeUtils.hhmm(event.startTime)} 至 ${TimeUtils.hhmm(event.endTime)}';
    if (!canInteract) {
      return Semantics(
        label: '${event.title}，$rangeLabel，请从菜单当前日记录操作',
        excludeSemantics: true,
        child: AbsorbPointer(child: visual),
      );
    }

    final isSource = ref.watch(
      dragStateProvider.select((s) => s.isSourceOf(event.id)),
    );
    final notifier = ref.read(dragStateProvider.notifier);

    final showResize = showGrip;

    return Semantics(
      container: true,
      button: true,
      label: '${event.title}，$rangeLabel',
      hint: '点按编辑，长按拖动',
      onTap: onTap,
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        gestures: <Type, GestureRecognizerFactory>{
          TapGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                TapGestureRecognizer.new,
                (TapGestureRecognizer instance) => instance..onTap = onTap,
              ),
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  duration: AppConstants.longPressDragDuration,
                ),
                (LongPressGestureRecognizer instance) => instance
                  ..onLongPressStart = (LongPressStartDetails details) {
                    _beginDrag(context, ref, details.globalPosition.dy);
                  }
                  ..onLongPressMoveUpdate =
                      (LongPressMoveUpdateDetails details) {
                        _moveTo(context, ref, details.globalPosition.dy);
                      }
                  ..onLongPressEnd = (LongPressEndDetails details) {
                    unawaited(notifier.finish());
                  }
                  ..onLongPressCancel = () => notifier.cancelFromLongPress(),
              ),
        },
        child: Opacity(
          // 拖动中的原块压淡，副本由 DragOverlay 画（§8.5）
          opacity: isSource ? AppConstants.dragSourceOpacity : 1,
          child: showResize
              ? SizedBox(
                  width: width,
                  height: height,
                  child: Stack(
                    children: <Widget>[
                      Positioned.fill(
                        child: ExcludeSemantics(child: visual),
                      ),
                      _resizeHandle(context, ref, top: true),
                      _resizeHandle(context, ref, top: false),
                    ],
                  ),
                )
              : ExcludeSemantics(child: visual),
        ),
      ),
    );
  }

  /// 起拖：块矩形＋触点偏移交给 DragNotifier，换算与吸附都在它那一处（§12.1）。
  /// 全局坐标（屏幕）要先除以 UiScale 系数换成子树 dp，才能和块矩形、heightPerMinute 同轴。
  void _beginDrag(
    BuildContext context,
    WidgetRef ref,
    double pointerY, {
    bool grip = false,
  }) {
    final box = context.findRenderObject() as RenderBox;
    final scale = UiScale.factorOf(context);
    ref
        .read(dragStateProvider.notifier)
        .start(
          event: event,
          blockRect:
              UiScale.screenToLocal(context, box.localToGlobal(Offset.zero)) &
              box.size,
          pointerY: pointerY / scale,
          hourHeight: heightPerMinute * 60,
          snapMinutes: ref.read(snapMinutesProvider),
          day: ref.read(currentDateProvider),
          grip: grip,
          disableAnimations: MediaQuery.disableAnimationsOf(context),
        );
  }

  /// 移动同样按屏幕坐标喂入，换算系数与起拖时保持一致
  void _moveTo(BuildContext context, WidgetRef ref, double pointerY) {
    ref
        .read(dragStateProvider.notifier)
        .moveTo(pointerY / UiScale.factorOf(context));
  }

  /// 三点手柄＝按下即起拖（D53），不等 200ms 长按阈值。
  /// 用 Listener 而不是 PanGestureRecognizer：把手内不注册识别器，就不跟时间轴的
  /// 纵向拖动抢竞技场（§十：块上不叠 VerticalDrag）；按下即 isDragging＝true，
  /// 页面据此把 CalendarBody 的滚动锁死，早于位移越过 touch slop。
  Widget _buildGrip(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(dragStateProvider.notifier);
    return Listener(
      key: const Key('blockGrip'),
      behavior: HitTestBehavior.opaque,
      onPointerDown: (PointerDownEvent down) =>
          _beginDrag(context, ref, down.position.dy, grip: true),
      onPointerMove: (PointerMoveEvent move) {
        // 跨日后本块已卸载，但命中路径在按下时就定了，仍会收到 move；
        // 这时跟手由页面级 Listener 接管（§8.4）
        if (!context.mounted) return;
        // 拖动中子树会随 drag 状态重建，Listener 被重新装配；
        // 未起拖时补一次 start，保证不丢手。
        if (!ref.read(dragStateProvider).isSourceOf(event.id)) {
          _beginDrag(context, ref, move.position.dy, grip: true);
        }
        _moveTo(context, ref, move.position.dy);
      },
      onPointerUp: (PointerUpEvent up) => unawaited(notifier.finish()),
      onPointerCancel: (PointerCancelEvent cancel) => notifier.cancel(),
      child: SizedBox(
        width: UiScale.minTouchTargetOf(context),
        height: UiScale.minTouchTargetOf(context),
        child: Center(child: _GripDots(base: Color(event.color))),
      ),
    );
  }

  /// 上下边缘拉伸热区（T11）。用纵向拖拽识别器而不是 Listener：
  /// 只有纵向位移越过 slop 才进 resizing，横向滑屏换日仍由库拿走（§12.3）。
  Widget _resizeHandle(
    BuildContext context,
    WidgetRef ref, {
    required bool top,
  }) {
    final notifier = ref.read(dragStateProvider.notifier);
    return Positioned(
      left: 0,
      right: 0,
      top: top ? 0 : null,
      bottom: top ? null : 0,
      height: UiScale.minTouchTargetOf(context),
      child: Semantics(
        container: true,
        label: top ? '拖动调整开始时间' : '拖动调整结束时间',
        child: GestureDetector(
          key: Key(top ? 'blockResizeTop' : 'blockResizeBottom'),
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onVerticalDragStart: (DragStartDetails details) => _beginResize(
            context,
            ref,
            details.globalPosition.dy,
            topEdge: top,
          ),
          onVerticalDragUpdate: (DragUpdateDetails details) =>
              _moveTo(context, ref, details.globalPosition.dy),
          onVerticalDragEnd: (DragEndDetails details) =>
              unawaited(notifier.finish()),
          onVerticalDragCancel: () => notifier.cancel(),
        ),
      ),
    );
  }

  void _beginResize(
    BuildContext context,
    WidgetRef ref,
    double pointerY, {
    required bool topEdge,
  }) {
    final box = context.findRenderObject() as RenderBox;
    final scale = UiScale.factorOf(context);
    ref
        .read(dragStateProvider.notifier)
        .startResize(
          event: event,
          blockRect:
              UiScale.screenToLocal(context, box.localToGlobal(Offset.zero)) &
              box.size,
          pointerY: pointerY / scale,
          hourHeight: heightPerMinute * 60,
          snapMinutes: ref.read(snapMinutesProvider),
          day: ref.read(currentDateProvider),
          topEdge: topEdge,
          disableAnimations: MediaQuery.disableAnimationsOf(context),
        );
  }

  Widget _visual(BuildContext context, {Widget? grip}) {
    final base = Color(event.color);
    final dark = context.isDark;
    // <17dp＝色条：备案5 的 .ev.sliver 用 box-shadow:none 把左条与环一起关掉
    final isSliver = height < AppConstants.blockTitleOnlyHeight;
    final fill = EventBlockStyle.fill(base, dark: dark, sliver: isSliver);
    final ring = isSliver ? null : EventBlockStyle.ring(base, dark: dark);
    final radius = BorderRadius.circular(_radiusFor(height));

    return Container(
      height: height,
      width: width,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: radius,
        // 亮色 1px 同色 34% 环＝0 blur + 1px spread；暗色不画环（D42）
        boxShadow: <BoxShadow>[
          if (ring != null)
            BoxShadow(color: ring, spreadRadius: AppConstants.blockRingWidth),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (!isSliver)
            _Stripe(
              color: EventBlockStyle.stripe(base, dark: dark),
              radius: radius,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: AppConstants.blockPaddingHorizontal,
                  vertical: _verticalPaddingFor(height),
                ),
                child: _content(context, base, dark),
              ),
            ),
          if (grip != null) Center(child: grip),
        ],
      ),
    );
  }

  static double _radiusFor(double height) =>
      height >= AppConstants.blockRangeHeight
      ? AppConstants.blockRadius
      : height >= AppConstants.blockTitleOnlyHeight
      ? AppConstants.blockRadiusTiny
      : AppConstants.blockRadiusSliver;

  static double _verticalPaddingFor(double height) =>
      height < AppConstants.blockRangeHeight
      ? AppConstants.blockPaddingVerticalTiny
      : AppConstants.blockPaddingVertical;

  Widget _content(BuildContext context, Color base, bool dark) {
    final titleColor = EventBlockStyle.titleColor(base, dark: dark);
    final metaColor = EventBlockStyle.metaColor(base, dark: dark);
    // 块高 <17dp 一律不写字（§9.3 降级档位）
    if (height < AppConstants.blockTitleOnlyHeight) {
      return const SizedBox.shrink();
    }
    if (height < AppConstants.blockRangeHeight) {
      // 17–26.5dp：12sp 标题单行，上下各 1dp 居中（.ev.tiny）
      return Text(
        event.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyles.blockTitleSmall.copyWith(color: titleColor),
      );
    }

    // 备案5 口径＝标题与时长同行（.nm flex:1 1 auto ＋ .du flex:none 靠右），起止另起一行
    final head = Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: <Widget>[
        Expanded(
          child: Text(
            event.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.blockTitle.copyWith(color: titleColor),
          ),
        ),
        const SizedBox(width: AppConstants.blockTextGap),
        Flexible(
          child: Text(
            TimeUtils.durationLabel(event.duration),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.blockMetaBold.copyWith(color: metaColor),
          ),
        ),
      ],
    );
    if (height < AppConstants.blockFullHeight) return head;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[head, _range(metaColor)],
    );
  }

  Widget _range(Color color) => Text(
    _rangeLabel(),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: AppTextStyles.blockMeta.copyWith(color: color),
  );

  String _rangeLabel() {
    final start = TimeUtils.hhmm(event.startTime);
    final end = TimeUtils.hhmm(event.endTime);
    final crossesDay = !TimeUtils.isSameDay(event.startTime, event.endTime);
    return crossesDay ? '$start – 次日 $end' : '$start – $end';
  }
}

/// 3dp 实色左条。备案5 的 CSS 口径是 `inset box-shadow`；Flutter 的 BoxShadow
/// 画在 background 之下（实心底会把它整条盖掉），故用裁圆角的子层实现同一观感，
/// 依然不用 border＋伪元素那套（D42）。
class _Stripe extends StatelessWidget {
  const _Stripe({
    required this.color,
    required this.radius,
    required this.child,
  });

  final Color color;
  final BorderRadius radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: AppConstants.blockStripeWidth,
          child: ClipRRect(
            borderRadius: radius,
            child: ColoredBox(color: color),
          ),
        ),
        child,
      ],
    );
  }
}

/// 块中三点手柄的皮：3dp 圆点×3，间距 3dp（D53，备案5 未画，尺寸见 AppConstants）。
class _GripDots extends StatelessWidget {
  const _GripDots({required this.base});

  final Color base;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: List<Widget>.generate(
      3,
      (i) => Padding(
        padding: EdgeInsets.only(bottom: i == 2 ? 0 : AppConstants.gripDotGap),
        child: Container(
          width: AppConstants.gripDotSize,
          height: AppConstants.gripDotSize,
          decoration: BoxDecoration(
            color: EventBlockStyle.grip(base, dark: context.isDark),
            shape: BoxShape.circle,
          ),
        ),
      ),
    ),
  );
}

/// 亮／暗两套配方（D42 / §9.3）
class EventBlockStyle {
  const EventBlockStyle._();

  static Color fill(Color base, {required bool dark, bool sliver = false}) =>
      dark
      ? AppColors.darkFillFor(base)
      : Color.lerp(
          Colors.white,
          base,
          sliver ? AppConstants.blockSliverFill : AppConstants.blockLightFill,
        )!;

  static Color? ring(Color base, {required bool dark}) =>
      dark ? null : Color.lerp(Colors.white, base, AppConstants.blockLightRing);

  static Color stripe(Color base, {required bool dark}) => dark
      ? Colors.white.withValues(alpha: AppConstants.blockDarkStripeAlpha)
      : base;

  /// 三点手柄：暗色沿用左条的白 .6，亮色把本色压亮一档才压得住 16% 的浅底
  static Color grip(Color base, {required bool dark}) => dark
      ? Colors.white.withValues(alpha: AppConstants.blockDarkStripeAlpha)
      : Color.lerp(Colors.white, base, AppConstants.blockGripLightMix)!;

  static Color titleColor(Color base, {required bool dark}) =>
      dark ? AppColors.onPrimary : AppColors.textPrimary;

  static Color metaColor(Color base, {required bool dark}) =>
      dark ? AppColors.onPrimary : AppColors.eventTimeText;
}
