import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:infinite_calendar_view/infinite_calendar_view.dart' as icv;

import '../../../core/constants/app_constants.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/inline_input_provider.dart';
import '../../../providers/providers.dart';
import '../widgets/back_to_now.dart';
import '../widgets/bottom_nav_bar.dart';
import '../widgets/calendar_body.dart';
import '../widgets/inline_input_bar.dart';
import '../widgets/week_strip.dart';

/// 日视图主页（§6.2，D33–D46）：Scaffold 无 AppBar、无常驻 FAB（D37），
/// 结构＝Column（WeekStrip ＋ Expanded(CalendarBody) ＋ BottomNavBar）＋ Stack 叠 BackToNow。
class DayViewPage extends ConsumerStatefulWidget {
  const DayViewPage({super.key});

  @override
  ConsumerState<DayViewPage> createState() => _DayViewPageState();
}

class _DayViewPageState extends ConsumerState<DayViewPage> {
  static const _timelineItemIndex = 1;

  final _controller = icv.EventsController();
  final _bodyKey = GlobalKey<CalendarBodyState>();

  /// 滚动停下 150ms 的广播（D40 判定入口）
  final _scrollSettled = ValueNotifier<int>(0);

  @override
  void dispose() {
    _controller.dispose();
    _scrollSettled.dispose();
    super.dispose();
  }

  /// 库的捏合缩放回传 heightPerMinute，数值＝zoomLevel（§11.1：60dp 基准下两者相等）
  void _onZoomChanged(double heightPerMinute) {
    ref.read(zoomLevelProvider.notifier).state = heightPerMinute
        .clamp(AppConstants.minZoom, AppConstants.maxZoom)
        .toDouble();
  }

  void _onNavTap(int index) {
    if (index == _timelineItemIndex) return;
    final label = BottomNavBar.items[index].label;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('$label 将在后续里程碑开放'),
        behavior: SnackBarBehavior.floating,
        duration: AppConstants.undoSnackbarDuration,
      ));
  }

  @override
  Widget build(BuildContext context) {
    final day = ref.watch(currentDateProvider);
    final events = ref.watch(eventsProvider(day)).value ?? const <Event>[];
    final heightPerMinute = ref.watch(heightPerMinuteProvider);
    final snapMinutes = ref.watch(snapMinutesProvider);
    final now = ref.watch(currentTimeProvider);
    final inputOpen =
        ref.watch(inlineInputProvider.select((s) => s != null));

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Column(
              children: <Widget>[
                const WeekStrip(),
                Expanded(
                  child: CalendarBody(
                    key: _bodyKey,
                    controller: _controller,
                    day: day,
                    events: events,
                    heightPerMinute: heightPerMinute,
                    snapMinutes: snapMinutes,
                    now: now,
                    onZoomChanged: _onZoomChanged,
                    onScrollIdle: () => _scrollSettled.value++,
                    // T8 内联创建桥（§8.1）：开＝写入选区，被点掉＝提交或取消
                    onSlotSelection: (selection) {
                      if (selection == null) {
                        submitInlineInput(ref);
                      } else {
                        ref.read(inlineInputProvider.notifier)
                            .syncSelection(selection);
                      }
                    },
                  ),
                ),
                BottomNavBar(
                  currentIndex: _timelineItemIndex,
                  onTapItem: _onNavTap,
                ),
              ],
            ),
            // 输入态不出现回当前药丸，二者都占右下角（§6.3 层级）
            if (!inputOpen)
              BackToNow(bodyKey: _bodyKey, scrollSettled: _scrollSettled),
            InlineInputBar(controller: _controller),
          ],
        ),
      ),
    );
  }
}
