import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slotline/data/models/event_model.dart';
import 'package:slotline/providers/agenda_widget.dart';
import 'package:slotline/providers/providers.dart';

void main() {
  final day = DateTime(2026, 12, 26);
  final events = [
    for (final title in ['已处理', '下一项'])
      Event.create(
        title: title,
        startTime: day,
        endTime: day.add(const Duration(hours: 1)),
      ),
  ];

  test('今日安排只展示第一条未完成项，隐私模式不传标题', () {
    final done = {events.first.id};
    const visible = (dark: false, titles: true);
    final preview = buildAgendaPreview(day, events, done, visible);
    expect(preview.summary, '下一项');
    expect(preview.date, '2026-12-26');
    expect(preview.heading, contains('1 项待办'));
    expect(
      buildAgendaPreview(day, events, done, (
        dark: true,
        titles: false,
      )).summary,
      '已完成 1 / 2 项',
    );
    expect(
      buildAgendaPreview(
        day,
        events,
        events.map((e) => e.id).toSet(),
        visible,
      ).summary,
      '今日安排已全部完成',
    );
    expect(buildAgendaPreview(day, [], {}, visible).summary, '今天还没有安排');
  });

  test('组件外观和标题开关独立保存', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    ProviderContainer create() => ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    final original = create();
    original.read(widgetOptionsProvider.notifier).update(dark: true);
    original.read(widgetOptionsProvider.notifier).update(titles: false);
    original.dispose();
    final restored = create();
    addTearDown(restored.dispose);
    expect(restored.read(widgetOptionsProvider), (dark: true, titles: false));
  });
}
