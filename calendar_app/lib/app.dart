import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/app_theme.dart';
import 'core/widgets/ui_scale.dart';
import 'features/calendar/pages/day_view_page.dart';
import 'features/settings/pages/settings_page.dart';
import 'providers/settings_provider.dart';

/// 应用壳（§6.1）：亮／暗两套主题取 §9.1 token，主题跟随设置（默认 system）。
class CalendarApp extends ConsumerWidget {
  const CalendarApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final themeMode = switch (settings.themeMode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    return MaterialApp(
      title: '日程',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      // 方案 A：保住设备真实屏宽，由 UiScale 对文字做分层限幅（普通页面 ≤1.30x、
      // 时间轴 ≤1.15x），不再放大整棵画布，从根源避免窄屏与大字号下挤爆布局。
      builder: (context, child) => UiScale(
        textScaleMode: settings.textScaleMode,
        child: Builder(
          builder: (context) {
            final theme = Theme.of(context);
            final target = UiScale.minTouchTargetOf(context);
            final minimum = ButtonStyle(
              minimumSize: WidgetStatePropertyAll(Size(target, target)),
              visualDensity: VisualDensity.standard,
            );
            return Theme(
              data: theme.copyWith(
                textButtonTheme: TextButtonThemeData(
                  style: (theme.textButtonTheme.style ?? const ButtonStyle())
                      .merge(minimum),
                ),
                iconButtonTheme: IconButtonThemeData(
                  style: (theme.iconButtonTheme.style ?? const ButtonStyle())
                      .merge(minimum),
                ),
              ),
              child: child ?? const SizedBox.shrink(),
            );
          },
        ),
      ),
      home: const DayViewPage(),
      routes: <String, WidgetBuilder>{
        SettingsPage.routeName: (_) => const SettingsPage(),
      },
    );
  }
}
