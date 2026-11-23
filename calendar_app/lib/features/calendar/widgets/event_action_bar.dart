import 'package:flutter/material.dart';

import '../../../core/widgets/ui_scale.dart';
import '../../../data/models/event_model.dart';
import '../../../providers/drag_provider.dart';

class EventActionBar extends StatelessWidget {
  const EventActionBar({
    super.key,
    required this.event,
    required this.onStart,
    required this.onEdit,
    required this.onClose,
  });

  final Event event;
  final void Function(DragMode mode, Offset position) onStart;
  final VoidCallback onEdit;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final target = UiScale.minTouchTargetOf(context);
    return Material(
      key: const Key('eventActionBar'),
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    event.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  key: const Key('closeEventActions'),
                  tooltip: '取消选中',
                  style: IconButton.styleFrom(
                    minimumSize: Size(target, target),
                  ),
                  onPressed: onClose,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                for (final entry in [
                  (DragMode.resizingTop, '开始', 'actionResizeTop'),
                  (DragMode.moving, '移动', 'actionMove'),
                  (DragMode.resizingBottom, '结束', 'actionResizeBottom'),
                ])
                  Semantics(
                    label: '拖动调整${entry.$2}，也可点编辑输入时间',
                    child: Listener(
                      key: Key(entry.$3),
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (event) =>
                          onStart(entry.$1, event.position),
                      child: SizedBox(
                        width: target,
                        height: target,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.drag_indicator, size: 20),
                            Text(
                              entry.$2,
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                IconButton(
                  key: const Key('editSelectedEvent'),
                  tooltip: '编辑记录',
                  style: IconButton.styleFrom(
                    minimumSize: Size(target, target),
                  ),
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
