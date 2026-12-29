import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/constants/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../../core/widgets/app_ui_kit.dart';
import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_axis_models.dart';
import '../../../data/models/event_model.dart';
import '../../../data/models/item_meta_model.dart';
import '../../../providers/drag_provider.dart' show CrossDaySide;
import '../../../providers/event_axis_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/item_meta_provider.dart';
import '../../../providers/providers.dart';
import '../../../providers/settings_provider.dart';
import '../../../providers/stash_provider.dart';
import '../pages/item_editor_page.dart';
import 'batch_bottom_bar.dart';
import 'event_block.dart';
import 'item_meta_badges.dart';
import 'more_menu_panel.dart';
import 'node_category_deck.dart' show periodSlotIconAt;
import 'progress_overview_card.dart';

/// 视图二：「清单」统一节点流（形态 A）：
/// - 时间段（带时间范围）与触发器（无时间段）共处同一根 `52dp` 引导细线自由混排；
/// - 同一节点内，凡带显式时刻的日程严格按时间升序排在前，无时刻日程排在后；
/// - 每个未折叠节点底部常驻与卡片等宽的虚线新建热区，零跳变原位录入；
/// - 显式时刻标签支持点击一键跳转定位到刻度轴对应位置；
/// - 底层采用原生 `PageView.builder`（`allowImplicitScrolling: true`）与按日独立订阅，
///   实现 1:1 跟手左右翻天、邻日预热零闪白、以及跨天时外层零重建。
class PeriodTimelineView extends ConsumerStatefulWidget {
  const PeriodTimelineView({
    super.key,
    this.day,
    this.events,
    this.now,
    this.onJumpToTimeline,
    this.onOpenDeck,
    this.topHeader,
    this.onDayChange,
    this.activeTabListenable,
  });

  /// 左右滑动换天（与 24h 时间轴一致）；为空则禁用内容区横滑换天（仍响应外部切天平滑动画）。
  final ValueChanged<DateTime>? onDayChange;
  final DateTime? day;
  final List<Event>? events;
  final DateTime? now;
  final ValueChanged<Event>? onJumpToTimeline;
  final VoidCallback? onOpenDeck;
  final Widget? topHeader;

  /// 保活容器传入的标签页激活状态广播：页切后台时自动停用 `PopScope` 并收起行内编辑/批量模式。
  final ValueListenable<bool>? activeTabListenable;

  @override
  ConsumerState<PeriodTimelineView> createState() => _PeriodTimelineViewState();
}

