import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../data/models/event_model.dart';
import '../../../data/models/item_meta_model.dart';
import '../../../providers/drag_provider.dart';
import '../../../providers/event_axis_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/item_meta_provider.dart';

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
    final meta = draggable
        ? ref.watch(
            itemMetaProvider.select(
              (s) => s.metaFor(ItemRef.forEvent(event.id)),
            ),
          )
        : ItemMeta.empty;
    final isDone =
        draggable &&
        ref.watch(
          eventAxisProvider.select((s) => s.doneEventIds.contains(event.id)),
        );
    final triggerTitle = draggable
        ? ref.watch(
            dayTriggerTitleMapProvider(
              formatAxisDateKey(event.startTime),
            ).select((map) => map[event.id]),
          )
        : null;
    final visual = _visual(
      context,
      meta,
      isDone: isDone,
      triggerTitle: triggerTitle,
    );
    if (!draggable) return visual;
    final rangeLabel =
        '${TimeUtils.hhmm(event.startTime)} 至 ${TimeUtils.hhmm(event.endTime)}';

    final isSource = ref.watch(
      dragStateProvider.select((s) => s.isSourceOf(event.id)),
    );
    final notifier = ref.read(dragStateProvider.notifier);

    final Widget blockBody = ExcludeSemantics(child: visual);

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
        // 仅在真正处于拖拽源状态时才套 Opacity，静态态省去全部 RenderOpacity 节点
        child: isSource
            ? Opacity(
                opacity: AppConstants.dragSourceOpacity,
                child: blockBody,
              )
            : blockBody,
      ),
    );
  }

  /// 起拖：块矩形＋触点偏移交给 DragNotifier，换算与吸附都在它那一处（§12.1）。
  /// 全局坐标（屏幕）要先除以 UiScale 系数换成子树 dp，才能和块矩形、heightPerMinute 同轴。
  void _beginDrag(BuildContext context, WidgetRef ref, double pointerY) {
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
          disableAnimations: MediaQuery.disableAnimationsOf(context),
        );
  }

  /// 移动同样按屏幕坐标喂入，换算系数与起拖时保持一致
  void _moveTo(BuildContext context, WidgetRef ref, double pointerY) {
    ref
        .read(dragStateProvider.notifier)
        .moveTo(pointerY / UiScale.factorOf(context));
  }

  Widget _visual(
    BuildContext context,
    ItemMeta meta, {
    bool isDone = false,
    String? triggerTitle,
  }) {
    final base = Color(event.color);
    final dark = context.isDark;
    final textScale = math.max(1.0, UiScale.textScaleOf(context));
    final titleOnlyHeight = AppConstants.blockTitleOnlyHeight * textScale;
    final rangeHeight = AppConstants.blockRangeHeight * textScale;
    final fullHeight = AppConstants.blockFullHeight * textScale;
    // <17dp（按当前字号倍率等比放大）＝色条：不画左条与外环
    final isSliver = height < titleOnlyHeight;
    final rawFill = EventBlockStyle.fill(base, dark: dark, sliver: isSliver);
    final rawStripe = EventBlockStyle.stripe(base, dark: dark);
    // 已完成块直接调淡各色值 alpha 替代整块 Opacity(0.58)，彻底消灭每块 1 次 GPU 离屏 saveLayer。
    final fill = isDone ? rawFill.withValues(alpha: rawFill.a * 0.58) : rawFill;
    final stripeColor = isDone
        ? rawStripe.withValues(alpha: rawStripe.a * 0.58)
        : rawStripe;
    final radius = BorderRadius.circular(
      _radiusFor(
        height,
        titleOnlyHeight: titleOnlyHeight,
        rangeHeight: rangeHeight,
      ),
    );
    final vPadding = _verticalPaddingFor(height, rangeHeight: rangeHeight);

    return Container(
      height: height,
      width: width,
      decoration: BoxDecoration(color: fill, borderRadius: radius),
      clipBehavior: Clip.antiAlias,
      child: isSliver
          ? const SizedBox.expand()
          : _Stripe(
              color: stripeColor,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  AppConstants.blockPaddingHorizontal +
                      AppConstants.blockStripeWidth -
                      1,
                  vPadding,
                  AppConstants.blockPaddingHorizontal,
                  vPadding,
                ),
                child: _content(
                  context,
                  base,
                  dark,
                  meta,
                  titleOnlyHeight: titleOnlyHeight,
                  rangeHeight: rangeHeight,
                  fullHeight: fullHeight,
                  isDone: isDone,
                  triggerTitle: triggerTitle,
                ),
              ),
            ),
    );
  }

  static double _radiusFor(
    double height, {
    required double titleOnlyHeight,
    required double rangeHeight,
  }) => height >= rangeHeight
      ? AppConstants.blockRadius
      : height >= titleOnlyHeight
      ? AppConstants.blockRadiusTiny
      : AppConstants.blockRadiusSliver;

  static double _verticalPaddingFor(
    double height, {
    required double rangeHeight,
  }) => height < rangeHeight
      ? AppConstants.blockPaddingVerticalTiny
      : AppConstants.blockPaddingVertical;

  Widget _content(
    BuildContext context,
    Color base,
    bool dark,
    ItemMeta meta, {
    required double titleOnlyHeight,
    required double rangeHeight,
    required double fullHeight,
    bool isDone = false,
    String? triggerTitle,
  }) {
    final rawTitleColor = EventBlockStyle.titleColor(base, dark: dark);
    final rawMetaColor = EventBlockStyle.metaColor(base, dark: dark);
    final titleColor = isDone
        ? rawTitleColor.withValues(alpha: rawTitleColor.a * 0.58)
        : rawTitleColor;
    final metaColor = isDone
        ? rawMetaColor.withValues(alpha: rawMetaColor.a * 0.58)
        : rawMetaColor;
    final titleDecoration = isDone ? TextDecoration.lineThrough : null;
    // 块高 < titleOnlyHeight 一律不写字（§9.3 降级档位）
    if (height < titleOnlyHeight) {
      return const SizedBox.shrink();
    }
    if (height < rangeHeight) {
      // 17–26.5dp：12sp 标题单行，上下各 1dp 居中（.ev.tiny）
      return Row(
        children: <Widget>[
          if (isDone) ...<Widget>[
            Icon(Icons.check_circle_rounded, size: 11, color: titleColor),
            const SizedBox(width: 3),
          ],
          Expanded(
            child: Text(
              event.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.blockTitleSmall.copyWith(
                color: titleColor,
                decoration: titleDecoration,
                decorationColor: titleColor,
              ),
            ),
          ),
        ],
      );
    }

    // 备案5 口径＝标题与时长同行（.nm flex:1 1 auto ＋ .du flex:none 靠右），起止另起一行
    final head = Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: <Widget>[
        if (isDone) ...<Widget>[
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Icon(
              Icons.check_circle_rounded,
              size: 13,
              color: titleColor,
            ),
          ),
        ] else if (meta.priority.isImportant &&
            meta.priority.accentColor != null) ...<Widget>[
          if (dark)
            Container(
              width: 15,
              height: 15,
              margin: const EdgeInsets.only(right: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Icon(
                meta.priority.flagIcon,
                size: 11,
                color: meta.priority.accentColor!,
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: 3),
              child: Icon(
                meta.priority.flagIcon,
                size: 12,
                color: meta.priority.accentColor!,
              ),
            ),
        ],
        Expanded(
          child: Text(
            event.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.blockTitle.copyWith(
              color: titleColor,
              decoration: titleDecoration,
              decorationColor: titleColor,
            ),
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
    if (height < fullHeight) return head;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[head, _range(metaColor, meta, triggerTitle: triggerTitle)],
    );
  }

  Widget _range(Color color, ItemMeta meta, {String? triggerTitle}) {
    final badges = <String>[
      if (triggerTitle != null && triggerTitle.isNotEmpty) '⚡$triggerTitle',
      if (meta.repeatRule != RepeatRule.none) meta.repeatRule.label,
      if (meta.reminder != ReminderOption.none) meta.reminder.label,
      if (meta.tags.isNotEmpty) '#${meta.tags.first}',
      if (meta.links.isNotEmpty || meta.imagePaths.isNotEmpty) '附件',
    ];
    final suffix = badges.isEmpty ? '' : ' · ${badges.join(' · ')}';
    return Text(
      '${_rangeLabel()}$suffix',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyles.blockMeta.copyWith(color: color),
    );
  }

  String _rangeLabel() {
    final start = TimeUtils.hhmm(event.startTime);
    final end = TimeUtils.hhmm(event.endTime);
    final crossesDay = !TimeUtils.isSameDay(event.startTime, event.endTime);
    return crossesDay ? '$start – 次日 $end' : '$start – $end';
  }
}

/// 3dp 实色左条：外层容器已设圆角抗锯齿裁剪，此处省略重复 `ClipRRect` 以免双层裁剪开销。
class _Stripe extends StatelessWidget {
  const _Stripe({required this.color, required this.child});

  final Color color;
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
          child: ColoredBox(color: color),
        ),
        child,
      ],
    );
  }
}

