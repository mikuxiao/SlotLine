import 'package:calendar_app/data/models/event_model.dart';
import 'package:calendar_app/features/calendar/widgets/event_layer.dart';
import 'package:calendar_view/calendar_view.dart' as cv;
import 'package:flutter_test/flutter_test.dart';

final _day = DateTime(2026, 11, 19);
DateTime _time(int minutes) =>
    DateTime(_day.year, _day.month, _day.day, 0, minutes);

Event _event(String id, int start, int end) => Event(
  id: id,
  title: 'Event $id',
  startTime: _time(start),
  endTime: _time(end),
  color: Event.defaultColorArgb,
  notes: 'Notes $id',
  createdAt: _day,
  updatedAt: _day,
);

List<LibOrganizedEvent> _arrange(
  List<Event> events, {
  DateTime? day,
  int startHour = 0,
  double heightPerMinute = 1,
}) => const DayOverlapArranger().arrange(
  events: toLibEvents(events),
  height: (1440 - startHour * 60) * heightPerMinute,
  width: 300,
  heightPerMinute: heightPerMinute,
  startHour: startHour,
  calendarViewDate: day ?? _day,
);

Map<String, LibOrganizedEvent> _byId(List<LibOrganizedEvent> events) => {
  for (final event in events) domainOf(event.events.single)!.id: event,
};