class _PeriodTimelineViewState extends ConsumerState<PeriodTimelineView>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const int _emptyRowCount = 1;
  static const double _cardRadius = AppConstants.blockRadius;
  static const Object _quickAddTapGroupId = Object();
  static const String _batchBarOwnerId = 'period_timeline';

  /// 与 WeekStrip 保持完全一致的百年虚拟日期范围（正午锚定避免夏令时 ±1 天误差）。
  static final DateTime _epoch = DateTime(2000, 1, 1);
  static final DateTime _epochEnd = DateTime(2100, 1, 1);
  static int get _totalDays => _epochEnd.difference(_epoch).inDays;

  static int _indexOf(DateTime day) {
    final target = DateTime(day.year, day.month, day.day, 12);
    final anchor = DateTime(_epoch.year, _epoch.month, _epoch.day, 12);
    return target.difference(anchor).inDays.clamp(0, _totalDays - 1);
  }

  static DateTime _dateAt(int index) =>
      DateTime(_epoch.year, _epoch.month, _epoch.day + index);

  final _textController = TextEditingController();
  final Map<int, ScrollController> _scrollControllers =
      <int, ScrollController>{};
  final Map<int, GlobalKey> _scrollViewKeys = <int, GlobalKey>{};
  final Map<int, GlobalKey> _activeQuickAddKeys = <int, GlobalKey>{};
  final Map<String, FocusNode> _focusNodes = <String, FocusNode>{};
  final Map<int, List<Event>> _visibleEventsByPage = <int, List<Event>>{};
  late final StateController<BatchBarPayload?> _batchBarController;

  late int _activePageIndex;
  late int _settledPageIndex;
  late final PageController _pageController;
  bool _isUserDraggingPage = false;
  int? _programmaticTargetPage;
  int? _bridgePageIndex;
  int? _bridgeSourcePageIndex;
  ScrollController? _bridgeScrollController;
  final List<ScrollController> _pendingDisposeControllers =
      <ScrollController>[];

  DateTime get _currentDay => _dateAt(_activePageIndex);

  List<Event> get _currentEvents {
    final day = _currentDay;
    if (widget.events != null &&
        widget.day != null &&
        TimeUtils.isSameDay(widget.day!, day)) {
      return widget.events!;
    }
    return ref.read(eventsProvider(day)).value ?? const <Event>[];
  }

  List<Event> get _latestVisibleEvents =>
      _visibleEventsByPage[_activePageIndex] ?? const <Event>[];

  ScrollController _scrollControllerFor(
    int slotIndex, {
    double initialOffset = 0.0,
  }) => _scrollControllers.putIfAbsent(
    slotIndex,
    () => ScrollController(initialScrollOffset: initialOffset),
  );

  double _currentScrollOffsetOf(int slotIndex) {
    final ctrl = _scrollControllers[slotIndex];
    if (ctrl != null && ctrl.hasClients) {
      return ctrl.offset;
    }
    return 0.0;
  }

  GlobalKey _scrollViewKeyFor(int slotIndex) =>
      _scrollViewKeys.putIfAbsent(slotIndex, GlobalKey.new);

  GlobalKey _activeQuickAddKeyFor(int slotIndex) =>
      _activeQuickAddKeys.putIfAbsent(slotIndex, GlobalKey.new);

  void _pruneStaleDayCaches(int centerIndex) {
    final staleKeys = _scrollControllers.keys
        .where((k) => (k - centerIndex).abs() > 4 && k != _bridgePageIndex)
        .toList(growable: false);
    for (final doomed in staleKeys) {
      final ctrl = _scrollControllers[doomed];
      if (ctrl != null && ctrl.hasClients) continue;
      _scrollControllers.remove(doomed)?.dispose();
      _scrollViewKeys.remove(doomed);
      _activeQuickAddKeys.remove(doomed);
      _dropZonesByPage.remove(doomed);
      _visibleEventsByPage.remove(doomed);
      final prefix = '$doomed:';
      _zoneKeys.removeWhere((k, _) => k.startsWith(prefix));
    }
  }

  String? _editingNodeKey;
  int _editingEmptyIndex = 0;
  String? _editingEventId;
  DateTime? _lastFocusRequestAt;
  DateTime? _lastDismissedByTapOutsideAt;
  double _lastViewInsetBottom = 0.0;

  bool _isBatchMode = false;
  bool _isBatchSwiping = false;
  final Set<String> _selectedEventIds = <String>{};
  final Map<String, GlobalKey> _batchItemKeys = <String, GlobalKey>{};
  // 首帧仅构建当日页，避免冷启动同步构建 3 整页；首帧呈现后立即开启邻页预建。
  bool _implicitScrollingReady = false;

  bool get _isEditing => _editingNodeKey != null || _editingEventId != null;

  FocusNode _focusNodeFor(String key) =>
      _focusNodes.putIfAbsent(key, () => FocusNode(debugLabel: 'period:$key'));

  void _onActiveTabChanged() {
    if (!mounted) return;
    if (widget.activeTabListenable?.value == false) {
      if (_isEditing) {
        unawaited(_commitEditor(continueNext: false));
      }
      if (_isBatchMode) {
        setState(_exitBatchMode);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _batchBarController = ref.read(activeBatchBarProvider.notifier);
    widget.activeTabListenable?.addListener(_onActiveTabChanged);
    final DateTime initialDay = widget.day ?? ref.read(currentDateProvider);
    _activePageIndex = _indexOf(initialDay);
    _settledPageIndex = _activePageIndex;
    _pageController = PageController(initialPage: _activePageIndex);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_implicitScrollingReady) {
        setState(() => _implicitScrollingReady = true);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        prefetchEventsAroundDay(ref, _currentDay, radius: 3);
      });
    });
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) return;
    final bottom = View.maybeOf(context)?.viewInsets.bottom ?? 0.0;
    final wasOpen = _lastViewInsetBottom > 0.0;
    _lastViewInsetBottom = bottom;
    if (wasOpen && bottom == 0.0 && _isEditing) {
      final lastReq = _lastFocusRequestAt;
      final elapsed = lastReq == null
          ? const Duration(seconds: 10)
          : DateTime.now().difference(lastReq);
      if (elapsed > const Duration(milliseconds: 450)) {
        unawaited(_commitEditor(continueNext: false));
      }
    }
  }

  @override
  void didUpdateWidget(covariant PeriodTimelineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeTabListenable != widget.activeTabListenable) {
      oldWidget.activeTabListenable?.removeListener(_onActiveTabChanged);
      widget.activeTabListenable?.addListener(_onActiveTabChanged);
    }
    if (widget.day != null &&
        (oldWidget.day == null ||
            !TimeUtils.isSameDay(oldWidget.day!, widget.day!))) {
      _handleExternalDayChange(widget.day!);
    }
  }

  void _scheduleDisposeController(ScrollController controller) {
    _pendingDisposeControllers.add(controller);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pendingDisposeControllers.remove(controller)) {
        controller.dispose();
      }
    });
  }

  void _clearBridgeState({required bool rebuild}) {
    if (_bridgePageIndex == null &&
        _bridgeSourcePageIndex == null &&
        _bridgeScrollController == null) {
      return;
    }
    _bridgePageIndex = null;
    _bridgeSourcePageIndex = null;
    final oldBridgeCtrl = _bridgeScrollController;
    _bridgeScrollController = null;
    if (oldBridgeCtrl != null) {
      _scheduleDisposeController(oldBridgeCtrl);
    }
    if (rebuild && mounted) {
      setState(() {});
    }
  }

  void _onPageSettled(int landedIndex) {
    final needSetState = _settledPageIndex != landedIndex;
    _settledPageIndex = landedIndex;
    _pruneStaleDayCaches(landedIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      prefetchEventsAroundDay(ref, _dateAt(_activePageIndex), radius: 3);
    });
    if (needSetState && mounted) {
      setState(() {});
    }
  }

  void _handleExternalDayChange(DateTime nextDay) {
    final targetIndex = _indexOf(nextDay);
    if (targetIndex == _activePageIndex &&
        _programmaticTargetPage == null &&
        _bridgePageIndex == null) {
      return;
    }

    final prevIndex = _activePageIndex;
    _activePageIndex = targetIndex;

    if (_isEditing) {
      _clearEditingState();
    }
    if (_isBatchMode) {
      _exitBatchMode();
    }
    if (_isItemDragging) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isItemDragging) {
          _captureScrollViewport();
        }
      });
    }

    // 手指正在直接拖动 PageView 并已驱动出该日期，绝不反向抢占 ScrollPosition。
    if (_isUserDraggingPage) {
      return;
    }

    if (!_pageController.hasClients) {
      _settledPageIndex = targetIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_pageController.hasClients) return;
        if ((_pageController.page ?? 0).round() != _activePageIndex) {
          _pageController.jumpToPage(_activePageIndex);
        }
        prefetchEventsAroundDay(ref, _dateAt(_activePageIndex), radius: 3);
      });
      return;
    }

    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final currentPosPage = _pageController.page ?? prevIndex.toDouble();
    final distance = (targetIndex - currentPosPage).abs();

    if (disableAnim || distance < 0.01) {
      _clearBridgeState(rebuild: false);
      _programmaticTargetPage = null;
      if (distance >= 0.01) {
        _pageController.jumpToPage(targetIndex);
      }
      _onPageSettled(targetIndex);
      return;
    }

    // 紧邻切天（distance <= 1.5，含点相邻天、拖拽跨天以及拖动周条连续逐格滑行）：
    // 目标页早已在 PageView(allowImplicitScrolling) 缓存中预构建就绪，直接连贯平滑滑移。
    if (distance <= 1.5) {
      _clearBridgeState(rebuild: false);
      _programmaticTargetPage = targetIndex;
      unawaited(
        _pageController
            .animateToPage(
              targetIndex,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (!mounted || _programmaticTargetPage != targetIndex) return;
              _programmaticTargetPage = null;
              _onPageSettled(targetIndex);
            }),
      );
      return;
    }

    // 跨度 >= 2 天（点击周条隔天、迷你月历远跳或跨多天点「回今天」）：
    // 提前触发目标日数据读取，并用单页桥接槽在 target-dir 渲染原页面，
    // 实现零闪烁单页平滑滑入，避免途经无关中间天重复建树与光栅化掉帧。
    ref.read(eventsProvider(nextDay));
    final dir = targetIndex > currentPosPage ? 1 : -1;
    final bridgeSlot = (targetIndex - dir).clamp(0, _totalDays - 1);
    final sourceIndex = currentPosPage.round().clamp(0, _totalDays - 1);
    final sourceOffset = _currentScrollOffsetOf(sourceIndex);
    final oldBridgeCtrl = _bridgeScrollController;
    if (oldBridgeCtrl != null) {
      _scheduleDisposeController(oldBridgeCtrl);
    }
    _bridgeScrollController = ScrollController(
      initialScrollOffset: sourceOffset,
    );
    _bridgePageIndex = bridgeSlot;
    _bridgeSourcePageIndex = sourceIndex;
    _programmaticTargetPage = targetIndex;

    void startBridgeSlide() {
      if (!mounted ||
          !_pageController.hasClients ||
          _programmaticTargetPage != targetIndex) {
        return;
      }
      // 先同步定位到桥接页并让本帧完成 targetIndex 的预构建与光栅化，
      // 下一帧再启动 260ms 动画，彻底杜绝建树耗时吞掉过渡帧导致硬切。
      _pageController.jumpToPage(bridgeSlot);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_pageController.hasClients ||
            _programmaticTargetPage != targetIndex) {
          return;
        }
        unawaited(
          _pageController
              .animateToPage(
                targetIndex,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
              )
              .whenComplete(() {
                if (!mounted || _programmaticTargetPage != targetIndex) return;
                _programmaticTargetPage = null;
                _clearBridgeState(rebuild: true);
                _onPageSettled(targetIndex);
              }),
        );
      });
    }

    // 若 bridgeSlot 恰好已在 PageView 的 ±1 预缓存槽里（如跨 2 天 26→28 时 27 已挂载），
    // 先刷新这一帧将屏幕外的 bridgeSlot 切换为当前页副本，下一帧（与周条同帧）零闪烁起滑。
    final bridgeAlreadyCached = (bridgeSlot - currentPosPage).abs() <= 1.25;
    if (bridgeAlreadyCached) {
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) => startBridgeSlide());
    } else {
      startBridgeSlide();
    }
  }

  void _onPageChanged(int pageIndex) {
    if (_programmaticTargetPage != null && !_isUserDraggingPage) {
      return;
    }
    if (_activePageIndex == pageIndex) return;
    _activePageIndex = pageIndex;
    if (_isEditing) {
      _clearEditingState();
    }
    if (_isBatchMode) {
      _exitBatchMode();
    }
    unawaited(HapticFeedback.selectionClick());
    final nextDay = _dateAt(pageIndex);
    final onChange = widget.onDayChange;
    if (onChange != null) {
      onChange(nextDay);
    } else {
      ref.read(currentDateProvider.notifier).state = nextDay;
    }
  }

  bool _onPageScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null) {
        _isUserDraggingPage = true;
        _programmaticTargetPage = null;
      }
      return false;
    }
    if (notification is ScrollEndNotification) {
      final wasUserDragging = _isUserDraggingPage;
      _isUserDraggingPage = false;
      final rawPage = _pageController.hasClients
          ? (_pageController.page ?? _activePageIndex.toDouble())
          : _activePageIndex.toDouble();
      final landed = rawPage.round().clamp(0, _totalDays - 1);
      if (wasUserDragging && landed != _activePageIndex) {
        _onPageChanged(landed);
      }
      if (_programmaticTargetPage == null) {
        if (_bridgePageIndex != null) {
          _clearBridgeState(rebuild: true);
        }
        _onPageSettled(landed);
      }
      return false;
    }
    return false;
  }

  @override
  void dispose() {
    widget.activeTabListenable?.removeListener(_onActiveTabChanged);
    WidgetsBinding.instance.removeObserver(this);
    _syncEditingFlag(false);
    if (_batchBarController.state?.ownerId == _batchBarOwnerId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_batchBarController.state?.ownerId == _batchBarOwnerId) {
          _batchBarController.state = null;
        }
      });
    }
    final batchActiveCtrl = ref.read(timelineBatchModeActiveProvider.notifier);
    if (batchActiveCtrl.state) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (batchActiveCtrl.mounted && batchActiveCtrl.state) {
          batchActiveCtrl.state = false;
        }
      });
    }
    _batchItemKeys.clear();
    _stopAutoScrollTicker();
    _autoScrollTicker.dispose();
    _crossDayTimer?.cancel();
    _dragLocalPos.dispose();
    _hoverZoneNotifier.dispose();
    _dragDockNotifier.dispose();
    _pageController.dispose();
    _bridgeScrollController?.dispose();
    _bridgeScrollController = null;
    for (final ctrl in _pendingDisposeControllers) {
      ctrl.dispose();
    }
    _pendingDisposeControllers.clear();
    for (final ctrl in _scrollControllers.values) {
      ctrl.dispose();
    }
    _scrollControllers.clear();
    _textController.dispose();
    for (final node in _focusNodes.values) {
      node.dispose();
    }
    _focusNodes.clear();
    super.dispose();
  }

  void _syncEditingFlag(bool active) {
    if (!mounted) return;
    Future<void>.microtask(() {
      if (mounted) {
        ref.read(axisInlineEditingProvider.notifier).state = active;
      }
    });
  }

  void _unfocusAll() {
    for (final node in _focusNodes.values) {
      if (node.hasFocus) {
        node.unfocus();
      }
    }
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _clearEditingState() {
    _editingNodeKey = null;
    _editingEmptyIndex = 0;
    _editingEventId = null;
    _textController.clear();
    _unfocusAll();
    _syncEditingFlag(false);
  }

  void _handleTapOutside(PointerDownEvent _) {
    if (_isEditing) {
      _lastDismissedByTapOutsideAt = DateTime.now();
      unawaited(_commitEditor(continueNext: false));
    }
  }

  void _startEditNew(UnifiedFlowNode node, int emptyIndex) {
    final prevEventId = _editingEventId;
    final prevNodeKey = _editingNodeKey;
    final prevDraft = _textController.text.trim();

    if (prevDraft.isNotEmpty) {
      if (prevEventId != null) {
        unawaited(_saveDraftForEvent(prevEventId, prevDraft));
      } else if (prevNodeKey != null && prevNodeKey != node.nodeKey) {
        unawaited(_saveDraftForNode(prevNodeKey, prevDraft));
      }
    }

    setState(() {
      _editingEventId = null;
      _editingNodeKey = node.nodeKey;
      _editingEmptyIndex = emptyIndex;
      _textController.clear();
    });
    _syncEditingFlag(true);
    _requestFocus(node.nodeKey, ensureVisible: true);
  }

  Future<void> _openEventEditor(Event event) async {
    // 乐观不阻塞打开编辑页：若有活跃行内草稿，先同步抓取草稿立即收起编辑态并后台落库，
    // 消除点击日程等待 SQLite 事务返回造成的迟滞感。
    if (_isEditing) {
      unawaited(_commitEditor(continueNext: false));
    }
    if (!mounted) return;
    await showEventEditorPage(context, event);
  }

  void _requestFocus(String focusKey, {bool ensureVisible = false}) {
    _lastFocusRequestAt = DateTime.now();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final isQuickAddMatch =
          _editingEventId == null && _editingNodeKey == focusKey;
      final isInlineEditMatch =
          _editingEventId != null && 'edit:$_editingEventId' == focusKey;
      if (!isQuickAddMatch && !isInlineEditMatch) return;

      final fn = _focusNodeFor(focusKey);
      fn.requestFocus();
      unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.show'));
      if (ensureVisible) {
        final scrollDuration = AppMotion.resolve(context, AppMotion.medium);
        Future<void>.delayed(const Duration(milliseconds: 120), () {
          final ctx = _activeQuickAddKeys[_activePageIndex]?.currentContext;
          if (mounted && ctx != null && ctx.mounted) {
            unawaited(
              Scrollable.ensureVisible(
                ctx,
                duration: scrollDuration,
                curve: AppMotion.emphasized,
                alignment: 0.42,
              ),
            );
          }
        });
      }
    });
  }

  Future<void> _saveDraftForEvent(String eventId, String rawText) async {
    if (rawText.isEmpty) return;
    final target = _currentEvents.where((e) => e.id == eventId).firstOrNull;
    if (target == null || rawText == target.title) return;
    final repo = ref.read(eventRepositoryProvider);
    final updated = target.copyWith(title: rawText, updatedAt: DateTime.now());
    await repo.updateEvent(updated);
  }

  Future<void> _saveDraftForNode(String nodeKey, String rawText) async {
    if (rawText.isEmpty) return;
    final day = _currentDay;
    final dayEvents = _currentEvents;
    await ref.read(eventAxisProvider.notifier).createNodeEvent(
      day, nodeKey, rawText, dayEvents,
    );
  }

  Future<void> _commitEditor({required bool continueNext}) async {
    final nodeKey = _editingNodeKey;
    final existingId = _editingEventId;
    if (nodeKey == null && existingId == null) return;

    final rawText = _textController.text.trim();

    if (existingId != null) {
      if (rawText.isEmpty) {
        final target = _currentEvents
            .where((e) => e.id == existingId)
            .firstOrNull;
        if (mounted) {
          if (continueNext && nodeKey != null) {
            setState(() {
              _editingEventId = null;
              _editingEmptyIndex = 0;
              _textController.clear();
            });
            _requestFocus(nodeKey);
          } else {
            setState(_clearEditingState);
          }
        }
        if (target != null) {
          await _deleteEvent(target);
        }
        return;
      }

      if (mounted) {
        if (continueNext && nodeKey != null) {
          setState(() {
            _editingEventId = null;
            _editingEmptyIndex = 0;
            _textController.clear();
          });
          _requestFocus(nodeKey);
        } else {
          setState(_clearEditingState);
        }
      }
      await _saveDraftForEvent(existingId, rawText);
      return;
    }

    if (continueNext && rawText.isNotEmpty) {
      setState(() {
        _textController.clear();
      });
      _requestFocus(nodeKey!);
    } else {
      setState(_clearEditingState);
    }

    if (rawText.isNotEmpty && nodeKey != null) {
      await _saveDraftForNode(nodeKey, rawText);
    }
  }

  Future<void> _deleteEvent(Event event) async {
    final repo = ref.read(eventRepositoryProvider);
    final axis = ref.read(eventAxisProvider.notifier);
    final undo = ref.read(undoStackProvider.notifier);
    final bus = ref.read(uiEventBusProvider);

    await repo.deleteEvent(event.id);
    axis.unbindEvent(_currentDay, event.id);
    undo.push(UndoAction(before: event));
    bus.emit(ShowSnackEvent(message: '已删除「${event.title}」', canUndo: true));
    if (mounted && _editingEventId == event.id) {
      setState(_clearEditingState);
    }
  }

  // ───────────── 长按拖拽排序 / 跨时段移动 / 跨日悬停切天 / 悬浮暂存与删除 ─────────────

  final _dragRootKey = GlobalKey();
  final _stashPanelKey = GlobalKey();
  final _deleteZoneKey = GlobalKey();
  final Map<String, GlobalKey> _zoneKeys = <String, GlobalKey>{};
  final Map<int, Map<String, _DropZoneInfo>> _dropZonesByPage =
      <int, Map<String, _DropZoneInfo>>{};
  final ValueNotifier<Offset> _dragLocalPos = ValueNotifier<Offset>(
    Offset.zero,
  );
  /// 拖拽悬停插入线局部广播器：指针滑过任意卡片期间 0 次整页 `setState` 与 3 页重建。
  final ValueNotifier<({String? zoneKey, bool after})> _hoverZoneNotifier =
      ValueNotifier<({String? zoneKey, bool after})>((
        zoneKey: null,
        after: true,
      ));
  /// 拖拽底部操作坞（删除/暂存）与跨日热区局部广播器。
  final ValueNotifier<
    ({bool hoverDelete, bool hoverStash, CrossDaySide? crossDaySide})
  >
  _dragDockNotifier =
      ValueNotifier<
        ({bool hoverDelete, bool hoverStash, CrossDaySide? crossDaySide})
      >((hoverDelete: false, hoverStash: false, crossDaySide: null));

  Map<String, _DropZoneInfo> get _currentDropZones =>
      _dropZonesByPage[_activePageIndex] ?? const <String, _DropZoneInfo>{};

  Event? _draggingEvent;
  StashedEvent? _draggingStashed;
  DateTime? _dragOriginDay;
  Widget? _dragCardWidget;
  Size _dragCardSize = Size.zero;
  Offset _dragGrabOffset = Offset.zero;
  String? _hoverZoneKey;
  bool _hoverAfter = true;
  bool _hoverStashPanel = false;
  bool _hoverDeleteZone = false;
  bool _stashCollapsed = false;
  CrossDaySide? _crossDayHoverSide;
  Timer? _crossDayTimer;
  Offset? _dragPointer;
  late final Ticker _autoScrollTicker = createTicker(_onAutoScrollTick);
  Duration _lastAutoScrollElapsed = Duration.zero;
  ScrollPosition? _dragScrollPosition;
  double _dragViewTop = 0;
  double _dragViewBottom = 0;

  bool get _isItemDragging => _draggingEvent != null;

  void _syncDragHoverNotifiers() {
    final nextZone = (zoneKey: _hoverZoneKey, after: _hoverAfter);
    if (_hoverZoneNotifier.value != nextZone) {
      _hoverZoneNotifier.value = nextZone;
    }
    final nextDock = (
      hoverDelete: _hoverDeleteZone,
      hoverStash: _hoverStashPanel,
      crossDaySide: _crossDayHoverSide,
    );
    if (_dragDockNotifier.value != nextDock) {
      _dragDockNotifier.value = nextDock;
    }
  }

  void _captureScrollViewport() {
    final dayKey = _activePageIndex;
    final controller = _scrollControllers[dayKey];
    _dragScrollPosition =
        (controller != null && controller.hasClients)
        ? controller.position
        : null;
    final scrollBox =
        _scrollViewKeys[dayKey]?.currentContext?.findRenderObject()
            as RenderBox?;
    if (scrollBox != null && scrollBox.hasSize) {
      _dragViewTop = scrollBox.localToGlobal(Offset.zero).dy;
      _dragViewBottom = _dragViewTop + scrollBox.size.height;
    }
  }

  void _startAutoScrollTimer() {
    _lastAutoScrollElapsed = Duration.zero;
    if (!_autoScrollTicker.isActive) {
      _autoScrollTicker.start();
    }
  }

  void _stopAutoScrollTicker() {
    if (_autoScrollTicker.isActive) {
      _autoScrollTicker.stop();
    }
    _lastAutoScrollElapsed = Duration.zero;
  }

  void _onAutoScrollTick(Duration elapsed) {
    final dt = _lastAutoScrollElapsed == Duration.zero
        ? 1 / 60
        : ((elapsed - _lastAutoScrollElapsed).inMicroseconds / 1000000.0)
              .clamp(0.0, 0.05)
              .toDouble();
    _lastAutoScrollElapsed = elapsed;
    if (!_isItemDragging) {
      _stopAutoScrollTicker();
      return;
    }
    if (_crossDayHoverSide != null || _hoverStashPanel || _hoverDeleteZone) {
      return;
    }
    final pointer = _dragPointer;
    final controller = _scrollControllers[_activePageIndex];
    final pos = (controller != null && controller.hasClients)
        ? controller.position
        : _dragScrollPosition;
    if (pointer == null || pos == null || !pos.hasPixels) return;
    const edge = 90.0;
    const maxPxPerSec = 840.0;
    double speed = 0;
    if (pointer.dy < _dragViewTop + edge) {
      final ratio = ((_dragViewTop + edge - pointer.dy) / edge).clamp(0.0, 1.0);
      speed = -ratio * maxPxPerSec;
    } else if (pointer.dy > _dragViewBottom - edge) {
      final ratio = ((pointer.dy - (_dragViewBottom - edge)) / edge).clamp(
        0.0,
        1.0,
      );
      speed = ratio * maxPxPerSec;
    }
    if (speed == 0) return;
    final target = (pos.pixels + speed * dt).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if ((target - pos.pixels).abs() > 0.01) {
      pos.jumpTo(target);
      _hitTestDropZones(pointer.dy);
    }
  }

  void _startItemDrag(
    Event event,
    Widget card,
    BuildContext rowContext,
    LongPressStartDetails details,
  ) {
    if (_isBatchMode || _isEditing || _isItemDragging) return;
    final rowBox = rowContext.findRenderObject() as RenderBox?;
    final rootBox =
        _dragRootKey.currentContext?.findRenderObject() as RenderBox?;
    if (rowBox == null ||
        !rowBox.hasSize ||
        rootBox == null ||
        !rootBox.hasSize) {
      return;
    }

    final cardOrigin = rowBox.localToGlobal(Offset.zero);
    final localPos = rootBox.globalToLocal(details.globalPosition);
    _captureScrollViewport();

    _draggingEvent = event;
    _draggingStashed = null;
    _dragOriginDay = _currentDay;
    _dragCardWidget = card;
    _dragCardSize = rowBox.size;
    _dragGrabOffset = details.globalPosition - cardOrigin;
    _dragPointer = details.globalPosition;
    _hoverZoneKey = null;
    _hoverStashPanel = false;
    _hoverDeleteZone = false;
    _crossDayHoverSide = null;
    _syncDragHoverNotifiers();
    _dragLocalPos.value = localPos;

    unawaited(HapticFeedback.mediumImpact());
    _syncEditingFlag(true);
    setState(() {});
    _startAutoScrollTimer();
  }

  void _startStashDrag(
    StashedEvent item,
    Widget chip,
    BuildContext chipContext,
    LongPressStartDetails details,
  ) {
    if (_isBatchMode || _isEditing || _isItemDragging) return;
    final chipBox = chipContext.findRenderObject() as RenderBox?;
    final rootBox =
        _dragRootKey.currentContext?.findRenderObject() as RenderBox?;
    if (chipBox == null ||
        !chipBox.hasSize ||
        rootBox == null ||
        !rootBox.hasSize) {
      return;
    }

    final chipOrigin = chipBox.localToGlobal(Offset.zero);
    final localPos = rootBox.globalToLocal(details.globalPosition);
    _captureScrollViewport();

    _draggingEvent = item.event;
    _draggingStashed = item;
    _dragOriginDay = _currentDay;
    _dragCardWidget = chip;
    _dragCardSize = chipBox.size;
    _dragGrabOffset = details.globalPosition - chipOrigin;
    _dragPointer = details.globalPosition;
    _hoverZoneKey = null;
    _hoverStashPanel = false;
    _hoverDeleteZone = false;
    _crossDayHoverSide = null;
    _syncDragHoverNotifiers();
    _dragLocalPos.value = localPos;

    unawaited(HapticFeedback.mediumImpact());
    _syncEditingFlag(true);
    setState(() {});
    _startAutoScrollTimer();
  }

  bool _isPointerInsideBottomAction(GlobalKey key, Offset globalPosition) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return false;
    final topLeft = box.localToGlobal(Offset.zero);
    const hPad = 3.0;
    const topPad = 8.0;
    const bottomPad = 16.0;
    return globalPosition.dx >= topLeft.dx - hPad &&
        globalPosition.dx <= topLeft.dx + box.size.width + hPad &&
        globalPosition.dy >= topLeft.dy - topPad &&
        globalPosition.dy <= topLeft.dy + box.size.height + bottomPad;
  }

  bool _isPointerInsideDeleteZone(Offset globalPosition) =>
      _isPointerInsideBottomAction(_deleteZoneKey, globalPosition);

  bool _isPointerInsideStashPanel(Offset globalPosition) =>
      _isPointerInsideBottomAction(_stashPanelKey, globalPosition);

  void _onDragPointerMove(PointerMoveEvent e) {
    if (!_isItemDragging) return;
    _dragPointer = e.position;

    final rootBox =
        _dragRootKey.currentContext?.findRenderObject() as RenderBox?;
    if (rootBox == null || !rootBox.hasSize) return;
    final localPos = rootBox.globalToLocal(e.position);
    _dragLocalPos.value = localPos;

    // 跨日热区判定（与时间轴 DragNotifier.trackPointer 一致）
    final zoneWidth = UiScale.minTouchTargetOf(context);
    final CrossDaySide? side = localPos.dx < zoneWidth
        ? CrossDaySide.left
        : localPos.dx > rootBox.size.width - zoneWidth
        ? CrossDaySide.right
        : null;
    _updateCrossDayHover(side);

    if (side != null) {
      if (_hoverZoneKey != null || _hoverStashPanel || _hoverDeleteZone) {
        _hoverZoneKey = null;
        _hoverStashPanel = false;
        _hoverDeleteZone = false;
        _syncDragHoverNotifiers();
      }
      return;
    }

    // 底部删除区命中测试：列表日程与暂存条目均可直接拖入删除
    if (_isPointerInsideDeleteZone(e.position)) {
      if (!_hoverDeleteZone || _hoverZoneKey != null || _hoverStashPanel) {
        if (!_hoverDeleteZone) {
          unawaited(HapticFeedback.selectionClick());
        }
        _hoverDeleteZone = true;
        _hoverZoneKey = null;
        _hoverStashPanel = false;
        _syncDragHoverNotifiers();
      }
      return;
    }

    // 暂存面板命中测试：从列表拖入时高亮接纳；从面板拖出时回到面板区则取消落点
    final insideStash = _isPointerInsideStashPanel(e.position);
    if (_draggingStashed == null) {
      if (insideStash) {
        if (!_hoverStashPanel || _hoverZoneKey != null || _hoverDeleteZone) {
          if (!_hoverStashPanel) {
            unawaited(HapticFeedback.selectionClick());
          }
          _hoverStashPanel = true;
          _hoverZoneKey = null;
          _hoverDeleteZone = false;
          _syncDragHoverNotifiers();
        }
        return;
      }
    } else if (insideStash) {
      if (_hoverZoneKey != null || _hoverDeleteZone) {
        _hoverZoneKey = null;
        _hoverDeleteZone = false;
        _syncDragHoverNotifiers();
      }
      return;
    }

    _hitTestDropZones(e.position.dy);
  }

  void _hitTestDropZones(double pointerGlobalY) {
    final dragging = _draggingEvent;
    if (dragging == null) return;
    String? hitKey;
    var hitAfter = true;
    String? bottomMostKey;
    _DropZoneInfo? bottomMostInfo;
    double? bottomMostBottom;
    final draggingId = dragging.id;
    for (final entry in _currentDropZones.entries) {
      final info = entry.value;
      if (info.anchor?.id == draggingId) continue;
      final box = info.key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) continue;
      final topLeft = box.localToGlobal(Offset.zero);
      final bottom = topLeft.dy + box.size.height;
      if (bottomMostBottom == null || bottom >= bottomMostBottom) {
        bottomMostBottom = bottom;
        bottomMostKey = entry.key;
        bottomMostInfo = info;
      }
      if (pointerGlobalY >= topLeft.dy && pointerGlobalY <= bottom) {
        hitKey = entry.key;
        if (info.fixedAfter != null) {
          hitAfter = info.fixedAfter!;
        } else if (info.anchor == null) {
          hitAfter = true;
        } else {
          hitAfter = pointerGlobalY > topLeft.dy + box.size.height / 2;
        }
        break;
      }
    }
    if (hitKey == null &&
        bottomMostKey != null &&
        bottomMostInfo != null &&
        bottomMostBottom != null &&
        pointerGlobalY > bottomMostBottom) {
      hitKey = bottomMostKey;
      hitAfter = bottomMostInfo.fixedAfter ?? true;
    }
    if (_hoverDeleteZone ||
        _hoverStashPanel ||
        hitKey != _hoverZoneKey ||
        (hitKey != null && hitAfter != _hoverAfter)) {
      _hoverDeleteZone = false;
      _hoverStashPanel = false;
      _hoverZoneKey = hitKey;
      _hoverAfter = hitAfter;
      _syncDragHoverNotifiers();
    }
  }

  /// 手指进出跨日热区（与时间轴 §8.4 一致）：停满 300ms 直接切 ±1 天，可连续翻天；离开热区立即停止。
  void _updateCrossDayHover(CrossDaySide? side) {
    if (side == _crossDayHoverSide) return;
    _crossDayTimer?.cancel();
    _crossDayTimer = null;
    _crossDayHoverSide = side;
    _syncDragHoverNotifiers();
    if (side != null) {
      _crossDayTimer = Timer.periodic(
        AppConstants.crossDayHoverDuration,
        (_) => _flipCrossDay(side),
      );
    }
  }

  void _flipCrossDay(CrossDaySide side) {
    if (!mounted || !_isItemDragging || _crossDayHoverSide != side) {
      _crossDayTimer?.cancel();
      _crossDayTimer = null;
      return;
    }
    final cur = _currentDay;
    final nextDay = DateTime(
      cur.year,
      cur.month,
      cur.day + (side == CrossDaySide.right ? 1 : -1),
    );
    ref.read(currentDateProvider.notifier).state = nextDay;
    unawaited(HapticFeedback.selectionClick());
    if (_hoverZoneKey != null) {
      _hoverZoneKey = null;
      _syncDragHoverNotifiers();
    }
  }

  void _finishItemDrag({required bool cancelled}) {
    final moved = _draggingEvent;
    final stashedSource = _draggingStashed;
    final originDay = _dragOriginDay;
    if (moved == null || originDay == null) return;

    final hoverKey = _hoverZoneKey;
    final hoverAfter = _hoverAfter;
    final hoverSide = _crossDayHoverSide;
    final hoverStash = _hoverStashPanel;
    final hoverDelete = _hoverDeleteZone;
    final dropInfo = hoverKey != null ? _currentDropZones[hoverKey] : null;

    _stopAutoScrollTicker();
    _crossDayTimer?.cancel();
    _crossDayTimer = null;
    _dragScrollPosition = null;
    _dragPointer = null;
    _draggingEvent = null;
    _draggingStashed = null;
    _dragOriginDay = null;
    _dragCardWidget = null;
    _hoverZoneKey = null;
    _hoverStashPanel = false;
    _hoverDeleteZone = false;
    _crossDayHoverSide = null;
    _syncDragHoverNotifiers();

    _syncEditingFlag(_isEditing || _isBatchMode);
    if (mounted) setState(() {});

    if (cancelled) return;

    if (hoverDelete) {
      if (stashedSource != null) {
        _deleteStashedItem(stashedSource);
      } else {
        unawaited(_deleteDraggedEvent(moved, originDay: originDay));
      }
      return;
    }

    final targetDay = _currentDay;
    final crossedDay = !TimeUtils.isSameDay(targetDay, originDay);

    if (stashedSource == null && hoverStash) {
      unawaited(_stashEvent(moved, originDay: originDay));
      return;
    }

    if (stashedSource != null) {
      if (hoverSide == null && dropInfo != null) {
        unawaited(
          _restoreStashedToDrop(
            stashedSource,
            dropInfo.node,
            dropInfo.anchor,
            hoverAfter,
          ),
        );
      } else if (hoverSide != null || crossedDay) {
        unawaited(_restoreStashedToDay(stashedSource, targetDay));
      }
      return;
    }

    if (hoverSide == null && dropInfo != null) {
      unawaited(
        _handleDrop(
          moved,
          dropInfo.node,
          dropInfo.anchor,
          hoverAfter,
          originDay: originDay,
        ),
      );
    } else if (crossedDay) {
      unawaited(_moveEventToDay(moved, targetDay, originDay: originDay));
    }
  }

  /// 拖入底部删除区直接删除日程，保留完整撤销恢复能力（含节点绑定与扩展元数据）。
  Future<void> _deleteDraggedEvent(
    Event event, {
    required DateTime originDay,
  }) async {
    final repo = ref.read(eventRepositoryProvider);
    final axisNotifier = ref.read(eventAxisProvider.notifier);
    final metaNotifier = ref.read(itemMetaProvider.notifier);
    final axisSnapshot = ref.read(eventAxisProvider);
    final metaSnapshot = metaNotifier.deleteMetas(<String>[
      ItemRef.forEvent(event.id),
    ]);

    await repo.deleteEvent(event.id);
    axisNotifier.unbindEvent(originDay, event.id);
    unawaited(HapticFeedback.mediumImpact());
    if (!mounted) return;
    _showBatchSnack(
      message: '已删除「${event.title}」',
      actionLabel: '撤销',
      onAction: () async {
        await repo.restore(event);
        axisNotifier.restoreSnapshot(axisSnapshot);
        metaNotifier.restoreSnapshot(metaSnapshot);
      },
    );
  }

  /// 将日程从当前列表移出并留存在悬浮暂存面板。
  Future<void> _stashEvent(Event event, {required DateTime originDay}) async {
    final axisNotifier = ref.read(eventAxisProvider.notifier);
    final axisSnapshot = ref.read(eventAxisProvider);
    final repo = ref.read(eventRepositoryProvider);
    final stashNotifier = ref.read(stashProvider.notifier);

    final stashed = StashedEvent(
      event: event,
      hadExplicitTime: axisNotifier.hasExplicitTime(event.id),
      explicitDurationMinutes: axisNotifier.explicitDurationOf(event.id),
      stashedAt: DateTime.now(),
    );

    await repo.deleteEvent(event.id);
    axisNotifier.detachEventFromNodes(originDay, event.id);
    stashNotifier.add(stashed);
    if (mounted && _stashCollapsed) {
      setState(() => _stashCollapsed = false);
    }
    unawaited(HapticFeedback.mediumImpact());
    if (!mounted) return;
    _showBatchSnack(
      message: '已暂存「${event.title}」到面板',
      actionLabel: '撤销',
      onAction: () async {
        stashNotifier.removeById(event.id);
        await repo.restore(event);
        axisNotifier.restoreSnapshot(axisSnapshot);
      },
    );
  }

  /// 将暂存面板里的日程拖回指定节点/顺序位置。
  Future<void> _restoreStashedToDrop(
    StashedEvent stashed,
    UnifiedFlowNode target,
    Event? anchor,
    bool after,
  ) async {
    final axis = ref.read(eventAxisProvider.notifier);
    final axisSnapshot = ref.read(eventAxisProvider);
    final axisState = ref.read(eventAxisProvider);
    final repo = ref.read(eventRepositoryProvider);
    final settings = ref.read(settingsProvider);
    final stashNotifier = ref.read(stashProvider.notifier);
    final day = _currentDay;
    final dayEvents = _currentEvents;

    final shiftedStart = DateTime(
      day.year,
      day.month,
      day.day,
      stashed.event.startTime.hour,
      stashed.event.startTime.minute,
    );
    final moved = stashed.event.copyWith(
      startTime: shiftedStart,
      endTime: shiftedStart.add(stashed.event.duration),
      updatedAt: DateTime.now(),
    );

    final removed = stashNotifier.removeById(stashed.event.id);
    if (stashed.explicitDurationMinutes != null) {
      axis.setExplicitDuration(moved.id, stashed.explicitDurationMinutes);
    }

    final nodes = axis.resolveUnifiedFlowNodes(day);
    final grouped = EventAxisNotifier.groupEventsByUnifiedNodes(
      dayEvents,
      nodes,
      axisState,
    );
    final group = List<Event>.from(grouped[target.nodeKey] ?? const <Event>[]);
    final order = group.where((e) => e.id != moved.id).toList();
    var idx = order.length;
    if (anchor != null) {
      final ai = order.indexWhere((e) => e.id == anchor.id);
      if (ai >= 0) idx = after ? ai + 1 : ai;
    }
    order.insert(idx, moved);

    // 拖入具体顺序位置时取消被放回项及排到无时刻项之后项的显式时刻标记
    bool timed(Event e) =>
        e.id != moved.id && axisState.explicitTimedEventIds.contains(e.id);
    final unflag = <String>{moved.id};
    var seenFree = false;
    for (final e in order) {
      if (timed(e)) {
        if (seenFree) unflag.add(e.id);
      } else {
        seenFree = true;
      }
    }
    for (final id in unflag) {
      axis.setExplicitTime(id, false);
    }
    final free = <Event>[
      for (final e in order)
        if (!axisState.explicitTimedEventIds.contains(e.id) ||
            unflag.contains(e.id))
          e,
    ];

    if (target.isPeriod) {
      final slot = target.periodSlot!;
      final starts = <DateTime>[];
      for (final e in free) {
        if (e.id == moved.id) {
          final r = EventAxisNotifier.buildSlotEventRange(
            day,
            slot,
            settings.defaultDurationMinutes,
            existingCountInSlot: group.length,
          );
          starts.add(r.start);
        } else {
          starts.add(e.startTime);
        }
      }
      starts.sort();
      for (var i = 1; i < starts.length; i++) {
        if (!starts[i].isAfter(starts[i - 1])) {
          starts[i] = starts[i - 1].add(const Duration(minutes: 1));
        }
      }
      axis.detachEventFromNodes(day, moved.id);
      for (var i = 0; i < free.length; i++) {
        final e = free[i];
        final nextEvent = e.copyWith(
          startTime: starts[i],
          endTime: starts[i].add(e.duration),
        );
        if (e.id == moved.id) {
          await repo.restore(nextEvent);
        } else if (e.startTime != starts[i]) {
          await repo.updateEvent(nextEvent);
        }
      }
    } else {
      await repo.restore(moved);
      axis.setNodeEventOrder(day, target.triggerNode!.id, [
        for (final e in order) e.id,
      ]);
    }

    unawaited(HapticFeedback.lightImpact());
    if (!mounted) return;
    _showBatchSnack(
      message: '已放回「${target.title}」',
      actionLabel: '撤销',
      onAction: () async {
        await repo.deleteEvent(moved.id);
        axis.restoreSnapshot(axisSnapshot);
        stashNotifier.insertAt(removed?.$1 ?? 0, removed?.$2 ?? stashed);
      },
    );
  }

  /// 将暂存面板里的日程放回指定日期（例如拖到跨日热区直接松手）。
  Future<void> _restoreStashedToDay(
    StashedEvent stashed,
    DateTime targetDay,
  ) async {
    final axis = ref.read(eventAxisProvider.notifier);
    final axisSnapshot = ref.read(eventAxisProvider);
    final repo = ref.read(eventRepositoryProvider);
    final stashNotifier = ref.read(stashProvider.notifier);

    final start = DateTime(
      targetDay.year,
      targetDay.month,
      targetDay.day,
      stashed.event.startTime.hour,
      stashed.event.startTime.minute,
    );
    final restored = stashed.event.copyWith(
      startTime: start,
      endTime: start.add(stashed.event.duration),
      updatedAt: DateTime.now(),
    );

    final removed = stashNotifier.removeById(stashed.event.id);
    await repo.restore(restored);
    if (stashed.hadExplicitTime) {
      axis.registerExplicitTimedEvent(
        restored.id,
        stashed.explicitDurationMinutes,
      );
    } else if (stashed.explicitDurationMinutes != null) {
      axis.setExplicitDuration(restored.id, stashed.explicitDurationMinutes);
    }
    unawaited(HapticFeedback.mediumImpact());
    if (!mounted) return;
    _showBatchSnack(
      message: '已放回 ${targetDay.month}月${targetDay.day}日',
      actionLabel: '撤销',
      onAction: () async {
        await repo.deleteEvent(restored.id);
        axis.restoreSnapshot(axisSnapshot);
        stashNotifier.insertAt(removed?.$1 ?? 0, removed?.$2 ?? stashed);
      },
    );
  }

  void _deleteStashedItem(StashedEvent item) {
    final stashNotifier = ref.read(stashProvider.notifier);
    final removed = stashNotifier.removeById(item.event.id);
    if (removed == null) return;
    unawaited(HapticFeedback.lightImpact());
    _showBatchSnack(
      message: '已移除暂存「${item.event.title}」',
      actionLabel: '撤销',
      onAction: () => stashNotifier.insertAt(removed.$1, removed.$2),
    );
  }

  /// 把日程拖到某节点内：[anchor] 为参照日程，[after] 表示插到其后；[anchor] 为空则追加到节点末尾。
  Future<void> _handleDrop(
    Event moved,
    UnifiedFlowNode target,
    Event? anchor,
    bool after, {
    required DateTime originDay,
  }) async {
    final axis = ref.read(eventAxisProvider.notifier);
    final axisState = ref.read(eventAxisProvider);
    final repo = ref.read(eventRepositoryProvider);
    final settings = ref.read(settingsProvider);
    final day = _currentDay;
    final dayEvents = _currentEvents;
    final crossedDay = !TimeUtils.isSameDay(day, originDay);

    final nodes = axis.resolveUnifiedFlowNodes(day);
    final grouped = EventAxisNotifier.groupEventsByUnifiedNodes(
      dayEvents,
      nodes,
      axisState,
    );
    final group = List<Event>.from(grouped[target.nodeKey] ?? const <Event>[]);
    final wasInTarget = !crossedDay && group.any((e) => e.id == moved.id);

    final order = group.where((e) => e.id != moved.id).toList();
    var idx = order.length;
    if (anchor != null) {
      final ai = order.indexWhere((e) => e.id == anchor.id);
      if (ai >= 0) idx = after ? ai + 1 : ai;
    }
    order.insert(idx, moved);

    if (wasInTarget) {
      final same =
          group.length == order.length &&
          [for (final e in group) e.id].join(',') ==
              [for (final e in order) e.id].join(',');
      if (same) return;
    }

    if (crossedDay) {
      axis.detachEventFromNodes(originDay, moved.id);
    }

    // 带显式时刻的日程总排在无时刻日程之前：被拖动者、以及排到无时刻项之后的有时刻项，改为按顺序排列（取消显式时刻）。
    bool timed(Event e) =>
        e.id != moved.id && axisState.explicitTimedEventIds.contains(e.id);
    final unflag = <String>{};
    if (axisState.explicitTimedEventIds.contains(moved.id)) {
      unflag.add(moved.id);
    }
    var seenFree = false;
    for (final e in order) {
      if (timed(e)) {
        if (seenFree) unflag.add(e.id);
      } else {
        seenFree = true;
      }
    }
    if (unflag.isNotEmpty) {
      axis.setExplicitTimes(unflag, false);
    }
    final free = <Event>[
      for (final e in order)
        if (!axisState.explicitTimedEventIds.contains(e.id) ||
            unflag.contains(e.id))
          e,
    ];

    if (target.isPeriod) {
      final slot = target.periodSlot!;
      final starts = <DateTime>[];
      for (final e in free) {
        if (e.id == moved.id && !wasInTarget) {
          final r = EventAxisNotifier.buildSlotEventRange(
            day,
            slot,
            settings.defaultDurationMinutes,
            existingCountInSlot: group.length,
          );
          starts.add(r.start);
        } else {
          starts.add(e.startTime);
        }
      }
      starts.sort();
      for (var i = 1; i < starts.length; i++) {
        if (!starts[i].isAfter(starts[i - 1])) {
          starts[i] = starts[i - 1].add(const Duration(minutes: 1));
        }
      }
      axis.detachEventFromNodes(day, moved.id);
      final updates = <Event>[];
      for (var i = 0; i < free.length; i++) {
        final e = free[i];
        if (e.startTime == starts[i]) continue;
        updates.add(
          e.copyWith(startTime: starts[i], endTime: starts[i].add(e.duration)),
        );
      }
      if (updates.isNotEmpty) {
        await repo.updateEvents(updates);
      }
    } else {
      if (crossedDay) {
        final shiftedStart = DateTime(
          day.year,
          day.month,
          day.day,
          moved.startTime.hour,
          moved.startTime.minute,
        );
        await repo.updateEvent(
          moved.copyWith(
            startTime: shiftedStart,
            endTime: shiftedStart.add(moved.duration),
          ),
        );
      }
      axis.setNodeEventOrder(day, target.triggerNode!.id, [
        for (final e in order) e.id,
      ]);
    }
    unawaited(HapticFeedback.lightImpact());
    if (crossedDay) {
      ref.read(undoStackProvider.notifier).push(UndoAction(before: moved));
      ref
          .read(uiEventBusProvider)
          .emit(
            ShowSnackEvent(
              message: '已移到 ${day.month}月${day.day}日',
              canUndo: true,
            ),
          );
    }
  }

  /// 拖拽落点：非拖拽态零开销直接透传 child（零 GlobalKey 注册），
  /// 拖拽态由 `_hoverZoneNotifier` 局部刷新 3dp 插入线，彻底避免拖拽期间触发 3 页重建。
  Widget _dropZone({
    required int pageIndex,
    required bool isInteractivePage,
    required String zoneKey,
    required UnifiedFlowNode node,
    required Event? anchor,
    bool? fixedAfter,
    bool? indicatorAfter,
    required Widget child,
  }) {
    if (!isInteractivePage || !_isItemDragging) return child;
    final scopedZoneKey = '$pageIndex:$zoneKey';
    final key = _zoneKeys.putIfAbsent(scopedZoneKey, GlobalKey.new);
    final dayDropZones = _dropZonesByPage.putIfAbsent(
      pageIndex,
      () => <String, _DropZoneInfo>{},
    );
    dayDropZones[zoneKey] = _DropZoneInfo(
      key: key,
      node: node,
      anchor: anchor,
      fixedAfter: fixedAfter,
    );
    return ValueListenableBuilder<({String? zoneKey, bool after})>(
      key: key,
      valueListenable: _hoverZoneNotifier,
      child: child,
      builder: (context, hover, builtChild) {
        if (hover.zoneKey != zoneKey) return builtChild!;
        final lineAfter = indicatorAfter ?? (anchor == null ? true : hover.after);
        return Stack(
          fit: StackFit.passthrough,
          clipBehavior: Clip.none,
          children: <Widget>[
            builtChild!,
            Positioned(
              left: AppConstants.timeAxisWidth,
              right: AppConstants.lg,
              top: lineAfter ? null : 0,
              bottom: lineAfter ? 0 : null,
              height: 3,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _draggableCard(Event event, Widget card) {
    final isSource = _draggingEvent?.id == event.id;
    final enabled = !_isBatchMode && !_isEditing;
    final display = isSource
        ? Opacity(opacity: AppConstants.dragSourceOpacity, child: card)
        : card;
    if (!enabled) return display;
    return Builder(
      builder: (rowCtx) => RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: <Type, GestureRecognizerFactory>{
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  duration: AppConstants.longPressDragDuration,
                ),
                (LongPressGestureRecognizer instance) {
                  instance.onLongPressStart = (details) =>
                      _startItemDrag(event, card, rowCtx, details);
                },
              ),
        },
        child: display,
      ),
    );
  }

  void _clearBatchBar() {
    if (_batchBarController.state?.ownerId == _batchBarOwnerId) {
      _batchBarController.state = null;
    }
  }

  GlobalKey _keyForBatchItem(String eventId) =>
      _batchItemKeys.putIfAbsent(eventId, GlobalKey.new);

  void _syncTimelineBatchActiveFlag(bool active) {
    if (!mounted) return;
    final ctrl = ref.read(timelineBatchModeActiveProvider.notifier);
    Future<void>.microtask(() {
      if (mounted && ctrl.mounted && ctrl.state != active) {
        ctrl.state = active;
      }
    });
  }

  void _exitBatchMode() {
    _isBatchMode = false;
    _isBatchSwiping = false;
    _selectedEventIds.clear();
    _batchItemKeys.clear();
    _clearBatchBar();
    _syncEditingFlag(_isEditing);
    _syncTimelineBatchActiveFlag(false);
  }

  Future<void> _toggleBatchModeFromHeader({bool enterOnly = false}) async {
    if (_isItemDragging) {
      _finishItemDrag(cancelled: true);
    }
    if (_isEditing) {
      await _commitEditor(continueNext: false);
      if (!mounted) return;
    }
    if (_isBatchMode) {
      if (!enterOnly) {
        setState(_exitBatchMode);
      }
      return;
    }
    if (_latestVisibleEvents.isEmpty) {
      _showBatchSnack(message: '当前日期暂无可多选的日程');
      return;
    }
    setState(() {
      _isBatchMode = true;
      _isBatchSwiping = false;
      _selectedEventIds.clear();
      _syncBatchBar();
    });
    _syncEditingFlag(true);
    _syncTimelineBatchActiveFlag(true);
  }

  void _toggleBatchSelection(String eventId) {
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      if (!_selectedEventIds.add(eventId)) {
        _selectedEventIds.remove(eventId);
      }
      _syncBatchBar();
    });
  }

  void _replaceBatchSelectionFromSwipe(Set<String> nextIds) {
    setState(() {
      _selectedEventIds
        ..clear()
        ..addAll(nextIds);
      _syncBatchBar();
    });
  }

  void _syncBatchBar() {
    if (!_isBatchMode) {
      _clearBatchBar();
      return;
    }
    final axisState = ref.read(eventAxisProvider);
    final selectedEvents = _latestVisibleEvents
        .where((e) => _selectedEventIds.contains(e.id))
        .toList(growable: false);
    final allSelectedDone =
        selectedEvents.isNotEmpty &&
        selectedEvents.every((e) => axisState.doneEventIds.contains(e.id));

    _batchBarController.state = BatchBarPayload(
      ownerId: _batchBarOwnerId,
      selectedCount: selectedEvents.length,
      allSelectedDone: allSelectedDone,
      onToggleDone: () => _batchToggleDone(selectedEvents, allSelectedDone),
      onPriority: () => unawaited(_batchSetPriority(selectedEvents)),
      onDelete: () => unawaited(_batchDelete(selectedEvents)),
    );
  }

  void _batchToggleDone(List<Event> selectedEvents, bool allSelectedDone) {
    if (selectedEvents.isEmpty) return;
    unawaited(HapticFeedback.lightImpact());
    ref
        .read(eventAxisProvider.notifier)
        .setEventsDone(selectedEvents.map((e) => e.id), !allSelectedDone);
    setState(_exitBatchMode);
  }

  Future<void> _batchSetPriority(List<Event> selectedEvents) async {
    if (selectedEvents.isEmpty) return;
    final picked = await showBatchPrioritySheet(
      context,
      selectedCount: selectedEvents.length,
    );
    if (!mounted || picked == null) return;
    final metaNotifier = ref.read(itemMetaProvider.notifier);
    final metaSnapshot = metaNotifier.batchSetPriority(
      selectedEvents.map((e) => ItemRef.forEvent(e.id)),
      picked,
    );
    setState(_exitBatchMode);
    _showBatchSnack(
      message: '已将 ${selectedEvents.length} 项设为「${picked.label}」',
      actionLabel: '撤销',
      onAction: () => metaNotifier.restoreSnapshot(metaSnapshot),
    );
  }

  Future<void> _batchDelete(List<Event> selectedEvents) async {
    if (selectedEvents.isEmpty) return;
    final repo = ref.read(eventRepositoryProvider);
    final axisNotifier = ref.read(eventAxisProvider.notifier);
    final metaNotifier = ref.read(itemMetaProvider.notifier);
    final axisSnapshot = ref.read(eventAxisProvider);
    final doomedIds = selectedEvents.map((e) => e.id).toList(growable: false);
    final metaSnapshot = metaNotifier.deleteMetas(
      doomedIds.map(ItemRef.forEvent),
    );
    // 单事务批量删除，彻底避免 N 次循环写库引发的 N 次连环全页重建
    await repo.deleteEvents(doomedIds);
    axisNotifier.unbindEvents(_currentDay, doomedIds);
    if (!mounted) return;
    setState(_exitBatchMode);
    _showBatchSnack(
      message: '已删除 ${selectedEvents.length} 项日程',
      actionLabel: '撤销',
      onAction: () async {
        for (final ev in selectedEvents) {
          await repo.restore(ev);
        }
        axisNotifier.restoreSnapshot(axisSnapshot);
        metaNotifier.restoreSnapshot(metaSnapshot);
      },
    );
  }

  void _showBatchSnack({
    required String message,
    String? actionLabel,
    FutureOr<void> Function()? onAction,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final target = UiScale.minTouchTargetOf(context);
    var acted = false;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: AppConstants.undoSnackbarDuration,
          content: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(message),
              if (actionLabel != null && onAction != null)
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: Size(target, target),
                    foregroundColor: Theme.of(context)
                        .colorScheme
                        .inversePrimary,
                  ),
                  onPressed: () {
                    if (acted) return;
                    acted = true;
                    messenger.hideCurrentSnackBar();
                    unawaited(Future<void>.value(onAction()));
                  },
                  child: Text(actionLabel),
                ),
            ],
          ),
        ),
      );
  }

  Widget _buildBatchTopBar({
    required double minTarget,
    required ColorScheme scheme,
  }) {
    final allSelected =
        _latestVisibleEvents.isNotEmpty &&
        _latestVisibleEvents.every((e) => _selectedEventIds.contains(e.id));
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppConstants.lg,
        AppConstants.sm,
        AppConstants.lg,
        AppConstants.xs,
      ),
      child: AppSurfaceCard(
        key: const Key('periodBatchTopBar'),
        color: scheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: _cardRadius,
        padding: const EdgeInsets.symmetric(
          horizontal: AppConstants.md,
          vertical: 4,
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '已选 ${_selectedEventIds.length} 项 · 左侧滑选',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
              ),
              onPressed: () {
                setState(() {
                  if (allSelected) {
                    _selectedEventIds.clear();
                  } else {
                    _selectedEventIds
                      ..clear()
                      ..addAll(_latestVisibleEvents.map((e) => e.id));
                  }
                  _syncBatchBar();
                });
              },
              child: Text(allSelected ? '全不选' : '全选'),
            ),
            TextButton(
              key: const Key('periodBatchDoneBtn'),
              style: TextButton.styleFrom(
                minimumSize: Size(minTarget, minTarget),
              ),
              onPressed: () => setState(_exitBatchMode),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.day == null) {
      ref.listen<DateTime>(currentDateProvider, (_, next) {
        _handleExternalDayChange(next);
      });
    }
    ref.listen<int>(timelineBatchToggleSignalProvider, (prev, next) {
      if (prev != null && prev != next) {
        if (widget.activeTabListenable?.value == false) return;
        unawaited(_toggleBatchModeFromHeader());
      }
    });
    if (ref.read(pendingTimelineEnterBatchProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (ref.read(pendingTimelineEnterBatchProvider)) {
          ref.read(pendingTimelineEnterBatchProvider.notifier).state = false;
          if (widget.activeTabListenable?.value != false) {
            unawaited(_toggleBatchModeFromHeader(enterOnly: true));
          }
        }
      });
    }
    // 仅订阅是否有暂存条目（布尔值），增删改暂存内容不再触发 3 个日页重建
    final hasStashedItems = ref.watch(stashProvider.select((s) => s.isNotEmpty));
    final dark = context.isDark;
    final scaffoldBg = dark
        ? Theme.of(context).scaffoldBackgroundColor
        : AppColors.listCanvas;
    final swipeEnabled =
        widget.onDayChange != null &&
        !_isItemDragging &&
        !_isEditing &&
        !_isBatchMode;

    final bodyContent = ColoredBox(
      color: scaffoldBg,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () {
          if (_isEditing) unawaited(_commitEditor(continueNext: false));
        },
        child: _wrapDragOverlay(
          NotificationListener<ScrollNotification>(
            onNotification: _onPageScrollNotification,
            child: PageView.builder(
              key: const Key('periodDaySwipeArea'),
              controller: _pageController,
              allowImplicitScrolling: _implicitScrollingReady,
              pageSnapping: true,
              physics: swipeEnabled
                  ? const PageScrollPhysics()
                  : const NeverScrollableScrollPhysics(),
              // 不设超大有限 itemCount（36525 × 非整数屏宽会触发 RenderSliverFixedExtentBoxAdaptor
              // 的浮点精度断言异常并输出 180 层堆栈，严重拖慢 Debug 首帧布局）。
              onPageChanged: _onPageChanged,
              itemBuilder: (context, index) {
                final isBridgeSlot =
                    _bridgePageIndex == index &&
                    _bridgeSourcePageIndex != null;
                final effectiveIndex = isBridgeSlot
                    ? _bridgeSourcePageIndex!
                    : index;
                final pageDay = _dateAt(effectiveIndex);
                final isPrimaryPage =
                    index == _settledPageIndex && !isBridgeSlot;
                final isInteractivePage =
                    effectiveIndex == _activePageIndex && !isBridgeSlot;
                final overrideEvents =
                    (widget.events != null &&
                            widget.day != null &&
                            TimeUtils.isSameDay(widget.day!, pageDay))
                        ? widget.events
                        : null;
                return RepaintBoundary(
                  key: ValueKey<String>(
                    'periodDayPage-$index-$effectiveIndex',
                  ),
                  child: _PeriodDayPage(
                    host: this,
                    slotIndex: index,
                    pageIndex: effectiveIndex,
                    day: pageDay,
                    overrideEvents: overrideEvents,
                    overrideNow: widget.now,
                    isBridgeSlot: isBridgeSlot,
                    isPrimaryPage: isPrimaryPage,
                    isInteractivePage: isInteractivePage,
                    hasStashedItems: hasStashedItems,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );

    final activeTab = widget.activeTabListenable;
    if (activeTab != null) {
      return ValueListenableBuilder<bool>(
        valueListenable: activeTab,
        builder: (context, isActiveTab, child) => PopScope(
          canPop: !isActiveTab || !_isBatchMode,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && isActiveTab && _isBatchMode) {
              setState(_exitBatchMode);
            }
          },
          child: child!,
        ),
        child: bodyContent,
      );
    }

    return PopScope(
      canPop: !_isBatchMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isBatchMode) {
          setState(_exitBatchMode);
        }
      },
      child: bodyContent,
    );
  }

  Widget _buildDayPageContent({
    required BuildContext context,
    required WidgetRef pageRef,
    required int slotIndex,
    required int pageIndex,
    required DateTime pageDay,
    required List<Event> dayEvents,
    required bool isToday,
    required DateTime? overrideNow,
    required bool isBridgeSlot,
    required bool isPrimaryPage,
    required bool isInteractivePage,
    required bool hasStashedItems,
  }) {
    if (isInteractivePage) {
      _dropZonesByPage[pageIndex]?.clear();
    }
    final axisState = pageRef.watch(eventAxisProvider);
    final axisNotifier = pageRef.read(eventAxisProvider.notifier);
    final activeNodeKey = pageRef.watch(activeUnifiedNodeKeyProvider);
    final theme = Theme.of(context);
    final tokens = theme.extension<TimelineTokens>()!;
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final minTarget = UiScale.minTouchTargetOf(context);
    final cardHeight = math.max(AppConstants.cardMinHeight, minTarget);
    final allSlots = axisState.activePeriodSlots;

    final allNodes = axisNotifier.resolveUnifiedFlowNodes(pageDay);
    final focusedNode = activeNodeKey == null
        ? null
        : allNodes.where((n) => n.nodeKey == activeNodeKey).firstOrNull;
    final grouped = EventAxisNotifier.groupEventsByUnifiedNodes(
      dayEvents,
      allNodes,
      axisState,
    );
    final doneIds = axisState.doneEventIds;

    // 单遍统计每个节点的活跃任务与完成数，彻底消除同一组数据 6 次重复过滤
    final activeItemsByNode = <String, List<Event>>{};
    final doneCountByNode = <String, int>{};
    final visibleNodes = <UnifiedFlowNode>[];
    String? firstActiveEventId;

    void inspectNode(UnifiedFlowNode node, {required bool alwaysInclude}) {
      final nodeItems = grouped[node.nodeKey] ?? const <Event>[];
      final active = <Event>[];
      var doneCount = 0;
      for (final ev in nodeItems) {
        if (doneIds.contains(ev.id)) {
          doneCount++;
        } else {
          active.add(ev);
        }
      }
      final allDone = nodeItems.isNotEmpty && doneCount == nodeItems.length;
      if (alwaysInclude || !allDone) {
        visibleNodes.add(node);
        activeItemsByNode[node.nodeKey] = active;
        doneCountByNode[node.nodeKey] = doneCount;
        if (firstActiveEventId == null && active.isNotEmpty) {
          firstActiveEventId = active.first.id;
        }
      }
    }

    if (focusedNode != null) {
      inspectNode(focusedNode, alwaysInclude: true);
    } else {
      for (final node in allNodes) {
        inspectNode(node, alwaysInclude: false);
      }
    }
    final lastVisibleNode = visibleNodes.isNotEmpty ? visibleNodes.last : null;

    // 仅在全部时段已归档且非单节点聚焦时收集未归入活跃触发器的日程
    List<Event> visibleUnassignedEvents = const <Event>[];
    int unassignedDoneCount = 0;
    int unassignedTotalCount = 0;
    if (allSlots.isEmpty && focusedNode == null) {
      final assignedIds = <String>{
        for (final list in grouped.values)
          for (final ev in list) ev.id,
      };
      final unassigned = EventAxisNotifier.sortNodeEvents(
        dayEvents
            .where((e) => !assignedIds.contains(e.id))
            .toList(growable: false),
        axisState,
      );
      unassignedTotalCount = unassigned.length;
      final activeUnassigned = <Event>[];
      for (final ev in unassigned) {
        if (doneIds.contains(ev.id)) {
          unassignedDoneCount++;
        } else {
          activeUnassigned.add(ev);
        }
      }
      visibleUnassignedEvents = activeUnassigned;
      if (firstActiveEventId == null && visibleUnassignedEvents.isNotEmpty) {
        firstActiveEventId = visibleUnassignedEvents.first.id;
      }
    }
    final archivedCount =
        axisState.archivedPeriodSlots.length +
        axisNotifier.resolveDay(pageDay).archivedNodes.length;

    final guideLineColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.65)
        : const Color(0xFFB5BECB);
    final scaffoldBg = dark
        ? theme.scaffoldBackgroundColor
        : AppColors.listCanvas;
    if (isInteractivePage) {
      _visibleEventsByPage[pageIndex] = <Event>[
        for (final node in visibleNodes)
          ...activeItemsByNode[node.nodeKey] ?? const <Event>[],
        ...visibleUnassignedEvents,
      ];
    }

    // 扁平化全部节点头、单张事件卡、新建热区与未分配项，让 SliverList.builder 实现单卡片级真懒加载
    final flatRows = <_PeriodFlatRow>[];
    for (int i = 0; i < visibleNodes.length; i++) {
      final node = visibleNodes[i];
      final nodeItems = grouped[node.nodeKey] ?? const <Event>[];
      final activeItems = activeItemsByNode[node.nodeKey] ?? const <Event>[];
      final doneInNode = doneCountByNode[node.nodeKey] ?? 0;
      final collapsed = node.isPeriod
          ? axisState.collapsedPeriodSlotIds.contains(node.periodSlot!.id)
          : node.triggerNode!.collapsed;
      final isFirst = i == 0;
      final isLast =
          i == visibleNodes.length - 1 && visibleUnassignedEvents.isEmpty;
      flatRows.add(
        _PeriodFlatRow.nodeHeader(
          node: node,
          isFirst: isFirst,
          isLast: isLast,
          collapsed: collapsed,
          totalCount: nodeItems.length,
          doneCount: doneInNode,
          firstActiveInNode: activeItems.isEmpty ? null : activeItems.first,
        ),
      );
      if (!collapsed) {
        for (final ev in activeItems) {
          flatRows.add(_PeriodFlatRow.nodeEvent(node: node, event: ev));
        }
        for (int k = 0; k < _emptyRowCount; k++) {
          flatRows.add(
            _PeriodFlatRow.quickAdd(
              node: node,
              emptyIndex: k,
              showBottomGuide: !(isLast && k == _emptyRowCount - 1),
            ),
          );
        }
      }
    }
    if (visibleUnassignedEvents.isNotEmpty) {
      flatRows.add(
        _PeriodFlatRow.unassignedHeader(
          isFirst: visibleNodes.isEmpty,
          doneCount: unassignedDoneCount,
          totalCount: unassignedTotalCount,
        ),
      );
      for (int idx = 0; idx < visibleUnassignedEvents.length; idx++) {
        flatRows.add(
          _PeriodFlatRow.unassignedEvent(
            event: visibleUnassignedEvents[idx],
            showBottomGuide: idx < visibleUnassignedEvents.length - 1,
          ),
        );
      }
    }

    final dayScrollController = isBridgeSlot
        ? (_bridgeScrollController ?? _scrollControllerFor(slotIndex))
        : _scrollControllerFor(slotIndex);
    final dayScrollViewKey = isBridgeSlot ? null : _scrollViewKeyFor(slotIndex);
    final showBatchBar = isInteractivePage && _isBatchMode;
    final Widget? headerWidget = showBatchBar
        ? _buildBatchTopBar(minTarget: minTarget, scheme: scheme)
        : (widget.topHeader != null && isPrimaryPage
              ? widget.topHeader
              : ProgressOverviewCard(
                  day: pageDay,
                  onOpenDeck: widget.onOpenDeck,
                  isPrimaryPage: isPrimaryPage,
                ));

    return ColoredBox(
      color: scaffoldBg,
      child: KeyedSubtree(
        key: dayScrollViewKey,
        child: CustomScrollView(
          key: isPrimaryPage ? const Key('periodTimelineList') : null,
          controller: dayScrollController,
          physics: (isInteractivePage && (_isItemDragging || _isBatchSwiping))
              ? const NeverScrollableScrollPhysics()
              : null,
          slivers: <Widget>[
            if (headerWidget != null) SliverToBoxAdapter(child: headerWidget),
            if (visibleNodes.isEmpty && visibleUnassignedEvents.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: allNodes.isNotEmpty
                      ? _buildAllDoneGuide(
                          context: context,
                          scheme: scheme,
                          isPrimaryPage: isPrimaryPage,
                        )
                      : _buildEmptyNodesGuide(
                          context: context,
                          pageDay: pageDay,
                          archivedCount: archivedCount,
                          minTarget: minTarget,
                          scheme: scheme,
                          isPrimaryPage: isPrimaryPage,
                        ),
                ),
              )
            else ...<Widget>[
              if (visibleNodes.isEmpty && allNodes.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: AppConstants.sm),
                    child: _buildEmptyNodesGuide(
                      context: context,
                      pageDay: pageDay,
                      archivedCount: archivedCount,
                      minTarget: minTarget,
                      scheme: scheme,
                      isPrimaryPage: isPrimaryPage,
                    ),
                  ),
                ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  0,
                  AppConstants.xs,
                  0,
                  lastVisibleNode != null ? 0 : AppConstants.xl * 3,
                ),
                sliver: SliverList.builder(
                  addAutomaticKeepAlives: false,
                  itemCount: flatRows.length,
                  itemBuilder: (context, i) {
                    final row = flatRows[i];
                    return switch (row.kind) {
                      _PeriodFlatRowKind.nodeHeader => _buildNodeHeaderRow(
                        context: context,
                        pageIndex: pageIndex,
                        pageDay: pageDay,
                        isInteractivePage: isInteractivePage,
                        node: row.node!,
                        isFirst: row.isFirst,
                        isLast: row.isLast,
                        collapsed: row.collapsed,
                        doneInNode: row.doneCount,
                        totalInNode: row.totalCount,
                        firstActiveInNode: row.event,
                        isToday: isToday,
                        overrideNow: overrideNow,
                        allSlots: allSlots,
                        tokens: tokens,
                        scheme: scheme,
                        guideLineColor: guideLineColor,
                        scaffoldBg: scaffoldBg,
                      ),
                      _PeriodFlatRowKind.nodeEvent =>
                        (isInteractivePage && _editingEventId == row.event!.id)
                            ? _buildEditingRow(
                                key: ValueKey<String>(
                                  'periodEdit-${row.event!.id}',
                                ),
                                timeLabel:
                                    axisState.explicitTimedEventIds.contains(
                                      row.event!.id,
                                    )
                                    ? TimeUtils.hhmm(row.event!.startTime)
                                    : '',
                                rowHeight: cardHeight,
                                minTarget: minTarget,
                                tokens: tokens,
                                scheme: scheme,
                                guideLineColor: guideLineColor,
                                scaffoldBg: scaffoldBg,
                                onDelete: () =>
                                    unawaited(_deleteEvent(row.event!)),
                              )
                            : _buildUnifiedBlockRow(
                                pageIndex: pageIndex,
                                isInteractivePage: isInteractivePage,
                                event: row.event!,
                                done: false,
                                isNextActive:
                                    row.event!.id == firstActiveEventId,
                                hasExplicitTime:
                                    axisState.explicitTimedEventIds.contains(
                                      row.event!.id,
                                    ),
                                explicitDurationMinutes:
                                    axisState.explicitDurationMinutes[row
                                        .event!
                                        .id],
                                triggerTitle: null,
                                blockHeight: cardHeight,
                                minTarget: minTarget,
                                tokens: tokens,
                                scheme: scheme,
                                guideLineColor: guideLineColor,
                                scaffoldBg: scaffoldBg,
                                dragNode: row.node,
                              ),
                      _PeriodFlatRowKind.quickAdd => _dropZone(
                        pageIndex: pageIndex,
                        isInteractivePage: isInteractivePage,
                        zoneKey: 'end:${row.node!.nodeKey}:${row.emptyIndex}',
                        node: row.node!,
                        anchor: null,
                        indicatorAfter: false,
                        child: _buildQuickAddRow(
                          slotIndex: slotIndex,
                          node: row.node!,
                          emptyIndex: row.emptyIndex,
                          isActive:
                              isInteractivePage &&
                              _editingEventId == null &&
                              _editingNodeKey == row.node!.nodeKey &&
                              _editingEmptyIndex == row.emptyIndex,
                          rowHeight: cardHeight,
                          tokens: tokens,
                          scheme: scheme,
                          guideLineColor: guideLineColor,
                          scaffoldBg: scaffoldBg,
                          showBottomGuide: row.showBottomGuide,
                        ),
                      ),
                      _PeriodFlatRowKind.unassignedHeader =>
                        _buildUnassignedHeaderRow(
                          context: context,
                          isPrimaryPage: isPrimaryPage,
                          isFirst: row.isFirst,
                          doneCount: row.doneCount,
                          totalCount: row.totalCount,
                          tokens: tokens,
                          scheme: scheme,
                          guideLineColor: guideLineColor,
                          scaffoldBg: scaffoldBg,
                        ),
                      _PeriodFlatRowKind.unassignedEvent =>
                        _buildUnifiedBlockRow(
                          pageIndex: pageIndex,
                          isInteractivePage: isInteractivePage,
                          event: row.event!,
                          done: false,
                          isNextActive: row.event!.id == firstActiveEventId,
                          hasExplicitTime:
                              axisState.explicitTimedEventIds.contains(
                                row.event!.id,
                              ),
                          explicitDurationMinutes:
                              axisState.explicitDurationMinutes[row.event!.id],
                          triggerTitle: null,
                          blockHeight: cardHeight,
                          minTarget: minTarget,
                          tokens: tokens,
                          scheme: scheme,
                          guideLineColor: guideLineColor,
                          scaffoldBg: scaffoldBg,
                          showBottomGuide: row.showBottomGuide,
                        ),
                    };
                  },
                ),
              ),
            ],
            if (lastVisibleNode != null)
              SliverFillRemaining(
                hasScrollBody: false,
                fillOverscroll: true,
                child: GestureDetector(
                  key: isPrimaryPage
                      ? const Key('periodSingleBlankHotzone')
                      : null,
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (_isBatchMode || _isItemDragging) return;
                    final dismissedAt = _lastDismissedByTapOutsideAt;
                    if (dismissedAt != null &&
                        DateTime.now().difference(dismissedAt) <
                            const Duration(milliseconds: 300)) {
                      return;
                    }
                    if (_isEditing) {
                      unawaited(_commitEditor(continueNext: false));
                    } else {
                      final isCollapsed = lastVisibleNode.isPeriod
                          ? axisState.collapsedPeriodSlotIds.contains(
                              lastVisibleNode.periodSlot!.id,
                            )
                          : lastVisibleNode.triggerNode!.collapsed;
                      if (isCollapsed) {
                        if (lastVisibleNode.isPeriod) {
                          axisNotifier.togglePeriodSlotCollapsed(
                            lastVisibleNode.periodSlot!.id,
                          );
                        } else {
                          axisNotifier.toggleCollapsed(
                            pageDay,
                            lastVisibleNode.triggerNode!.id,
                          );
                        }
                      }
                      _startEditNew(lastVisibleNode, 0);
                    }
                  },
                  child: SizedBox(
                    width: double.infinity,
                    height: hasStashedItems
                        ? AppConstants.xl * 5
                        : AppConstants.xl * 3,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _wrapDragOverlay(Widget content) {
    final minTarget = UiScale.minTouchTargetOf(context);
    final btnInset = math.max(
      0.0,
      AppConstants.lg - (minTarget - AppConstants.checkCircleSize) / 2,
    );
    final swipeGutterWidth =
        AppConstants.timeAxisWidth + btnInset + minTarget + 6.0;

    return Listener(
      key: _dragRootKey,
      behavior: HitTestBehavior.translucent,
      onPointerMove: _onDragPointerMove,
      onPointerUp: (_) => _finishItemDrag(cancelled: false),
      onPointerCancel: (_) => _finishItemDrag(cancelled: true),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          content,
          if (_isBatchMode)
            BatchSwipeSelectOverlay(
              gutterWidth: swipeGutterWidth,
              orderedIds: _latestVisibleEvents
                  .map((e) => e.id)
                  .toList(growable: false),
              keyForId: (id) => _batchItemKeys[id],
              isSelected: _selectedEventIds.contains,
              getSelectedSnapshot: () => Set<String>.from(_selectedEventIds),
              onToggleSingle: _toggleBatchSelection,
              onReplaceSelection: _replaceBatchSelectionFromSwipe,
              getScrollPosition: () {
                final ctrl = _scrollControllers[_activePageIndex];
                return (ctrl != null && ctrl.hasClients) ? ctrl.position : null;
              },
              viewportKey: _dragRootKey,
              onSwipingChanged: (swiping) {
                if (_isBatchSwiping != swiping && mounted) {
                  setState(() => _isBatchSwiping = swiping);
                }
              },
            ),
          if (_isItemDragging)
            ValueListenableBuilder<
              ({bool hoverDelete, bool hoverStash, CrossDaySide? crossDaySide})
            >(
              valueListenable: _dragDockNotifier,
              builder: (context, dock, _) => Positioned.fill(
                child: IgnorePointer(
                  child: Row(
                    children: <Widget>[
                      _crossDayZone(
                        side: CrossDaySide.left,
                        hovered: dock.crossDaySide == CrossDaySide.left,
                      ),
                      const Spacer(),
                      _crossDayZone(
                        side: CrossDaySide.right,
                        hovered: dock.crossDaySide == CrossDaySide.right,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (!_isItemDragging)
            Consumer(
              builder: (context, stashRef, _) {
                final items = stashRef.watch(stashProvider);
                if (items.isEmpty) return const SizedBox.shrink();
                return _buildStashPanel(items);
              },
            ),
          if (_isItemDragging)
            Consumer(
              builder: (context, stashRef, _) {
                final items = stashRef.watch(stashProvider);
                return ValueListenableBuilder<
                  ({
                    bool hoverDelete,
                    bool hoverStash,
                    CrossDaySide? crossDaySide,
                  })
                >(
                  valueListenable: _dragDockNotifier,
                  builder: (context, dock, _) => _buildDragBottomDock(
                    items,
                    hoverStash: dock.hoverStash,
                    hoverDelete: dock.hoverDelete,
                  ),
                );
              },
            ),
          if (_isItemDragging && _dragCardWidget != null)
            Positioned.fill(
              child: IgnorePointer(
                child: ValueListenableBuilder<Offset>(
                  valueListenable: _dragLocalPos,
                  child: RepaintBoundary(
                    child: ValueListenableBuilder<
                      ({
                        bool hoverDelete,
                        bool hoverStash,
                        CrossDaySide? crossDaySide,
                      })
                    >(
                      valueListenable: _dragDockNotifier,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(_cardRadius),
                          boxShadow: context.dragShadows.drag,
                        ),
                        child: _dragCardWidget,
                      ),
                      builder: (context, dock, cardChild) {
                        final scaled = AnimatedScale(
                          scale: dock.hoverDelete
                              ? 0.92
                              : AppConstants.dragCopyScale,
                          duration: AppMotion.resolve(context, AppMotion.fast),
                          curve: AppMotion.emphasized,
                          child: cardChild,
                        );
                        return dock.hoverDelete
                            ? Opacity(opacity: 0.72, child: scaled)
                            : scaled;
                      },
                    ),
                  ),
                  builder: (ctx, pos, floatingChild) {
                    return Align(
                      alignment: Alignment.topLeft,
                      child: Transform.translate(
                        offset: Offset(
                          pos.dx - _dragGrabOffset.dx,
                          pos.dy - _dragGrabOffset.dy,
                        ),
                        child: SizedBox(
                          width: _dragCardSize.width,
                          child: floatingChild,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 拖拽态底部双区操作坞：左侧紧凑暂存区 + 右侧红色删除区，左右避让跨日热区、无拥挤感。
  Widget _buildDragBottomDock(
    List<StashedEvent> items, {
    required bool hoverStash,
    required bool hoverDelete,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final crossDayWidth = UiScale.minTouchTargetOf(context);
    final isReceivingDrag = _draggingStashed == null;

    final stashBg = hoverStash
        ? scheme.primaryContainer
        : (isReceivingDrag
              ? Color.alphaBlend(
                  scheme.primary.withValues(alpha: dark ? 0.14 : 0.06),
                  dark ? scheme.surfaceContainerHigh : scheme.surface,
                )
              : (dark ? scheme.surfaceContainerHigh : scheme.surface));
    final stashBorder = hoverStash
        ? scheme.primary
        : (isReceivingDrag
              ? scheme.primary.withValues(alpha: dark ? 0.55 : 0.48)
              : scheme.outlineVariant.withValues(alpha: 0.8));
    final stashFg = hoverStash
        ? scheme.onPrimaryContainer
        : (isReceivingDrag ? scheme.primary : scheme.onSurfaceVariant);
    final stashLabel = hoverStash
        ? '松手暂存'
        : isReceivingDrag
        ? (items.isEmpty ? '暂存' : '暂存 · ${items.length}')
        : '保留暂存';

    return Positioned(
      left: crossDayWidth + 8,
      right: crossDayWidth + 8,
      bottom: AppConstants.inlineBarGap,
      child: IgnorePointer(
        child: Row(
          children: <Widget>[
            Expanded(
              child: AnimatedContainer(
                key: _stashPanelKey,
                duration: AppMotion.resolve(context, AppMotion.fast),
                curve: AppMotion.emphasized,
                constraints: const BoxConstraints(minHeight: 50),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: stashBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: stashBorder,
                    width: hoverStash ? 2.0 : 1.2,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: hoverStash
                          ? scheme.primary.withValues(
                              alpha: dark ? 0.28 : 0.20,
                            )
                          : const Color(0x26111827),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(
                      hoverStash
                          ? Icons.move_to_inbox_rounded
                          : Icons.inventory_2_outlined,
                      size: 18,
                      color: stashFg,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        stashLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: stashFg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: KeyedSubtree(
                key: _deleteZoneKey,
                child: DragDeleteDropZone(
                  key: const Key('periodDragDeleteZone'),
                  hovered: hoverDelete,
                  idleLabel: '删除',
                  hoveredLabel: '松手删除',
                  borderRadius: 16,
                  minHeight: 50,
                  expandWidth: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStashPanel(List<StashedEvent> items) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final crossDayWidth = UiScale.minTouchTargetOf(context);
    final isReceivingDrag = _isItemDragging && _draggingStashed == null;
    final collapsed = !isReceivingDrag && !_isItemDragging && _stashCollapsed;

    if (collapsed) {
      return Positioned(
        left: AppConstants.lg,
        bottom: AppConstants.inlineBarGap,
        child: Material(
          color: dark ? scheme.surfaceContainerHigh : scheme.surface,
          elevation: 4,
          shadowColor: const Color(0x2A111827),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
            side: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.8),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('stashPanelExpandBtn'),
            onTap: () {
              unawaited(HapticFeedback.selectionClick());
              setState(() => _stashCollapsed = false);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.inventory_2_outlined,
                    size: 16,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '暂存 · ${items.length}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.keyboard_arrow_up_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final leftMargin = _isItemDragging ? crossDayWidth + 8 : AppConstants.lg;
    // 非拖拽态右侧避让右下角悬浮入口（52dp + 16dp 边距 + 8dp 间距）
    final rightMargin = _isItemDragging
        ? crossDayWidth + 8
        : math.max(52.0, crossDayWidth) + AppConstants.backToNowRight + 8;

    final panelBg = _hoverStashPanel
        ? scheme.primaryContainer
        : (dark ? scheme.surfaceContainerHigh : scheme.surface);
    final panelBorder = _hoverStashPanel
        ? scheme.primary
        : (isReceivingDrag
              ? scheme.primary.withValues(alpha: 0.55)
              : scheme.outlineVariant.withValues(alpha: 0.85));

    final headerTitle = _hoverStashPanel
        ? '松手留存到面板'
        : isReceivingDrag
        ? (items.isEmpty ? '拖到此处暂存' : '拖到此处暂存 · ${items.length}')
        : '暂存面板 · ${items.length}';

    return Positioned(
      left: leftMargin,
      right: rightMargin,
      bottom: AppConstants.inlineBarGap,
      child: AnimatedContainer(
        duration: AppMotion.resolve(context, AppMotion.fast),
        curve: AppMotion.emphasized,
        decoration: BoxDecoration(
          color: panelBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: panelBorder,
            width: _hoverStashPanel ? 2.0 : 1.0,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: const Color(0x26111827),
              blurRadius: _hoverStashPanel ? 16 : 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  _hoverStashPanel
                      ? Icons.move_to_inbox_rounded
                      : Icons.inventory_2_outlined,
                  size: 16,
                  color: _hoverStashPanel
                      ? scheme.onPrimaryContainer
                      : scheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    headerTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: _hoverStashPanel
                          ? scheme.onPrimaryContainer
                          : scheme.onSurface,
                    ),
                  ),
                ),
                if (!isReceivingDrag && items.isNotEmpty)
                  Text(
                    '长按拖回',
                    style: AppTextStyles.caption.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                if (!_isItemDragging && items.isNotEmpty)
                  IconButton(
                    key: const Key('stashPanelCollapseBtn'),
                    tooltip: '收起暂存面板',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    color: scheme.onSurfaceVariant,
                    onPressed: () {
                      unawaited(HapticFeedback.selectionClick());
                      setState(() => _stashCollapsed = true);
                    },
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (items.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: _hoverStashPanel
                      ? scheme.primary.withValues(alpha: 0.12)
                      : scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Text(
                  _hoverStashPanel
                      ? '松手即可留存，切换日期后再长按拖回'
                      : '把日程拖到这里暂存，可跨天再拖回列表',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.caption.copyWith(
                    color: _hoverStashPanel
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: _isItemDragging
                    ? const NeverScrollableScrollPhysics()
                    : const BouncingScrollPhysics(),
                child: Row(
                  children: <Widget>[
                    for (int i = 0; i < items.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(width: 8),
                      _buildStashedChip(items[i]),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildStashedChip(StashedEvent item) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = context.isDark;
    final isSource = _draggingStashed?.event.id == item.event.id;
    final chipBg = dark
        ? scheme.surfaceContainerHighest
        : scheme.surfaceContainerLow;

    final chipBody = Container(
      key: Key('stashedChip_${item.event.id}'),
      constraints: const BoxConstraints(maxWidth: 168),
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: chipBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: Color(item.event.color),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              item.event.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w500,
                color: scheme.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 2),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _isItemDragging ? null : () => _deleteStashedItem(item),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                Icons.close_rounded,
                size: 14,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );

    final display = isSource
        ? Opacity(opacity: AppConstants.dragSourceOpacity, child: chipBody)
        : chipBody;

    if (_isBatchMode || _isEditing) return display;

    return Builder(
      builder: (chipCtx) => RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: <Type, GestureRecognizerFactory>{
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  duration: AppConstants.longPressDragDuration,
                ),
                (LongPressGestureRecognizer instance) {
                  instance.onLongPressStart = (details) =>
                      _startStashDrag(item, chipBody, chipCtx, details);
                },
              ),
        },
        child: display,
      ),
    );
  }

  Widget _crossDayZone({required CrossDaySide side, required bool hovered}) {
    final isLeft = side == CrossDaySide.left;
    final label = isLeft ? '前一天' : '后一天';
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: Key(isLeft ? 'periodCrossDayLeft' : 'periodCrossDayRight'),
      width: UiScale.minTouchTargetOf(context),
      color: scheme.secondary.withValues(
        alpha: hovered
            ? AppConstants.crossDayZoneHoverAlpha
            : AppConstants.crossDayZoneAlpha,
      ),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            isLeft ? Icons.chevron_left : Icons.chevron_right,
            size: AppConstants.crossDayZoneChevronSize,
            color: scheme.onSurface,
          ),
          Text(
            label.split('').join('\n'),
            textAlign: TextAlign.center,
            style: AppTextStyles.caption.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _moveEventToDay(
    Event event,
    DateTime targetDay, {
    required DateTime originDay,
  }) async {
    final axis = ref.read(eventAxisProvider.notifier);
    final repo = ref.read(eventRepositoryProvider);
    final undo = ref.read(undoStackProvider.notifier);
    final bus = ref.read(uiEventBusProvider);
    final start = DateTime(
      targetDay.year,
      targetDay.month,
      targetDay.day,
      event.startTime.hour,
      event.startTime.minute,
    );
    final updated = event.copyWith(
      startTime: start,
      endTime: start.add(event.duration),
    );
    axis.detachEventFromNodes(originDay, event.id);
    await repo.updateEvent(updated);
    undo.push(UndoAction(before: event));
    unawaited(HapticFeedback.mediumImpact());
    bus.emit(
      ShowSnackEvent(
        message: '已移到 ${start.month}月${start.day}日',
        canUndo: true,
      ),
    );
  }

  Widget _buildAllDoneGuide({
    required BuildContext context,
    required ColorScheme scheme,
    required bool isPrimaryPage,
  }) {
    final theme = Theme.of(context);
    final dark = context.isDark;
    final success = dark ? const Color(0xFF34D399) : const Color(0xFF059669);
    return Padding(
      key: isPrimaryPage ? const Key('periodAllDoneGuide') : null,
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.xl,
        vertical: AppConstants.lg,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: success.withValues(alpha: dark ? 0.18 : 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.check_rounded, size: 28, color: success),
            ),
            const SizedBox(height: 14),
            Text(
              '今日任务全部完成',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: scheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyNodesGuide({
    required BuildContext context,
    required DateTime pageDay,
    required int archivedCount,
    required double minTarget,
    required ColorScheme scheme,
    required bool isPrimaryPage,
  }) {
    final theme = Theme.of(context);
    return Padding(
      key: isPrimaryPage ? const Key('periodEmptyNodesGuide') : null,
      padding: const EdgeInsets.symmetric(
        horizontal: AppConstants.xl,
        vertical: AppConstants.lg,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.layers_outlined,
                size: 28,
                color: scheme.primary,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '暂无活跃时间段与节点',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              archivedCount > 0
                  ? '当前所有节点已归档（共 $archivedCount 个）。你可以一键恢复，或从屏幕左侧右滑新建时间段与触发器。'
                  : '从屏幕左侧向右滑动，或点击左上角节点入口，即可创建新的时间段或触发器节点。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            if (archivedCount > 0) ...<Widget>[
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                key: isPrimaryPage ? const Key('periodOpenArchivedBtn') : null,
                style: FilledButton.styleFrom(
                  minimumSize: Size(minTarget, minTarget),
                ),
                onPressed: () => unawaited(
                  showArchivedNodesSheet(context, selectedDate: pageDay),
                ),
                icon: const Icon(Icons.unarchive_outlined, size: 18),
                label: Text('查看已归档节点（$archivedCount）'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildUnassignedHeaderRow({
    required BuildContext context,
    required bool isPrimaryPage,
    required bool isFirst,
    required int doneCount,
    required int totalCount,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    const axisCenterX = AppConstants.timeAxisWidth / 2;
    final headerTopPad = isFirst ? 8.0 : 20.0;
    const headerHeight = 28.0;
    final dotCenterY = headerTopPad + headerHeight / 2;

    return Stack(
      key: isPrimaryPage ? const Key('periodUnassignedSection') : null,
      children: <Widget>[
        Positioned(
          left: axisCenterX - 0.625,
          top: isFirst ? dotCenterY : 0,
          bottom: 0,
          width: 1.25,
          child: ColoredBox(color: guideLineColor),
        ),
        Padding(
          padding: EdgeInsets.only(top: headerTopPad, bottom: 4),
          child: SizedBox(
            height: headerHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                SizedBox(
                  width: AppConstants.timeAxisWidth,
                  child: Center(
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: scheme.outline,
                        shape: BoxShape.circle,
                        border: Border.all(color: scaffoldBg, width: 1.5),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Row(
                    children: <Widget>[
                      Flexible(
                        flex: 0,
                        child: Text(
                          '未归入节点的日程',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.folderTitle.copyWith(
                            fontWeight: FontWeight.w600,
                            color: dark
                                ? scheme.onSurface
                                : AppColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ColoredBox(
                          color: dark
                              ? guideLineColor
                              : const Color(0xFFD5DCE6),
                          child: const SizedBox(height: 1),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(
                          left: 10,
                          right: AppConstants.lg,
                        ),
                        child: Text(
                          '$doneCount/$totalCount',
                          style: AppTextStyles.metaText.copyWith(
                            color: dark
                                ? tokens.axisLabel
                                : AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNodeHeaderRow({
    required BuildContext context,
    required int pageIndex,
    required DateTime pageDay,
    required bool isInteractivePage,
    required UnifiedFlowNode node,
    required bool isFirst,
    required bool isLast,
    required bool collapsed,
    required int doneInNode,
    required int totalInNode,
    required Event? firstActiveInNode,
    required bool isToday,
    required DateTime? overrideNow,
    required List<PeriodSlot> allSlots,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
  }) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final allNodeDone = totalInNode > 0 && doneInNode == totalInNode;
    final dotColor = allNodeDone
        ? const Color(0xFF10B981)
        : Color(node.colorArgb);
    const axisCenterX = AppConstants.timeAxisWidth / 2;
    final headerTopPad = isFirst ? 8.0 : 20.0;
    const headerHeight = 28.0;
    final dotCenterY = headerTopPad + headerHeight / 2;
    final hasCounter = totalInNode > 0;

    return _dropZone(
      pageIndex: pageIndex,
      isInteractivePage: isInteractivePage,
      zoneKey: 'head:${node.nodeKey}',
      node: node,
      anchor: firstActiveInNode,
      fixedAfter: false,
      child: GestureDetector(
        key: ValueKey<String>('nodeHeader-${node.nodeKey}'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          final axis = ref.read(eventAxisProvider.notifier);
          if (node.isPeriod) {
            axis.togglePeriodSlotCollapsed(node.periodSlot!.id);
          } else {
            axis.toggleCollapsed(pageDay, node.triggerNode!.id);
          }
        },
        child: Stack(
          children: <Widget>[
            if (!(isFirst && isLast && collapsed))
              Positioned(
                left: axisCenterX - 0.625,
                top: isFirst ? dotCenterY : 0,
                bottom: (isLast && collapsed) ? null : 0,
                height: (isLast && collapsed) ? dotCenterY : null,
                width: 1.25,
                child: ColoredBox(color: guideLineColor),
              ),
            Padding(
              padding: EdgeInsets.only(top: headerTopPad, bottom: 4),
              child: SizedBox(
                height: headerHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    SizedBox(
                      width: AppConstants.timeAxisWidth,
                      child: Center(
                        child: _PeriodNowDot(
                          node: node,
                          isToday: isToday,
                          overrideNow: overrideNow,
                          allSlots: allSlots,
                          dotColor: dotColor,
                          scaffoldBg: scaffoldBg,
                          dark: dark,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: <Widget>[
                          if (node.isTrigger) ...<Widget>[
                            Icon(
                              periodSlotIconAt(node.iconIndex),
                              size: 15,
                              color: Color(node.colorArgb),
                            ),
                            const SizedBox(width: 2),
                          ],
                          Flexible(
                            flex: 0,
                            child: Text(
                              node.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.folderTitle.copyWith(
                                fontWeight: FontWeight.w600,
                                color: dark
                                    ? scheme.onSurface
                                    : AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          if (node.isPeriod)
                            Flexible(
                              flex: 0,
                              child: Text(
                                node.rangeLabel!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.metaText.copyWith(
                                  color: dark
                                      ? tokens.axisLabel
                                      : AppColors.textSecondary,
                                ),
                              ),
                            )
                          else
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: dark
                                    ? scheme.surfaceContainerHigh
                                    : const Color(0xFFE9EEF4),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '无时段',
                                style: AppTextStyles.axisTick.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: dark
                                      ? tokens.axisLabel
                                      : AppColors.textSecondary,
                                ),
                              ),
                            ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ColoredBox(
                              color: dark
                                  ? guideLineColor
                                  : const Color(0xFFD5DCE6),
                              child: const SizedBox(height: 1),
                            ),
                          ),
                          if (hasCounter)
                            Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: Text(
                                '$doneInNode/$totalInNode',
                                maxLines: 1,
                                style: AppTextStyles.metaText.copyWith(
                                  color: allNodeDone
                                      ? const Color(0xFF10B981)
                                      : (dark
                                            ? tokens.axisLabel
                                            : AppColors.textSecondary),
                                ),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.only(
                              left: 4,
                              right: AppConstants.lg,
                            ),
                            child: Icon(
                              collapsed
                                  ? Icons.chevron_right_rounded
                                  : Icons.expand_more_rounded,
                              size: 18,
                              color: dark
                                  ? tokens.axisLabel
                                  : AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrackSlot({
    Key? key,
    String? timeLabel,
    Color? timeColor,
    VoidCallback? onTapTime,
    required TimelineTokens tokens,
    required Color guideLineColor,
    required Color scaffoldBg,
    bool showBottomGuide = true,
    double? halfLineStopHeight,
    required Widget child,
  }) {
    const axisCenterX = AppConstants.timeAxisWidth / 2;
    final hasTime = timeLabel != null && timeLabel.isNotEmpty;

    final timePill = Container(
      color: scaffoldBg,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      child: Text(
        timeLabel ?? '',
        textAlign: TextAlign.center,
        style: AppTextStyles.axisTick.copyWith(
          color: timeColor ?? tokens.axisLabel,
          fontWeight: FontWeight.w600,
          decoration: onTapTime != null ? TextDecoration.underline : null,
          decorationStyle: TextDecorationStyle.dotted,
        ),
      ),
    );

    return Stack(
      key: key,
      children: <Widget>[
        Positioned(
          left: axisCenterX - 0.625,
          top: 0,
          bottom: showBottomGuide ? 0 : null,
          height: showBottomGuide ? null : (halfLineStopHeight ?? 32.0),
          width: 1.25,
          child: ColoredBox(color: guideLineColor),
        ),
        Padding(
          padding: const EdgeInsets.only(
            top: AppConstants.cardGap / 2,
            bottom: AppConstants.cardGap / 2,
            right: AppConstants.lg,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              SizedBox(
                width: AppConstants.timeAxisWidth,
                child: hasTime
                    ? Center(
                        child: onTapTime != null
                            ? Tooltip(
                                message: '在刻度轴定位到 $timeLabel',
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: () {
                                    unawaited(HapticFeedback.selectionClick());
                                    onTapTime();
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                      horizontal: 2,
                                    ),
                                    child: timePill,
                                  ),
                                ),
                              )
                            : timePill,
                      )
                    : const SizedBox.shrink(),
              ),
              Expanded(child: child),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildUnifiedBlockRow({
    required int pageIndex,
    required bool isInteractivePage,
    required Event event,
    required bool done,
    required bool isNextActive,
    required bool hasExplicitTime,
    required int? explicitDurationMinutes,
    String? triggerTitle,
    required double blockHeight,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
    bool showBottomGuide = true,
    UnifiedFlowNode? dragNode,
  }) {
    final dark = context.isDark;
    final notesText = event.notes?.trim() ?? '';
    const circleSize = AppConstants.checkCircleSize;
    final btnInset = math.max(
      0.0,
      AppConstants.lg - (minTarget - circleSize) / 2,
    );
    final base = Color(event.color);
    final selectedAccent = EventBlockStyle.selectedBorder(base, dark: dark);

    final isBatchSelected =
        isInteractivePage && _isBatchMode && _selectedEventIds.contains(event.id);
    final isHighlighted = isNextActive && !done;
    final primaryAccent = dark ? scheme.primary : AppColors.primary;

    final Color fill;
    final Color borderColor;
    final Color titleColor;
    final Color metaColor;
    if (done) {
      fill = dark ? scheme.surfaceContainerLow : const Color(0xFFF1F5F9);
      borderColor = dark
          ? scheme.outlineVariant.withValues(alpha: 0.35)
          : const Color(0xFFE6EAF0);
      titleColor = dark
          ? scheme.onSurfaceVariant.withValues(alpha: 0.55)
          : const Color(0xFF94A3B8);
      metaColor = titleColor;
    } else if (isHighlighted) {
      fill = EventBlockStyle.fill(base, dark: dark);
      borderColor = dark
          ? selectedAccent.withValues(alpha: 0.38)
          : AppColors.lightRingFor(base);
      titleColor = EventBlockStyle.titleColor(base, dark: dark);
      metaColor = EventBlockStyle.metaColor(base, dark: dark);
    } else {
      fill = dark ? scheme.surfaceContainerLow : AppColors.cardSurface;
      borderColor = dark
          ? scheme.outlineVariant.withValues(alpha: 0.45)
          : const Color(0xFFE6EAF0);
      titleColor = dark ? scheme.onSurface : AppColors.textPrimary;
      metaColor = dark ? scheme.onSurfaceVariant : AppColors.textSecondary;
    }

    final cardFill = isBatchSelected
        ? scheme.primaryContainer.withValues(alpha: dark ? 0.30 : 0.38)
        : fill;
    final effectiveBorder = isBatchSelected ? primaryAccent : borderColor;

    // 使用轻量 DecoratedBox + GestureDetector 替代每张卡单独创建 Material/InkWell/IconButton/AnimatedContainer，
    // 极大降低单页日程卡首次构建与翻页预建成本。
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: cardFill,
        borderRadius: BorderRadius.circular(_cardRadius),
        border: Border.all(
          color: effectiveBorder,
          width: isBatchSelected ? 1.5 : 1.0,
        ),
      ),
      child: GestureDetector(
        key: ValueKey<String>('periodItem-${event.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: _isBatchMode
            ? () => _toggleBatchSelection(event.id)
            : () => unawaited(_openEventEditor(event)),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: blockHeight),
          child: Padding(
            padding: EdgeInsets.fromLTRB(btnInset, 6, AppConstants.lg, 6),
            child: Row(
              children: <Widget>[
                Semantics(
                  button: true,
                  label: _isBatchMode
                      ? (isBatchSelected ? '取消选择' : '选择')
                      : (done ? '标记为未完成' : '标记为已完成'),
                  child: GestureDetector(
                    key: ValueKey<String>('periodCheck-${event.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (_isBatchMode) {
                        _toggleBatchSelection(event.id);
                        return;
                      }
                      unawaited(HapticFeedback.lightImpact());
                      ref
                          .read(eventAxisProvider.notifier)
                          .toggleEventDone(event.id);
                    },
                    child: SizedBox(
                      width: minTarget,
                      height: minTarget,
                      child: Center(
                        child: Container(
                          width: circleSize,
                          height: circleSize,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _isBatchMode
                                ? (isBatchSelected
                                      ? primaryAccent
                                      : Colors.transparent)
                                : (done
                                      ? (dark
                                            ? Colors.white.withValues(
                                                alpha: 0.22,
                                              )
                                            : const Color(0xFFCBD5E1))
                                      : (isNextActive && !dark
                                            ? Colors.white
                                            : Colors.transparent)),
                            border: Border.all(
                              color: _isBatchMode
                                  ? (isBatchSelected
                                        ? Colors.transparent
                                        : (dark
                                              ? scheme.onSurfaceVariant
                                              : AppColors.textMuted))
                                  : (done
                                        ? Colors.transparent
                                        : (isHighlighted
                                              ? selectedAccent
                                              : (dark
                                                    ? scheme.onSurfaceVariant
                                                          .withValues(
                                                            alpha: 0.72,
                                                          )
                                                    : AppColors.textMuted))),
                              width: _isBatchMode
                                  ? 1.5
                                  : (isHighlighted ? 1.8 : 1.5),
                            ),
                          ),
                          child: (_isBatchMode ? isBatchSelected : done)
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 13,
                                  color: _isBatchMode
                                      ? scheme.onPrimary
                                      : Colors.white,
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              event.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.blockTitle.copyWith(
                                color: titleColor,
                                fontWeight: done
                                    ? FontWeight.w400
                                    : (isNextActive
                                          ? FontWeight.w600
                                          : FontWeight.w500),
                                decoration: done
                                    ? TextDecoration.lineThrough
                                    : null,
                                decorationColor: titleColor,
                              ),
                            ),
                          ),
                          if (isNextActive && !done) ...<Widget>[
                            const SizedBox(width: 8),
                            Container(
                              key: Key('periodNextBadge-${event.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: selectedAccent,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '下一步',
                                style: AppTextStyles.statusBadge.copyWith(
                                  color: dark
                                      ? const Color(0xFF111827)
                                      : Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (notesText.isNotEmpty ||
                          (triggerTitle != null &&
                              triggerTitle.isNotEmpty)) ...<Widget>[
                        const SizedBox(height: 2),
                        Wrap(
                          spacing: 8,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            if (triggerTitle != null && triggerTitle.isNotEmpty)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(
                                    Icons.bolt_rounded,
                                    size: 12,
                                    color: metaColor,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    triggerTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.metaText.copyWith(
                                      fontSize: 12,
                                      color: metaColor,
                                    ),
                                  ),
                                ],
                              ),
                            if (notesText.isNotEmpty)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(
                                    Icons.notes_rounded,
                                    size: 12,
                                    color: metaColor,
                                  ),
                                  const SizedBox(width: 4),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 180,
                                    ),
                                    child: Text(
                                      notesText,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.metaText.copyWith(
                                        fontSize: 12,
                                        color: metaColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ],
                      _ReactiveEventMetaBadges(
                        eventId: event.id,
                        color: metaColor,
                      ),
                    ],
                  ),
                ),
                if (explicitDurationMinutes != null) ...<Widget>[
                  const SizedBox(width: 6),
                  Text(
                    TimeUtils.durationLabel(
                      Duration(minutes: explicitDurationMinutes),
                    ),
                    style: AppTextStyles.metaText.copyWith(
                      fontSize: 12,
                      color: metaColor,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    final slot = _buildTrackSlot(
      timeLabel: hasExplicitTime ? TimeUtils.hhmm(event.startTime) : '',
      onTapTime: hasExplicitTime && widget.onJumpToTimeline != null
          ? () => widget.onJumpToTimeline!(event)
          : null,
      tokens: tokens,
      guideLineColor: guideLineColor,
      scaffoldBg: scaffoldBg,
      showBottomGuide: showBottomGuide,
      halfLineStopHeight: (blockHeight + AppConstants.cardGap) / 2,
      child: dragNode == null || done || !isInteractivePage
          ? card
          : _draggableCard(event, card),
    );
    final Widget rowWidget = dragNode == null
        ? slot
        : _dropZone(
            pageIndex: pageIndex,
            isInteractivePage: isInteractivePage,
            zoneKey: 'e:${event.id}',
            node: dragNode,
            anchor: event,
            child: slot,
          );
    if (isInteractivePage && _isBatchMode) {
      return KeyedSubtree(key: _keyForBatchItem(event.id), child: rowWidget);
    }
    return rowWidget;
  }

  Widget _buildQuickAddRow({
    required int slotIndex,
    required UnifiedFlowNode node,
    required int emptyIndex,
    required bool isActive,
    required double rowHeight,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
    required bool showBottomGuide,
  }) {
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);
    const circleSize = AppConstants.checkCircleSize;
    final btnInset = math.max(
      0.0,
      AppConstants.lg - (minTarget - circleSize) / 2,
    );
    final alignedTextGap = math.max(
      12.0,
      btnInset + minTarget - AppConstants.lg - circleSize,
    );
    final primaryAccent = dark ? scheme.primary : AppColors.primary;
    final subtleHintColor = dark ? tokens.axisLabel : AppColors.textSecondary;
    final dashColor = dark
        ? scheme.outlineVariant.withValues(alpha: 0.62)
        : const Color(0xFFBDC6D3);
    final idleFill = dark
        ? scheme.surfaceContainerLowest.withValues(alpha: 0.45)
        : Colors.white.withValues(alpha: 0.78);
    final activeFill = dark
        ? scheme.surfaceContainerLow
        : AppColors.cardSurface;
    final textStyle = AppTextStyles.todoBody.copyWith(
      color: dark ? scheme.onSurface : AppColors.textPrimary,
    );
    final hintLabel = node.isPeriod
        ? '点击写下${node.title}安排…'
        : '在「${node.title}」添加动作…';
    final inputHint = node.isPeriod ? '写下${node.title}安排…' : '输入动作…';

    // 非激活态走纯静态极简路径（0 AnimationController / 0 TapRegion / 0 Material），
    // 彻底消除每个节点新建行在切天预建时的额外控制器与图层开销。
    if (!isActive) {
      return _buildTrackSlot(
        key: ValueKey<String>('periodQuickAdd-${node.nodeKey}-$emptyIndex'),
        tokens: tokens,
        guideLineColor: guideLineColor,
        scaffoldBg: scaffoldBg,
        showBottomGuide: showBottomGuide,
        halfLineStopHeight: (rowHeight + AppConstants.cardGap) / 2,
        child: GestureDetector(
          key: ValueKey<String>('periodEmpty-${node.nodeKey}-$emptyIndex'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _startEditNew(node, emptyIndex),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: idleFill,
              borderRadius: BorderRadius.circular(_cardRadius),
            ),
            child: CustomPaint(
              painter: _DashedRRectPainter(
                color: dashColor,
                radius: _cardRadius,
                strokeWidth: 1.2,
              ),
              child: SizedBox(
                height: rowHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppConstants.lg,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      SizedBox(
                        width: circleSize,
                        height: 24,
                        child: Center(
                          child: Icon(
                            Icons.add_rounded,
                            size: 20,
                            color: subtleHintColor,
                          ),
                        ),
                      ),
                      SizedBox(width: alignedTextGap),
                      Expanded(
                        child: Text(
                          hintLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(color: subtleHintColor),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final innerContent = SizedBox(
      height: rowHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppConstants.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            SizedBox(
              width: circleSize,
              height: 24,
              child: Center(
                child: Container(
                  key: const ValueKey<String>('quickAddCircle'),
                  width: circleSize,
                  height: circleSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: primaryAccent,
                      width: 1.8,
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(width: alignedTextGap),
            Expanded(
              child: KeyedSubtree(
                key: ValueKey<String>(
                  'periodInlineInput-${node.nodeKey}-$emptyIndex',
                ),
                child: TextField(
                  key: const Key('periodInlineInput'),
                  controller: _textController,
                  focusNode: _focusNodeFor(node.nodeKey),
                  autofocus: true,
                  groupId: _quickAddTapGroupId,
                  onTap: () => _requestFocus(node.nodeKey),
                  onTapOutside: _handleTapOutside,
                  maxLines: 1,
                  minLines: 1,
                  textAlignVertical: TextAlignVertical.center,
                  textInputAction: TextInputAction.done,
                  cursorColor: primaryAccent,
                  style: textStyle,
                  decoration: InputDecoration(
                    hintText: inputHint,
                    hintStyle: textStyle.copyWith(color: subtleHintColor),
                    isDense: true,
                    filled: false,
                    contentPadding: EdgeInsets.zero,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                  onSubmitted: (_) =>
                      unawaited(_commitEditor(continueNext: false)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _textController,
              builder: (context, value, _) {
                final hasText = value.text.trim().isNotEmpty;
                return Material(
                  color: hasText
                      ? primaryAccent
                      : (dark
                            ? scheme.primaryContainer.withValues(alpha: 0.72)
                            : AppColors.primaryContainer),
                  borderRadius: BorderRadius.circular(8),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const Key('periodQuickAddConfirmBtn'),
                    onTap: () => unawaited(_commitEditor(continueNext: false)),
                    child: Container(
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      alignment: Alignment.center,
                      child: Text(
                        '添加',
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: hasText
                                  ? scheme.onPrimary
                                  : (dark
                                        ? scheme.onPrimaryContainer
                                        : primaryAccent),
                            ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );

    return _buildTrackSlot(
      key: _activeQuickAddKeyFor(slotIndex),
      tokens: tokens,
      guideLineColor: guideLineColor,
      scaffoldBg: scaffoldBg,
      showBottomGuide: showBottomGuide,
      halfLineStopHeight: (rowHeight + AppConstants.cardGap) / 2,
      child: TapRegion(
        groupId: _quickAddTapGroupId,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: activeFill,
            borderRadius: BorderRadius.circular(_cardRadius),
            border: Border.all(color: primaryAccent, width: 1.5),
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _requestFocus(node.nodeKey),
            child: innerContent,
          ),
        ),
      ),
    );
  }

  Widget _buildEditingRow({
    required Key key,
    required String timeLabel,
    required double rowHeight,
    required double minTarget,
    required TimelineTokens tokens,
    required ColorScheme scheme,
    required Color guideLineColor,
    required Color scaffoldBg,
    bool showBottomGuide = true,
    VoidCallback? onDelete,
  }) {
    final dark = context.isDark;
    final primaryAccent = dark ? scheme.primary : AppColors.primary;
    const circleSize = AppConstants.checkCircleSize;
    final btnInset = math.max(
      0.0,
      AppConstants.lg - (minTarget - circleSize) / 2,
    );
    final editFocusKey = 'edit:${_editingEventId ?? ""}';
    final compact = rowHeight < AppConstants.blockRangeHeight;
    final editTextStyle =
        (compact ? AppTextStyles.blockTitleSmall : AppTextStyles.blockTitle)
            .copyWith(color: tokens.blockTitle);

    return _buildTrackSlot(
      key: key,
      timeLabel: timeLabel,
      timeColor: primaryAccent,
      tokens: tokens,
      guideLineColor: guideLineColor,
      scaffoldBg: scaffoldBg,
      showBottomGuide: showBottomGuide,
      halfLineStopHeight: (rowHeight + AppConstants.cardGap) / 2,
      child: TapRegion(
        groupId: _quickAddTapGroupId,
        child: Container(
          decoration: BoxDecoration(
            color: dark ? scheme.surfaceContainerLow : AppColors.cardSurface,
            borderRadius: BorderRadius.circular(_cardRadius),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_cardRadius),
            border: Border.all(color: primaryAccent, width: 1.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: rowHeight),
            child: Padding(
              padding: EdgeInsets.fromLTRB(btnInset, 0, AppConstants.md, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: minTarget,
                      height: rowHeight,
                      child: Center(
                        child: Container(
                          width: circleSize,
                          height: circleSize,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: primaryAccent,
                              width: 1.8,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        key: const Key('periodInlineInput'),
                        controller: _textController,
                        focusNode: _focusNodeFor(editFocusKey),
                        autofocus: true,
                        groupId: _quickAddTapGroupId,
                        onTap: () => _requestFocus(editFocusKey),
                        onTapOutside: _handleTapOutside,
                        maxLines: 1,
                        minLines: 1,
                        textAlignVertical: TextAlignVertical.center,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) =>
                            unawaited(_commitEditor(continueNext: false)),
                        cursorColor: primaryAccent,
                        style: editTextStyle,
                        decoration: InputDecoration(
                          hintText: '写下安排…',
                          hintStyle: editTextStyle.copyWith(
                            fontWeight: FontWeight.w400,
                            color: dark
                                ? tokens.selectedCellText.withValues(
                                    alpha: 0.72,
                                  )
                                : tokens.axisLabel,
                          ),
                          isDense: true,
                          filled: false,
                          contentPadding: EdgeInsets.zero,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (onDelete != null)
                          TextButton(
                            key: const Key('periodDeleteBtn'),
                            style: TextButton.styleFrom(
                              minimumSize: Size(minTarget, rowHeight),
                              foregroundColor: scheme.error,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                            onPressed: onDelete,
                            child: const Text('删除'),
                          ),
                        TextButton(
                          key: const Key('periodInlineDone'),
                          style: TextButton.styleFrom(
                            minimumSize: Size(minTarget, rowHeight),
                            foregroundColor: primaryAccent,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: () =>
                              unawaited(_commitEditor(continueNext: false)),
                          child: const Text('完成'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 独立单日清单页：各自监听自己那一天的 `eventsProvider(day)`，
/// 确保 `PageView` 预构建邻页与滑行期间外层零重建、零空态闪白。
class _PeriodDayPage extends ConsumerWidget {
  const _PeriodDayPage({
    required this.host,
    required this.slotIndex,
    required this.pageIndex,
    required this.day,
    required this.overrideEvents,
    required this.overrideNow,
    required this.isBridgeSlot,
    required this.isPrimaryPage,
    required this.isInteractivePage,
    required this.hasStashedItems,
  });

  final _PeriodTimelineViewState host;
  final int slotIndex;
  final int pageIndex;
  final DateTime day;
  final List<Event>? overrideEvents;
  final DateTime? overrideNow;
  final bool isBridgeSlot;
  final bool isPrimaryPage;
  final bool isInteractivePage;
  final bool hasStashedItems;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dayEvents =
        overrideEvents ??
        (ref.watch(eventsProvider(day)).value ?? const <Event>[]);
    // 不再每分钟重建今日整页！仅跨零点切日时刷新，当前时段 9dp 发光圆点由 `_PeriodNowDot` 局部订阅。
    final isTodayDay = overrideNow != null
        ? TimeUtils.isSameDay(day, overrideNow!)
        : ref.watch(
            currentTimeProvider.select((t) => TimeUtils.isSameDay(day, t)),
          );

    return host._buildDayPageContent(
      context: context,
      pageRef: ref,
      slotIndex: slotIndex,
      pageIndex: pageIndex,
      pageDay: day,
      dayEvents: dayEvents,
      isToday: isTodayDay,
      overrideNow: overrideNow,
      isBridgeSlot: isBridgeSlot,
      isPrimaryPage: isPrimaryPage,
      isInteractivePage: isInteractivePage,
      hasStashedItems: hasStashedItems,
    );
  }
}

/// 隔离单张卡片的扩展元数据微标订阅，修改任意一条日程/待办元数据不再牵连 3 个日页全树重建。
class _ReactiveEventMetaBadges extends ConsumerWidget {
  const _ReactiveEventMetaBadges({
    required this.eventId,
    required this.color,
  });

  final String eventId;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meta = ref.watch(
      itemMetaProvider.select((s) => s.metaFor(ItemRef.forEvent(eventId))),
    );
    return ItemMetaBadges(meta: meta, color: color);
  }
}

/// 隔离 9dp 当前时段发光小圆点的分钟订阅：将「今天」页从每分钟全页重建（1440 次/天）
/// 降为仅跨时段边界时局部重绘 1 个 9dp 圆点（约 3 次/天）。
class _PeriodNowDot extends ConsumerWidget {
  const _PeriodNowDot({
    required this.node,
    required this.isToday,
    required this.overrideNow,
    required this.allSlots,
    required this.dotColor,
    required this.scaffoldBg,
    required this.dark,
  });

  final UnifiedFlowNode node;
  final bool isToday;
  final DateTime? overrideNow;
  final List<PeriodSlot> allSlots;
  final Color dotColor;
  final Color scaffoldBg;
  final bool dark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool isCurrentPeriod;
    if (!isToday || !node.isPeriod) {
      isCurrentPeriod = false;
    } else if (overrideNow != null) {
      isCurrentPeriod =
          EventAxisNotifier.matchPeriodSlotOrNull(overrideNow!, allSlots)?.id ==
          node.periodSlot!.id;
    } else {
      final slotId = node.periodSlot!.id;
      isCurrentPeriod = ref.watch(
        currentTimeProvider.select(
          (t) =>
              EventAxisNotifier.matchPeriodSlotOrNull(t, allSlots)?.id ==
              slotId,
        ),
      );
    }

    return Container(
      key: isCurrentPeriod ? Key('periodNowDot-${node.id}') : null,
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: dotColor,
        shape: BoxShape.circle,
        border: Border.all(color: scaffoldBg, width: 1.5),
        boxShadow: isCurrentPeriod
            ? <BoxShadow>[
                BoxShadow(
                  color: dotColor.withValues(alpha: dark ? 0.35 : 0.24),
                  spreadRadius: 3,
                ),
              ]
            : null,
      ),
    );
  }
}

enum _PeriodFlatRowKind {
  nodeHeader,
  nodeEvent,
  quickAdd,
  unassignedHeader,
  unassignedEvent,
}

class _PeriodFlatRow {
  const _PeriodFlatRow._({
    required this.kind,
    this.node,
    this.event,
    this.isFirst = false,
    this.isLast = false,
    this.collapsed = false,
    this.doneCount = 0,
    this.totalCount = 0,
    this.emptyIndex = 0,
    this.showBottomGuide = true,
  });

  const _PeriodFlatRow.nodeHeader({
    required UnifiedFlowNode node,
    required bool isFirst,
    required bool isLast,
    required bool collapsed,
    required int doneCount,
    required int totalCount,
    required Event? firstActiveInNode,
  }) : this._(
         kind: _PeriodFlatRowKind.nodeHeader,
         node: node,
         event: firstActiveInNode,
         isFirst: isFirst,
         isLast: isLast,
         collapsed: collapsed,
         doneCount: doneCount,
         totalCount: totalCount,
       );

  const _PeriodFlatRow.nodeEvent({
    required UnifiedFlowNode node,
    required Event event,
  }) : this._(
         kind: _PeriodFlatRowKind.nodeEvent,
         node: node,
         event: event,
       );

  const _PeriodFlatRow.quickAdd({
    required UnifiedFlowNode node,
    required int emptyIndex,
    required bool showBottomGuide,
  }) : this._(
         kind: _PeriodFlatRowKind.quickAdd,
         node: node,
         emptyIndex: emptyIndex,
         showBottomGuide: showBottomGuide,
       );

  const _PeriodFlatRow.unassignedHeader({
    required bool isFirst,
    required int doneCount,
    required int totalCount,
  }) : this._(
         kind: _PeriodFlatRowKind.unassignedHeader,
         isFirst: isFirst,
         doneCount: doneCount,
         totalCount: totalCount,
       );

  const _PeriodFlatRow.unassignedEvent({
    required Event event,
    required bool showBottomGuide,
  }) : this._(
         kind: _PeriodFlatRowKind.unassignedEvent,
         event: event,
         showBottomGuide: showBottomGuide,
       );

  final _PeriodFlatRowKind kind;
  final UnifiedFlowNode? node;
  final Event? event;
  final bool isFirst;
  final bool isLast;
  final bool collapsed;
  final int doneCount;
  final int totalCount;
  final int emptyIndex;
  final bool showBottomGuide;
}

/// 圆角虚线边框绘制器，用于明确表达「点击写下xx安排…」新建热区。
/// 按整型缩放尺寸与线宽 Record 缓存合并后的虚线 Path，零字符串分配、零重复 `computeMetrics()`。
class _DashedRRectPainter extends CustomPainter {
  const _DashedRRectPainter({
    required this.color,
    required this.radius,
    this.strokeWidth = 1.5,
  });

  final Color color;
  final double radius;
  final double strokeWidth;

  static const int _maxCacheEntries = 24;
  static final LinkedHashMap<(int, int, double, double), Path> _pathCache =
      LinkedHashMap<(int, int, double, double), Path>();

  static Path _resolveDashedPath(Size size, double radius, double strokeWidth) {
    final key = (
      (size.width * 10).round(),
      (size.height * 10).round(),
      radius,
      strokeWidth,
    );
    final cached = _pathCache.remove(key);
    if (cached != null) {
      _pathCache[key] = cached;
      return cached;
    }

    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    ).deflate(strokeWidth / 2);
    final basePath = Path()..addRRect(rrect);
    final dashedPath = Path();

    const dashWidth = 5.0;
    const dashGap = 4.0;
    for (final metric in basePath.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = math.min(distance + dashWidth, metric.length);
        dashedPath.addPath(metric.extractPath(distance, end), Offset.zero);
        distance += dashWidth + dashGap;
      }
    }

    _pathCache[key] = dashedPath;
    while (_pathCache.length > _maxCacheEntries) {
      _pathCache.remove(_pathCache.keys.first);
    }
    return dashedPath;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;
    canvas.drawPath(_resolveDashedPath(size, radius, strokeWidth), paint);
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.strokeWidth != strokeWidth;
}

class _DropZoneInfo {
  const _DropZoneInfo({
    required this.key,
    required this.node,
    required this.anchor,
    required this.fixedAfter,
  });

  final GlobalKey key;
  final UnifiedFlowNode node;
  final Event? anchor;
  final bool? fixedAfter;
}
