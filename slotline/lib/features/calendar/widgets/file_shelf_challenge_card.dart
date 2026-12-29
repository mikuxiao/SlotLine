import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/file_shelf_models.dart';
import '../../../data/models/item_meta_model.dart';
import 'checkin_stats_sheet.dart';
import 'progress_overview_card.dart';

/// 文件栏顶部「今日挑战」面板：
/// - 视觉风格与时间轴 [ProgressOverviewCard] 同源（浅灰底上的纯白 16dp 圆角卡 + 1dp 轻边框 + 渐变进度环）；
/// - 跨目录全局展示当天挑入的挑战待办，按所属文件夹路径归组为迷你目录树，同路径下待办以圆角树枝连线收拢；
/// - 路径头支持直接点击跳转进入对应文件夹，当前所在目录自动轻高亮提示；收起态保留一行横向路径快捷条；
/// - 支持在拖拽待办时自动亮起投放反馈，直接松手加入今日挑战。
class FileShelfChallengeCard extends StatelessWidget {
  const FileShelfChallengeCard({
    super.key,
    required this.shelfState,
    required this.challengeTodos,
    this.date,
    this.currentFolderId,
    required this.collapsed,
    required this.isDraggingTodo,
    required this.isHoveringDrop,
    required this.draggingAlreadyInChallenge,
    this.draggingTitle,
    required this.onToggleCollapsed,
    required this.onToggleTodoDone,
    required this.onTapTodo,
    required this.onRemoveChallenge,
    this.onTapFolderPath,
    this.onTapCategory,
    this.onClearFolder,
    this.onTapNotes,
    this.hasDirectoryNotes = false,
    this.filterPriority,
    this.filterTag,
    this.onClearPriorityFilter,
    this.onClearTagFilter,
    this.deckColorStyle = DeckColorStyle.sidebarClassic,
  });

  final FileShelfState shelfState;
  final List<ShelfTodo> challengeTodos;
  final DateTime? date;
  final String? currentFolderId;
  final bool collapsed;
  final bool isDraggingTodo;
  final bool isHoveringDrop;
  final bool draggingAlreadyInChallenge;
  final String? draggingTitle;
  final VoidCallback onToggleCollapsed;
  final ValueChanged<ShelfTodo> onToggleTodoDone;
  final ValueChanged<ShelfTodo> onTapTodo;
  final ValueChanged<ShelfTodo> onRemoveChallenge;
  final ValueChanged<String?>? onTapFolderPath;
  final VoidCallback? onTapCategory;
  final VoidCallback? onClearFolder;
  final VoidCallback? onTapNotes;
  final bool hasDirectoryNotes;
  final ItemPriority? filterPriority;
  final String? filterTag;
  final VoidCallback? onClearPriorityFilter;
  final VoidCallback? onClearTagFilter;
  final DeckColorStyle deckColorStyle;