/// 亮／暗两套配方（D42 / §9.3）
class EventBlockStyle {
  const EventBlockStyle._();

  static Color fill(Color base, {required bool dark, bool sliver = false}) {
    if (dark) return AppColors.darkFillFor(base);
    if (sliver) {
      return Color.lerp(Colors.white, base, AppConstants.blockSliverFill)!;
    }
    return AppColors.lightFillFor(base);
  }

  static Color? ring(Color base, {required bool dark}) => null;

  static Color selectedBorder(Color base, {required bool dark}) =>
      AppColors.selectedBorderFor(base, dark: dark);

  static Color stripe(Color base, {required bool dark}) {
    if (dark) {
      return Colors.white.withValues(alpha: AppConstants.blockDarkStripeAlpha);
    }
    return base.toARGB32() == 0xFF4A90D9 ? AppColors.primary : base;
  }

  static Color titleColor(Color base, {required bool dark}) {
    if (dark) return AppColors.onPrimary;
    final argb = base.toARGB32();
    return (argb == 0xFF4A90D9 || argb == 0xFF1A73E8)
        ? AppColors.timelineBlueTitle
        : AppColors.textPrimary;
  }

  static Color metaColor(Color base, {required bool dark}) =>
      dark ? AppColors.onPrimary : AppColors.eventTimeText;
}
