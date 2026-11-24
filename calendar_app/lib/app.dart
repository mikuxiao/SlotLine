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
    final themeMode = switch (ref.watch(settingsProvider).themeMode) {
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
      // 备案5 的短块档位（17／26.5／41.5dp）由字号 1.0 实算，故子树内部锁死不随
      // 系统字体单独膨胀；系统调大字体时由 UiScale 把整棵 UI 一起等比放大。
      builder: (context, child) => UiScale(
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