  @override
  Widget build(BuildContext context) {
    final total = challengeTodos.length;
    var done = 0;
    for (final t in challengeTodos) {
      if (t.done) done++;
    }
    final allDone = total > 0 && done == total;
    final ringProgress = total == 0 ? 0.0 : (done / total).clamp(0.0, 1.0);
    final pathGroups = date != null
        ? shelfState.challengePathGroupsForDate(date!)
        : shelfState.groupChallengeTodosByPath(challengeTodos);
    final normalizedCurrentFolderId = shelfState
        .folderById(currentFolderId)
        ?.id;

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.timelineTokens;
    final dark = context.isDark;

    final success = dark ? const Color(0xFF34D399) : const Color(0xFF059669);
    final ringColor = allDone ? success : scheme.primary;
    final trackColor = dark
        ? scheme.surfaceContainerHighest
        : const Color(0xFFEBEEF3);
    final ringGradientColors = allDone
        ? (dark
              ? const <Color>[Color(0xFF6EE7B7), Color(0xFF10B981)]
              : const <Color>[Color(0xFF34D399), Color(0xFF0B8A56)])
        : null;
    final ringPrimaryText = done > 0
        ? (dark ? scheme.onSurface : AppColors.titleDark)
        : tokens.axisLabel;

    final baseCardBg = dark ? scheme.surfaceContainerLow : AppColors.cardSurface;
    final cardBg = isHoveringDrop
        ? (dark
              ? Color.alphaBlend(
                  scheme.primary.withValues(alpha: 0.16),
                  baseCardBg,
                )
              : const Color(0xFFF0F6FF))
        : baseCardBg;
    final cardBorder = isHoveringDrop
        ? scheme.primary
        : (isDraggingTodo
              ? scheme.primary.withValues(alpha: 0.45)
              : (dark
                    ? scheme.outlineVariant.withValues(alpha: 0.45)
                    : const Color(0xFFE6EAF0)));

    final statsBg = dark
        ? AppColors.primaryDarkTheme.withValues(alpha: 0.22)
        : AppColors.primaryContainer;
    final statsBorder = dark
        ? AppColors.primaryDarkTheme.withValues(alpha: 0.40)
        : const Color(0xFFD2E3FC);
    final statsFg = dark
        ? AppColors.primaryDarkTheme
        : AppColors.onPrimaryContainer;

    final pillBg = dark ? scheme.surfaceContainerHigh : const Color(0xFFF3F6FA);
    final pillBorder = dark ? scheme.outlineVariant : const Color(0xFFE2E8F0);
    final pillFg = dark ? scheme.onSurface : AppColors.textPrimary;

    final currentFolder = shelfState.folderById(normalizedCurrentFolderId);
    final activeFolderVisual = currentFolder == null
        ? null
        : AppColors.resolveDeckVisual(
            style: deckColorStyle,
            accent: Color(currentFolder.colorArgb),
            dark: dark,
            selected: false,
            scheme: scheme,
          );
    final notesBg = hasDirectoryNotes
        ? (dark
              ? const Color(0xFFF59E0B).withValues(alpha: 0.20)
              : const Color(0xFFFEF3C7))
        : pillBg;
    final notesBorder = hasDirectoryNotes
        ? (dark
              ? const Color(0xFFF59E0B).withValues(alpha: 0.42)
              : const Color(0xFFFCD34D))
        : pillBorder;
    final notesFg = hasDirectoryNotes
        ? (dark ? const Color(0xFFFBBF24) : const Color(0xFFB45309))
        : pillFg;

    final ringStatusText = total == 0
        ? '待加入'
        : (allDone ? '已达成' : '未达成');
    final headlineText = allDone ? '今日挑战已达成' : '今日挑战';
    final headlineColor = allDone
        ? success
        : (dark ? scheme.onSurface : AppColors.titleDark);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppConstants.lg,
        AppConstants.md,
        AppConstants.lg,
        AppConstants.sm,
      ),
      child: DecoratedBox(
        key: const Key('fileShelfChallengeCard'),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(16.0),
          border: Border.all(
            color: cardBorder,
            width: isHoveringDrop ? 2.0 : 1.0,
          ),
          boxShadow: (!dark && isHoveringDrop)
              ? const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x141A73E8),
                    blurRadius: 12,
                    offset: Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 250;
            final ringSize = compact ? 54.0 : 68.0;
            final hPad = compact ? 12.0 : 16.0;
            final vPad = compact ? 12.0 : 16.0;
            final gap = compact ? 10.0 : 16.0;