void main() {
  group('calendar_view event adapter', () {
    test('preserves the original domain objects and display metadata', () {
      final first = _event('a', 9 * 60, 10 * 60);
      final second = _event('b', 11 * 60, 12 * 60);
      final input = [first, second];
      final adapted = toLibEvents(input);

      expect(adapted, hasLength(2));
      expect(domainOf(adapted.first), same(first));
      expect(domainOf(adapted.last), same(second));
      expect(adapted.first.date, _day);
      expect(adapted.first.endDate, _day);
      expect(adapted.first.startTime, first.startTime);
      expect(adapted.first.endTime, first.endTime);
      expect(adapted.first.title, first.title);
      expect(adapted.first.description, first.notes);
      expect(adapted.first.color.toARGB32(), first.color);
      expect(adapted.first.isFullDayEvent, isFalse);
      expect(input, [first, second]);
      expect(domainOf(LibEvent(date: _day, title: 'No domain')), isNull);
    });

    test('23:00–24:00 excludes the next date but fills the last hour', () {
      final event = _event('late', 23 * 60, 1440);
      final lib = toLibEvent(event);
      final controller = cv.EventController<Event>()..add(lib);
      addTearDown(controller.dispose);

      expect(lib.endDate, _day);
      expect(lib.isFullDayEvent, isFalse);
      expect(controller.getEventsOnDay(_time(1440)), isEmpty);
      final tile = _arrange([event]).single;
      expect(tile.startDuration, _time(23 * 60));
      expect(tile.endDuration, _time(1440));
      expect(tile.top, 1380);
      expect(tile.bottom, 0);
      expect(1440 - tile.top - tile.bottom, 60);
      expect(_arrange([event], day: _time(1440)), isEmpty);
      expect(domainOf(tile.events.single), same(event));
      expect(event.endTime, _time(1440));
    });

    test('00:00–24:00 remains a timed event with all 1440 minutes', () {
      final event = _event('whole-day', 0, 1440);
      final lib = toLibEvent(event);
      final controller = cv.EventController<Event>()..add(lib);
      addTearDown(controller.dispose);

      expect(lib.isFullDayEvent, isFalse);
      expect(lib.endTime!.isBefore(event.endTime), isTrue);
      expect(controller.getEventsOnDay(_day, includeFullDayEvents: false), [
        lib,
      ]);
      expect(controller.getEventsOnDay(_time(1440)), isEmpty);
      final tile = _arrange([event], heightPerMinute: 2).single;
      expect(tile.top, 0);
      expect(tile.bottom, 0);
      expect(tile.startDuration, _day);
      expect(tile.endDuration, _time(1440));
      expect(tile.endDuration.difference(tile.startDuration).inMinutes, 1440);
      expect(domainOf(lib), same(event));
      expect(event.startTime, _day);
      expect(event.endTime, _time(1440));
      expect(event.isAllDay, isFalse);
    });

    test('only exact midnight is excluded from the ending date', () {
      final event = _event(
        'after-midnight',
        1380,
        1440,
      ).copyWith(endTime: _time(1440).add(const Duration(seconds: 30)));
      final lib = toLibEvent(event);
      expect(lib.endDate, _time(1440));
      expect(lib.endTime, event.endTime);
      expect(lib.occursOnDate(_time(1440)), isTrue);
    });

    test('cross-day events are clipped independently on both dates', () {
      final event = _event('overnight', 23 * 60, 25 * 60);
      final lib = toLibEvent(event);
      final controller = cv.EventController<Event>()..add(lib);
      addTearDown(controller.dispose);
      expect(lib.isRangingEvent, isTrue);
      expect(controller.getEventsOnDay(_day), [lib]);
      expect(controller.getEventsOnDay(_time(1440)), [lib]);

      final first = _arrange([event]).single;
      expect(first.calendarViewDate, _day);
      expect(first.top, 1380);
      expect(first.bottom, 0);
      expect(first.startDuration, event.startTime);
      expect(first.endDuration, _time(1440));

      final second = _arrange([event], day: _time(1440)).single;
      expect(second.calendarViewDate, _time(1440));
      expect(second.top, 0);
      expect(second.bottom, 1380);
      expect(second.startDuration, _time(1440));
      expect(second.endDuration, event.endTime);
      expect(domainOf(first.events.single), same(event));
      expect(domainOf(second.events.single), same(event));
      expect(_arrange([event], day: _time(-1440)), isEmpty);
      expect(_arrange([event], day: _time(2880)), isEmpty);
    });

    test('multi-day midnight range fills intermediate days only', () {
      final event = _event('multi-day', 0, 3 * 1440);
      final lib = toLibEvent(event);
      expect(lib.isFullDayEvent, isFalse);
      expect(lib.endDate, _time(2 * 1440));
      expect(lib.occursOnDate(_time(3 * 1440)), isFalse);

      final tile = _arrange([event], day: _time(1440)).single;
      expect(tile.top, 0);
      expect(tile.bottom, 0);
      expect(tile.startDuration, _time(1440));
      expect(tile.endDuration, _time(2 * 1440));
      expect(domainOf(tile.events.single), same(event));
      expect(_arrange([event], day: _time(3 * 1440)), isEmpty);
    });

    test('empty, invalid and boundary-touching intervals are omitted', () {
      expect(_arrange([]), isEmpty);
      expect(
        _arrange([
          _event('ends-at-start', -60, 0),
          _event('starts-at-end', 1440, 1500),
          _event('empty', 600, 600),
          _event('reversed', 700, 600),
        ]),
        isEmpty,
      );
    });

    test('startHour offsets geometry and clips events before the view', () {
      final tiles = _byId(
        _arrange(
          [
            _event('hidden', 7 * 60, 8 * 60),
            _event('clipped', 7 * 60, 9 * 60),
            _event('later', 10 * 60, 11 * 60),
          ],
          startHour: 8,
          heightPerMinute: 2,
        ),
      );
      expect(tiles.keys, ['clipped', 'later']);
      expect(tiles['clipped']!.startDuration, _time(8 * 60));
      expect(tiles['clipped']!.endDuration, _time(9 * 60));
      expect(tiles['clipped']!.top, 0);
      expect(tiles['clipped']!.bottom, 1800);
      expect(tiles['later']!.top, 240);
      expect(tiles['later']!.bottom, 1560);
    });
  });

  group('day overlap arrangement', () {
    test('transitive groups use peak concurrency and inset right/bottom', () {
      final a = _event('a', 540, 600);
      final b = _event('b', 585, 645);
      final c = _event('c', 630, 720);
      final input = [c, a, b];
      final tiles = _byId(_arrange(input));

      expect(tiles.keys, ['a', 'b', 'c']);
      expect(tiles['a']!.left, 0);
      expect(tiles['a']!.right, 150);
      expect(tiles['b']!.left, 150);
      expect(tiles['b']!.right, 0);
      expect(tiles['c']!.left, 0);
      expect(tiles['c']!.right, 150);
      expect(tiles['a']!.top, 540);
      expect(tiles['a']!.bottom, 840);
      expect(1440 - tiles['a']!.top - tiles['a']!.bottom, 60);
      expect(300 - tiles['b']!.left - tiles['b']!.right, 150);
      expect(input, [c, a, b]);
    });

    test('touching endpoints reuse a column without counting as overlap', () {
      final tiles = _arrange([_event('a', 540, 600), _event('b', 600, 660)]);
      for (final tile in tiles) {
        expect(tile.left, 0);
        expect(tile.right, 0);
      }
    });

    test('off-day overlaps do not consume columns on the current day', () {
      final a = _event('a', -180, 60);
      final b = _event('b', -120, 120);
      final c = _event('c', -90, 0);
      final tiles = _byId(_arrange([c, b, a]));
      expect(tiles.keys, ['a', 'b']);
      expect(tiles['a']!.left, 0);
      expect(tiles['a']!.right, 150);
      expect(tiles['b']!.left, 150);
      expect(tiles['b']!.right, 0);
      expect(tiles['a']!.startDuration, _day);
      expect(domainOf(tiles['a']!.events.single), same(a));
    });

    test('equal intervals keep deterministic columns across input orders', () {
      final a = _event('a', 540, 660);
      final b = _event('b', 540, 660);
      final c = _event('c', 540, 660);
      for (final input in [
        [c, b, a],
        [a, c, b],
        [b, a, c],
      ]) {
        final tiles = _byId(_arrange(input));
        expect(tiles['a']!.left, 0);
        expect(tiles['a']!.right, 200);
        expect(tiles['b']!.left, 100);
        expect(tiles['b']!.right, 100);
        expect(tiles['c']!.left, 200);
        expect(tiles['c']!.right, 0);
      }
    });

    test('more than three simultaneous events stay within the canvas', () {
      final tiles = _arrange([
        for (final id in ['d', 'c', 'b', 'a']) _event(id, 540, 660),
      ]);
      expect(tiles, hasLength(4));
      for (final tile in tiles) {
        expect(300 - tile.left - tile.right, 100);
        expect(tile.left, inInclusiveRange(0, 200));
        expect(tile.right, inInclusiveRange(0, 200));
      }
    });
  });
}
