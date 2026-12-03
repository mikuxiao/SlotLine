import 'package:flutter/material.dart';

import '../../../data/models/event_model.dart';
import '../pages/item_editor_page.dart';

/// 兼容入口：统一转发至方案 4 全屏编辑页 [ItemEditorPage]。
Future<void> showEventEditSheet(BuildContext context, Event event) =>
    showEventEditorPage(context, event);