            final ringCenter = Center(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: <Widget>[
                          Text(
                            '$done',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              fontSize: 20,
                              height: 1.0,
                              color: ringPrimaryText,
                              fontFeatures: AppTextStyles.tabularFigures,
                            ),
                          ),
                          const SizedBox(width: 1),
                          Text(
                            '/$total',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                              height: 1.0,
                              color: tokens.axisLabel.withValues(alpha: 0.85),
                              fontFeatures: AppTextStyles.tabularFigures,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        ringStatusText,
                        maxLines: 1,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w500,
                          fontSize: 10,
                          height: 1.1,
                          color: allDone
                              ? success
                              : tokens.axisLabel.withValues(alpha: 0.82),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );

            return Padding(
              padding: EdgeInsets.fromLTRB(hPad, vPad, hPad, vPad),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      RepaintBoundary(
                        child: SizedBox(
                          key: const Key('fileShelfChallengeRing'),
                          width: ringSize,
                          height: ringSize,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: ringProgress),
                            duration: AppMotion.resolve(
                              context,
                              AppMotion.medium,
                            ),
                            curve: AppMotion.emphasized,
                            child: ringCenter,
                            builder: (context, value, child) => CustomPaint(
                              painter: ProgressRingPainter(
                                progress: value,
                                color: ringColor,
                                trackColor: trackColor,
                                strokeWidth: compact ? 5.5 : 6.5,
                                gradientColors: ringGradientColors,
                              ),
                              child: child,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(width: gap),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              headlineText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontSize: compact ? 15.5 : 17.5,
                                fontWeight: FontWeight.w800,
                                height: 1.2,
                                color: headlineColor,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: <Widget>[
                                Material(
                                  key: const Key('fileShelfChallengeStatsBtn'),
                                  color: statsBg,
                                  shape: StadiumBorder(
                                    side: BorderSide(
                                      color: statsBorder,
                                      width: 1.0,
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () {
                                      unawaited(
                                        HapticFeedback.selectionClick(),
                                      );
                                      unawaited(showCheckinStatsSheet(context));
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 11,
                                        vertical: 5.5,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: <Widget>[
                                          Icon(
                                            Icons.bar_chart_rounded,
                                            size: 14,
                                            color: statsFg,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            '统计',
                                            maxLines: 1,
                                            style: theme.textTheme.labelMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: statsFg,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                if (onTapCategory != null)
                                  if (currentFolder != null &&
                                      activeFolderVisual != null)
                                    Material(
                                      key: const Key(
                                        'fileShelfCategoryPillBtn',
                                      ),
                                      color: activeFolderVisual.fill,
                                      shape: StadiumBorder(
                                        side: BorderSide(
                                          color:
                                              activeFolderVisual.borderWidth > 0
                                              ? activeFolderVisual.border
                                              : activeFolderVisual.textColor
                                                    .withValues(
                                                      alpha: dark ? 0.28 : 0.16,
                                                    ),
                                          width:
                                              activeFolderVisual.borderWidth > 0
                                              ? activeFolderVisual.borderWidth
                                              : 1.0,
                                        ),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: <Widget>[
                                          InkWell(
                                            onTap: () {
                                              unawaited(
                                                HapticFeedback.selectionClick(),
                                              );
                                              onTapCategory!();
                                            },
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    10,
                                                    5.5,
                                                    6,
                                                    5.5,
                                                  ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: <Widget>[
                                                  Icon(
                                                    Icons.folder_rounded,
                                                    size: 14,
                                                    color: activeFolderVisual
                                                        .iconColor,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  ConstrainedBox(
                                                    constraints:
                                                        const BoxConstraints(
                                                          maxWidth: 104,
                                                        ),
                                                    child: Text(
                                                      currentFolder.name,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: theme
                                                          .textTheme
                                                          .labelMedium
                                                          ?.copyWith(
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            color:
                                                                activeFolderVisual
                                                                    .textColor,
                                                          ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                          if (onClearFolder != null) ...<Widget>[
                                            Container(
                                              width: 1,
                                              height: 11,
                                              color: activeFolderVisual
                                                  .textColor
                                                  .withValues(alpha: 0.22),
                                            ),
                                            Tooltip(
                                              message: '返回全部目录',
                                              child: InkWell(
                                                key: const Key(
                                                  'fileShelfCategoryClearBtn',
                                                ),
                                                onTap: () {
                                                  unawaited(
                                                    HapticFeedback.selectionClick(),
                                                  );
                                                  onClearFolder!();
                                                },
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.fromLTRB(
                                                        5,
                                                        5.5,
                                                        8,
                                                        5.5,
                                                      ),
                                                  child: Icon(
                                                    Icons.close_rounded,
                                                    size: 13.5,
                                                    color: activeFolderVisual
                                                        .textColor
                                                        .withValues(
                                                          alpha: 0.85,
                                                        ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    )
                                  else
                                    Material(
                                      key: const Key(
                                        'fileShelfCategoryPillBtn',
                                      ),
                                      color: pillBg,
                                      shape: StadiumBorder(
                                        side: BorderSide(
                                          color: pillBorder,
                                          width: 1.0,
                                        ),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: InkWell(
                                        onTap: () {
                                          unawaited(
                                            HapticFeedback.selectionClick(),
                                          );
                                          onTapCategory!();
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 11,
                                            vertical: 5.5,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: <Widget>[
                                              Icon(
                                                Icons.layers_outlined,
                                                size: 14,
                                                color: pillFg,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                '分类',
                                                maxLines: 1,
                                                style: theme
                                                    .textTheme
                                                    .labelMedium
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: pillFg,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                if (onTapNotes != null)
                                  Material(
                                    key: const Key('fileShelfNotesPillBtn'),
                                    color: notesBg,
                                    shape: StadiumBorder(
                                      side: BorderSide(
                                        color: notesBorder,
                                        width: 1.0,
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: () {
                                        unawaited(
                                          HapticFeedback.selectionClick(),
                                        );
                                        onTapNotes!();
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 11,
                                          vertical: 5.5,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Icon(
                                              hasDirectoryNotes
                                                  ? Icons.sticky_note_2_rounded
                                                  : Icons
                                                        .sticky_note_2_outlined,
                                              size: 14,
                                              color: notesFg,
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              '备注',
                                              maxLines: 1,
                                              style: theme.textTheme.labelMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                    color: notesFg,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                if (filterPriority != null)
                                  _buildActiveFilterPill(
                                    context: context,
                                    pillKey: const Key(
                                      'fileShelfActivePriorityFilterPill',
                                    ),
                                    icon: filterPriority!.flagIcon,
                                    label: filterPriority!.label,
                                    accent:
                                        filterPriority!.accentColor ??
                                        scheme.primary,
                                    dark: dark,
                                    onTap: onTapCategory,
                                    onClear: onClearPriorityFilter,
                                  ),
                                if (filterTag != null && filterTag!.isNotEmpty)
                                  _buildActiveFilterPill(
                                    context: context,
                                    pillKey: const Key(
                                      'fileShelfActiveTagFilterPill',
                                    ),
                                    icon: Icons.tag_rounded,
                                    label: filterTag!,
                                    accent: scheme.primary,
                                    dark: dark,
                                    onTap: onTapCategory,
                                    onClear: onClearTagFilter,
                                  ),
                                if (total > 0)
                                  Material(
                                    key: const Key(
                                      'fileShelfChallengeToggleBtn',
                                    ),
                                    color: pillBg,
                                    shape: StadiumBorder(
                                      side: BorderSide(
                                        color: pillBorder,
                                        width: 1.0,
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: () {
                                        unawaited(
                                          HapticFeedback.selectionClick(),
                                        );
                                        onToggleCollapsed();
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          10,
                                          5.5,
                                          8,
                                          5.5,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Text(
                                              collapsed ? '展开 $total' : '收起',
                                              maxLines: 1,
                                              style: theme.textTheme.labelMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                    color: pillFg,
                                                    fontFeatures: AppTextStyles
                                                        .tabularFigures,
                                                  ),
                                            ),
                                            const SizedBox(width: 2),
                                            Icon(
                                              collapsed
                                                  ? Icons
                                                        .keyboard_arrow_down_rounded
                                                  : Icons
                                                        .keyboard_arrow_up_rounded,
                                              size: 15,
                                              color: tokens.axisLabel,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (isDraggingTodo) ...<Widget>[
                    const SizedBox(height: 12),
                    _buildDropHintStrip(
                      context: context,
                      scheme: scheme,
                      dark: dark,
                    ),
                  ],
                  if (pathGroups.isNotEmpty && collapsed) ...<Widget>[
                    const SizedBox(height: 10),
                    _CollapsedChallengePathStrip(
                      groups: pathGroups,
                      currentFolderId: normalizedCurrentFolderId,
                      successColor: success,
                      onTapFolderPath: onTapFolderPath,
                    ),
                  ],
                  if (pathGroups.isNotEmpty && !collapsed) ...<Widget>[
                    Padding(
                      padding: const EdgeInsets.only(top: 12, bottom: 8),
                      child: Divider(
                        height: 1,
                        thickness: 1,
                        color: dark
                            ? scheme.outlineVariant.withValues(alpha: 0.35)
                            : const Color(0xFFEDF0F5),
                      ),
                    ),
                    for (int i = 0; i < pathGroups.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(height: 8),
                      _ChallengePathGroupBlock(
                        group: pathGroups[i],
                        isCurrentFolder:
                            pathGroups[i].folderId == normalizedCurrentFolderId,
                        compact: compact,
                        successColor: success,
                        onTapFolderPath: onTapFolderPath,
                        onToggleTodoDone: onToggleTodoDone,
                        onTapTodo: onTapTodo,
                        onRemoveChallenge: onRemoveChallenge,
                      ),
                    ],
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildDropHintStrip({
    required BuildContext context,
    required ColorScheme scheme,
    required bool dark,
  }) {
    final theme = Theme.of(context);
    final bg = isHoveringDrop
        ? (dark
              ? scheme.primary.withValues(alpha: 0.24)
              : AppColors.primaryContainer)
        : (dark
              ? scheme.primary.withValues(alpha: 0.12)
              : const Color(0xFFF3F7FE));
    final fg = isHoveringDrop
        ? (dark ? scheme.primary : AppColors.onPrimaryContainer)
        : scheme.primary;
    final label = draggingAlreadyInChallenge
        ? (isHoveringDrop
              ? (draggingTitle != null
                    ? '「$draggingTitle」已在今日挑战中'
                    : '已在今日挑战中')
              : '该待办已在今日挑战中')
        : (isHoveringDrop ? '松手加入今日挑战' : '拖到这里加入今日挑战');

    return Container(
      key: const Key('fileShelfChallengeDropStrip'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: scheme.primary.withValues(alpha: isHoveringDrop ? 0.55 : 0.25),
          width: 1.0,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.max,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(
            draggingAlreadyInChallenge
                ? Icons.check_circle_outline_rounded
                : (isHoveringDrop
                      ? Icons.add_task_rounded
                      : Icons.flag_outlined),
            size: 16,
            color: fg,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveFilterPill({
    required BuildContext context,
    required Key pillKey,
    required IconData icon,
    required String label,
    required Color accent,
    required bool dark,
    VoidCallback? onTap,
    VoidCallback? onClear,
  }) {
    final theme = Theme.of(context);
    final bg = dark
        ? accent.withValues(alpha: 0.20)
        : Color.lerp(Colors.white, accent, 0.14)!;
    final border = accent.withValues(alpha: dark ? 0.42 : 0.34);
    final fg = dark ? accent : Color.lerp(accent, Colors.black, 0.22)!;

    return Material(
      key: pillKey,
      color: bg,
      shape: StadiumBorder(side: BorderSide(color: border, width: 1.0)),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          InkWell(
            onTap: onTap == null
                ? null
                : () {
                    unawaited(HapticFeedback.selectionClick());
                    onTap();
                  },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(9, 5.5, 6, 5.5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(icon, size: 13.5, color: fg),
                  const SizedBox(width: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 92),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (onClear != null) ...<Widget>[
            Container(
              width: 1,
              height: 11,
              color: fg.withValues(alpha: 0.22),
            ),
            InkWell(
              onTap: () {
                unawaited(HapticFeedback.selectionClick());
                onClear();
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(5, 5.5, 8, 5.5),
                child: Icon(
                  Icons.close_rounded,
                  size: 13.5,
                  color: fg.withValues(alpha: 0.85),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 解析路径图标与徽标背景色（与文件栏文件夹卡片配色同源）。
({Color iconColor, Color iconBg, IconData iconData}) _resolvePathIconStyle({
  required ChallengePathGroup group,
  required Color successColor,
  required ColorScheme scheme,
  required bool dark,
}) {
  final leaf = group.leafFolder;
  if (leaf == null) {
    final fg = group.allDone
        ? successColor
        : (dark ? scheme.primary : AppColors.primary);
    final bg = group.allDone
        ? successColor.withValues(alpha: dark ? 0.20 : 0.12)
        : (dark ? scheme.primary.withValues(alpha: 0.18) : AppColors.primaryContainer);
    return (iconColor: fg, iconBg: bg, iconData: Icons.home_outlined);
  }

  if (group.allDone) {
    return (
      iconColor: successColor,
      iconBg: successColor.withValues(alpha: dark ? 0.20 : 0.12),
      iconData: Icons.folder_copy_rounded,
    );
  }

  final rawColor = Color(leaf.colorArgb);
  final isDefaultBlue =
      leaf.colorArgb == 0xFF4A90D9 || leaf.colorArgb == 0xFF1A73E8;
  final iconColor = isDefaultBlue && !dark ? AppColors.primary : rawColor;
  final iconBg = isDefaultBlue && !dark
      ? AppColors.primaryContainer
      : (dark
            ? rawColor.withValues(alpha: 0.22)
            : Color.lerp(Colors.white, rawColor, 0.14)!);
  return (iconColor: iconColor, iconBg: iconBg, iconData: Icons.folder_rounded);
}

/// 收起态横向路径快捷条：不展开面板也能一眼看出今日挑战涉及哪些路径，并可一键跳转。
class _CollapsedChallengePathStrip extends StatelessWidget {
  const _CollapsedChallengePathStrip({
    required this.groups,
    required this.currentFolderId,
    required this.successColor,
    required this.onTapFolderPath,
  });

  final List<ChallengePathGroup> groups;
  final String? currentFolderId;
  final Color successColor;
  final ValueChanged<String?>? onTapFolderPath;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.timelineTokens;
    final dark = context.isDark;

    return SingleChildScrollView(
      key: const Key('fileShelfChallengeCollapsedPaths'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: <Widget>[
          for (int i = 0; i < groups.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 6),
            () {
              final group = groups[i];
              final isCurrent = group.folderId == currentFolderId;
              final canNavigate = onTapFolderPath != null && !isCurrent;
              final iconStyle = _resolvePathIconStyle(
                group: group,
                successColor: successColor,
                scheme: scheme,
                dark: dark,
              );
              final bg = isCurrent
                  ? (dark
                        ? scheme.primary.withValues(alpha: 0.18)
                        : AppColors.primaryContainer.withValues(alpha: 0.72))
                  : (dark
                        ? scheme.surfaceContainerHigh
                        : const Color(0xFFF5F7FA));
              final borderColor = isCurrent
                  ? (dark
                        ? scheme.primary.withValues(alpha: 0.45)
                        : const Color(0xFFC6DCFC))
                  : (dark
                        ? scheme.outlineVariant.withValues(alpha: 0.35)
                        : const Color(0xFFE6EAF0));
              final labelColor = isCurrent
                  ? (dark ? scheme.primary : AppColors.onPrimaryContainer)
                  : (group.allDone
                        ? (dark
                              ? scheme.onSurfaceVariant.withValues(alpha: 0.7)
                              : AppColors.textMuted)
                        : (dark ? scheme.onSurface : AppColors.textPrimary));

              return Tooltip(
                message: isCurrent ? '当前所在文件夹' : '跳转到 ${group.pathLabel}',
                child: Material(
                  key: ValueKey<String>(
                    'challengePathChip-${group.folderId ?? 'root'}',
                  ),
                  color: bg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                    side: BorderSide(color: borderColor, width: 1.0),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: canNavigate
                        ? () {
                            unawaited(HapticFeedback.selectionClick());
                            onTapFolderPath!(group.folderId);
                          }
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            iconStyle.iconData,
                            size: 13,
                            color: iconStyle.iconColor,
                          ),
                          const SizedBox(width: 5),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 164),
                            child: Text(
                              group.pathLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 11.5,
                                fontWeight: isCurrent
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: labelColor,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '${group.doneCount}/${group.totalCount}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: group.allDone
                                  ? successColor
                                  : tokens.axisLabel,
                              fontFeatures: AppTextStyles.tabularFigures,
                            ),
                          ),
                          if (canNavigate) ...<Widget>[
                            const SizedBox(width: 2),
                            Icon(
                              Icons.north_east_rounded,
                              size: 11.5,
                              color: tokens.axisLabel.withValues(alpha: 0.8),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }(),
          ],
        ],
      ),
    );
  }
}

/// 单个文件夹路径归组块：顶部可点击路径头 + 下方圆角树枝连线串联的待办子项。
class _ChallengePathGroupBlock extends StatelessWidget {
  const _ChallengePathGroupBlock({
    required this.group,
    required this.isCurrentFolder,
    required this.compact,
    required this.successColor,
    required this.onTapFolderPath,
    required this.onToggleTodoDone,
    required this.onTapTodo,
    required this.onRemoveChallenge,
  });

  final ChallengePathGroup group;
  final bool isCurrentFolder;
  final bool compact;
  final Color successColor;
  final ValueChanged<String?>? onTapFolderPath;
  final ValueChanged<ShelfTodo> onToggleTodoDone;
  final ValueChanged<ShelfTodo> onTapTodo;
  final ValueChanged<ShelfTodo> onRemoveChallenge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.timelineTokens;
    final dark = context.isDark;

    final groupBg = isCurrentFolder
        ? (dark
              ? Color.alphaBlend(
                  scheme.primary.withValues(alpha: 0.12),
                  scheme.surfaceContainer,
                )
              : const Color(0xFFF3F8FF))
        : (dark
              ? scheme.surfaceContainer.withValues(alpha: 0.65)
              : const Color(0xFFF8FAFC));
    final groupBorder = isCurrentFolder
        ? (dark
              ? scheme.primary.withValues(alpha: 0.34)
              : const Color(0xFFCCE0FD))
        : (dark
              ? scheme.outlineVariant.withValues(alpha: 0.28)
              : const Color(0xFFEDF0F5));

    final branchLineColor = group.allDone
        ? successColor.withValues(alpha: dark ? 0.42 : 0.34)
        : (isCurrentFolder
              ? scheme.primary.withValues(alpha: dark ? 0.44 : 0.32)
              : (dark
                    ? scheme.outlineVariant.withValues(alpha: 0.55)
                    : const Color(0xFFD5DCE6)));

    final iconStyle = _resolvePathIconStyle(
      group: group,
      successColor: successColor,
      scheme: scheme,
      dark: dark,
    );
    final canNavigate = onTapFolderPath != null && !isCurrentFolder;

    final hLeft = compact ? 4.0 : 6.0;
    final hRight = compact ? 2.0 : 4.0;

    return AnimatedContainer(
      key: ValueKey<String>('challengePathGroup-${group.folderId ?? 'root'}'),
      duration: AppMotion.resolve(context, AppMotion.fast),
      curve: AppMotion.emphasized,
      padding: EdgeInsets.fromLTRB(hLeft, 5, hRight, 4),
      decoration: BoxDecoration(
        color: groupBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: groupBorder,
          width: isCurrentFolder ? 1.0 : 0.9,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Tooltip(
            message: isCurrentFolder ? '当前所在文件夹' : '跳转到 ${group.pathLabel}',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey<String>(
                  'challengePathHeader-${group.folderId ?? 'root'}',
                ),
                borderRadius: BorderRadius.circular(8),
                onTap: canNavigate
                    ? () {
                        unawaited(HapticFeedback.selectionClick());
                        onTapFolderPath!(group.folderId);
                      }
                    : null,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 3, 6, 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: iconStyle.iconBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Icon(
                          iconStyle.iconData,
                          size: 13.5,
                          color: iconStyle.iconColor,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: _buildPathLabelText(
                          theme: theme,
                          scheme: scheme,
                          tokens: tokens,
                          dark: dark,
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (group.totalCount > 1) ...<Widget>[
                        Text(
                          '${group.doneCount}/${group.totalCount}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: group.allDone
                                ? successColor
                                : tokens.axisLabel,
                            fontFeatures: AppTextStyles.tabularFigures,
                          ),
                        ),
                        const SizedBox(width: 5),
                      ],
                      if (isCurrentFolder)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: dark
                                ? scheme.primary.withValues(alpha: 0.22)
                                : AppColors.primaryContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '当前',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 10,
                              height: 1.15,
                              fontWeight: FontWeight.w600,
                              color: dark
                                  ? scheme.primary
                                  : AppColors.onPrimaryContainer,
                            ),
                          ),
                        )
                      else if (canNavigate)
                        Icon(
                          Icons.north_east_rounded,
                          size: 14,
                          color: scheme.primary.withValues(
                            alpha: dark ? 0.85 : 0.78,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          for (int i = 0; i < group.todos.length; i++)
            _ChallengeTreeTodoRow(
              todo: group.todos[i],
              isLast: i == group.todos.length - 1,
              branchLineColor: branchLineColor,
              successColor: successColor,
              onToggleDone: () => onToggleTodoDone(group.todos[i]),
              onTap: () => onTapTodo(group.todos[i]),
              onRemove: () => onRemoveChallenge(group.todos[i]),
            ),
        ],
      ),
    );
  }

  Widget _buildPathLabelText({
    required ThemeData theme,
    required ColorScheme scheme,
    required TimelineTokens tokens,
    required bool dark,
  }) {
    final leafColor = isCurrentFolder
        ? (dark ? scheme.primary : AppColors.onPrimaryContainer)
        : (group.allDone
              ? (dark
                    ? scheme.onSurfaceVariant.withValues(alpha: 0.65)
                    : AppColors.textMuted)
              : (dark ? scheme.onSurface : AppColors.titleDark));
    final ancestorColor = dark ? tokens.axisLabel : AppColors.textSecondary;
    final sepColor = dark
        ? tokens.axisLabel.withValues(alpha: 0.55)
        : AppColors.textMuted;

    final leafStyle = theme.textTheme.labelMedium?.copyWith(
      fontSize: 12.5,
      height: 1.2,
      fontWeight: FontWeight.w600,
      color: leafColor,
    );
    final ancestorStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: 12,
      height: 1.2,
      fontWeight: FontWeight.w400,
      color: ancestorColor,
    );
    final sepStyle = ancestorStyle?.copyWith(color: sepColor);

    if (group.breadcrumbs.length <= 1) {
      return Text(
        group.pathLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: leafStyle,
      );
    }

    final spans = <InlineSpan>[];
    for (int i = 0; i < group.breadcrumbs.length - 1; i++) {
      spans.add(TextSpan(text: group.breadcrumbs[i].name, style: ancestorStyle));
      spans.add(TextSpan(text: ' / ', style: sepStyle));
    }
    spans.add(TextSpan(text: group.breadcrumbs.last.name, style: leafStyle));

    return Text.rich(
      TextSpan(children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// 路径树内的单条挑战待办：左侧绘制对齐目录徽标中心的圆角树枝连线（`├─` / `╰─`），右侧单行展示。
class _ChallengeTreeTodoRow extends StatelessWidget {
  const _ChallengeTreeTodoRow({
    required this.todo,
    required this.isLast,
    required this.branchLineColor,
    required this.successColor,
    required this.onToggleDone,
    required this.onTap,
    required this.onRemove,
  });

  final ShelfTodo todo;
  final bool isLast;
  final Color branchLineColor;
  final Color successColor;
  final VoidCallback onToggleDone;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = context.timelineTokens;
    final dark = context.isDark;
    final duration = AppMotion.resolve(context, AppMotion.fast);

    final titleColor = todo.done
        ? (dark
              ? scheme.onSurfaceVariant.withValues(alpha: 0.55)
              : AppColors.textMuted)
        : (dark ? scheme.onSurface : AppColors.textPrimary);
    final circleBorderColor = dark
        ? scheme.onSurfaceVariant
        : AppColors.textMuted;

    // 用 Stack + Positioned(left: 0, top: 0, bottom: 0, width: 26) 彻底替代 IntrinsicHeight，
    // 消除每条挑战待办双遍测量布局（computeMaxIntrinsicHeight）开销。
    return Stack(
      children: <Widget>[
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 26,
          child: IgnorePointer(
            child: CustomPaint(
              painter: _TreeBranchPainter(
                trunkX: 15.0,
                isLast: isLast,
                lineColor: branchLineColor,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 26),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: ValueKey<String>('challengeItem-${todo.id}'),
              borderRadius: BorderRadius.circular(8),
              onTap: onTap,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  IconButton(
                    key: ValueKey<String>('challengeCheck-${todo.id}'),
                    tooltip: todo.done ? '标记未完成' : '标记完成',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 36,
                    ),
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: onToggleDone,
                    icon: AnimatedContainer(
                      duration: duration,
                      curve: AppMotion.emphasized,
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: todo.done ? successColor : Colors.transparent,
                        border: Border.all(
                          color: todo.done
                              ? Colors.transparent
                              : circleBorderColor,
                          width: 1.5,
                        ),
                      ),
                      child: todo.done
                          ? const Icon(
                              Icons.check_rounded,
                              size: 12,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        todo.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.todoBody.copyWith(
                          fontSize: 14,
                          height: 1.25,
                          fontWeight: FontWeight.w500,
                          color: titleColor,
                          decoration: todo.done
                              ? TextDecoration.lineThrough
                              : null,
                          decorationColor: titleColor,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: ValueKey<String>('challengeRemove-${todo.id}'),
                    tooltip: '移出今日挑战',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 36,
                    ),
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: onRemove,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 15.5,
                      color: dark ? tokens.axisLabel : AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 路径树分支连接线绘制器：在 [trunkX] 处绘出竖干与平滑圆角拐弯横枝（`├─` / `╰─`）。
class _TreeBranchPainter extends CustomPainter {
  const _TreeBranchPainter({
    required this.trunkX,
    required this.isLast,
    required this.lineColor,
  });

  final double trunkX;
  final bool isLast;
  final Color lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.height <= 0 || size.width <= trunkX) return;
    final paint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final midY = size.height / 2;
    final radius = math.min(5.0, math.min(midY, (size.width - trunkX) * 0.6));
    final branchEndX = math.max(trunkX + radius, size.width - 1.5);

    if (!isLast) {
      canvas.drawLine(
        Offset(trunkX, 0),
        Offset(trunkX, size.height),
        paint,
      );
      final arm = Path()
        ..moveTo(trunkX, midY - radius)
        ..quadraticBezierTo(trunkX, midY, trunkX + radius, midY)
        ..lineTo(branchEndX, midY);
      canvas.drawPath(arm, paint);
    } else {
      final elbow = Path()
        ..moveTo(trunkX, 0)
        ..lineTo(trunkX, midY - radius)
        ..quadraticBezierTo(trunkX, midY, trunkX + radius, midY)
        ..lineTo(branchEndX, midY);
      canvas.drawPath(elbow, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _TreeBranchPainter oldDelegate) =>
      oldDelegate.trunkX != trunkX ||
      oldDelegate.isLast != isLast ||
      oldDelegate.lineColor != lineColor;
}

/// 当列表向下滚动使顶部「今日挑战」面板离开视口后，起拖待办时在顶部自动浮出的吸顶投放条。
class StickyChallengeDropBar extends StatelessWidget {
  const StickyChallengeDropBar({
    super.key,
    required this.doneCount,
    required this.totalCount,
    required this.isHoveringDrop,
    required this.alreadyInChallenge,
  });

  final int doneCount;
  final int totalCount;
  final bool isHoveringDrop;
  final bool alreadyInChallenge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;

    final bg = isHoveringDrop
        ? (dark
              ? Color.alphaBlend(
                  scheme.primary.withValues(alpha: 0.28),
                  scheme.surfaceContainerHigh,
                )
              : AppColors.primaryContainer)
        : (dark ? scheme.surfaceContainerHigh : AppColors.cardSurface);
    final borderColor = isHoveringDrop
        ? scheme.primary
        : scheme.primary.withValues(alpha: 0.50);
    final fg = isHoveringDrop
        ? (dark ? scheme.primary : AppColors.onPrimaryContainer)
        : (dark ? scheme.onSurface : AppColors.titleDark);

    final label = alreadyInChallenge
        ? (isHoveringDrop ? '已在今日挑战中' : '该待办已在今日挑战中')
        : (isHoveringDrop ? '松手加入今日挑战' : '拖到这里 · 加入今日挑战');

    return AnimatedContainer(
      key: const Key('fileShelfStickyChallengeDropBar'),
      duration: AppMotion.resolve(context, AppMotion.fast),
      curve: AppMotion.emphasized,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: borderColor,
          width: isHoveringDrop ? 2.0 : 1.2,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: const Color(0x26111827),
            blurRadius: isHoveringDrop ? 16 : 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: <Widget>[
          Icon(
            alreadyInChallenge
                ? Icons.check_circle_outline_rounded
                : (isHoveringDrop
                      ? Icons.add_task_rounded
                      : Icons.flag_rounded),
            size: 18,
            color: scheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
          if (totalCount > 0) ...<Widget>[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: dark ? 0.22 : 0.10),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$doneCount/$totalCount',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                  fontFeatures: AppTextStyles.tabularFigures,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
