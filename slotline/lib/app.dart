import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/app_theme.dart';
import 'core/widgets/swipe_right_back_scope.dart';
import 'core/widgets/ui_scale.dart';
import 'features/calendar/pages/day_view_page.dart';
import 'features/settings/pages/cloud_backup_page.dart';
import 'features/settings/pages/data_backup_transfer_page.dart';
import 'features/settings/pages/data_maintenance_page.dart';
import 'features/settings/pages/local_backup_page.dart';
import 'features/settings/pages/network_activity_page.dart';
import 'features/settings/pages/other_exchange_page.dart';
import 'features/settings/pages/settings_page.dart';
import 'features/settings/pages/widget_settings_page.dart';
import 'providers/backup_provider.dart';
import 'providers/event_axis_provider.dart';
import 'providers/file_shelf_provider.dart';
import 'providers/floating_agenda.dart';
import 'providers/item_meta_provider.dart';
import 'providers/providers.dart';
import 'providers/settings_provider.dart';
import 'providers/stash_provider.dart';

class _AutoBackupLifecycleObserver with WidgetsBindingObserver {
  _AutoBackupLifecycleObserver(this._onCheckDue);

  final VoidCallback _onCheckDue;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.resumed) {
      _onCheckDue();
    }
  }
}

/// 真后台 WorkManager 定时备份 + 生命周期过期补跑双保险协调器：
/// - 同步挂接 `slotline/backup_worker` 通道响应 Android WorkManager 无头后台唤醒；
/// - 监听全部业务数据源自动标脏（涵盖主界面、桌面小组件与悬浮窗改动）；
/// - 监听本地与网盘定时规则变化自动同步至原生 WorkManager；
/// - 切后台与回前台时兜底检查过期未跑的定时任务，应对国产 ROM 后台限制。
final _autoBackupCoordinatorProvider = Provider<void>((ref) {
  final controller = ref.read(backupControllerProvider);

  // 必须同步注册通道，保证在 widgetBridgeProvider 发送 ready 前后台 Worker 通道已就绪。
  BackupController.workerChannel.setMethodCallHandler(
    controller.handleWorkerMethodCall,
  );

  void markDirty(Object? prev, Object? next) {
    if (prev != next) {
      controller.markDirty();
    }
  }

  ref.listen(eventMutationRevisionProvider, markDirty);
  ref.listen(eventAxisProvider, markDirty);
  ref.listen(fileShelfProvider, markDirty);
  ref.listen(itemMetaProvider, markDirty);
  ref.listen(stashProvider, markDirty);
  ref.listen(shelfStashProvider, markDirty);
  ref.listen(settingsProvider, markDirty);

  // 仅在定时调度关键参数变动时同步 WorkManager（不影响正常标脏或上次备份时间更新）。
  ref.listen(
    localBackupSettingsProvider.select(
      (s) => (
        s.autoSchedule,
        s.scheduleHour,
        s.scheduleMinute,
        s.scheduleWeekday,
        s.customIntervalMinutes,
      ),
    ),
    (prev, next) {
      if (prev != next) {
        unawaited(controller.syncNativeBackupSchedules());
      }
    },
  );
  ref.listen(
    cloudBackupSettingsProvider.select(
      (s) => (
        s.isConfigured,
        s.autoSchedule,
        s.scheduleHour,
        s.scheduleMinute,
        s.scheduleWeekday,
        s.customIntervalMinutes,
        s.wifiOnly,
      ),
    ),
    (prev, next) {
      if (prev != next) {
        unawaited(controller.syncNativeBackupSchedules());
      }
    },
  );

  unawaited(controller.syncNativeBackupSchedules());

  final observer = _AutoBackupLifecycleObserver(() {
    unawaited(controller.maybeRunAutoBackupsOnLifecycle());
  });
  WidgetsBinding.instance.addObserver(observer);
  ref.onDispose(() {
    BackupController.workerChannel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(observer);
  });
});

/// 应用壳（§6.1）：亮／暗两套主题取 §9.1 token，主题跟随设置（默认 system）。
class CalendarApp extends ConsumerWidget {
  const CalendarApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 精确订阅主题与文字缩放模式，避免修改默认时长、吸附、打卡开关等无关设置时
    // 重建整棵 MaterialApp 根树。
    // 先挂载定时备份协调器（注册 WorkManager 回调通道），再发小组件引擎 ready 信号。
    ref.watch(_autoBackupCoordinatorProvider);
    if (supportsFloatingAgenda) {
      ref.watch(floatingAgendaProvider);
      ref.watch(widgetBridgeProvider);
    }
    final (themeModeSetting, textScaleMode) = ref.watch(
      settingsProvider.select((s) => (s.themeMode, s.textScaleMode)),
    );
    final themeMode = switch (themeModeSetting) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    return MaterialApp(
      navigatorKey: appNavigatorKey,
      title: '轻刻',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: themeMode == ThemeMode.light ? null : AppTheme.dark(),
      themeMode: themeMode,
      // 方案 A：保住设备真实屏宽，由 UiScale 对文字做分层限幅（普通页面 ≤1.30x、
      // 时间轴 ≤1.15x），不再放大整棵画布，从根源避免窄屏与大字号下挤爆布局；
      // 按钮最小触控尺寸（48dp）已直接内置到 AppTheme 缓存单例中，避免首帧重复拷贝整套 ThemeData。
      builder: (context, child) => UiScale(
        textScaleMode: textScaleMode,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const DayViewPage(),
      onGenerateRoute: (routeSettings) {
        Widget? page;
        switch (routeSettings.name) {
          case WidgetSettingsPage.routeName:
            page = const WidgetSettingsPage();
          case SettingsPage.routeName:
            page = const SettingsPage();
          case DataBackupTransferPage.routeName:
            page = const DataBackupTransferPage();
          case LocalBackupPage.routeName:
            page = const LocalBackupPage();
          case CloudBackupPage.routeName:
            page = const CloudBackupPage();
          case OtherExchangePage.routeName:
            page = const OtherExchangePage();
          case DataMaintenancePage.routeName:
            page = const DataMaintenancePage();
          case NetworkActivityPage.routeName:
            page = const NetworkActivityPage();
        }
        if (page != null) {
          return SwipeBackPageRoute<void>(
            settings: routeSettings,
            builder: (_) => page!,
          );
        }
        return null;
      },
    );
  }
}
