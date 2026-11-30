import 'dart:math';

import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  group('newId', () {
    test('produces UUIDv7 carrying the clock timestamp', () {
      final clock = FixedClock(DateTime.utc(2026, 11, 30, 12));
      final id = newId(clock: clock);
      expect(isUuidV7(id), isTrue, reason: id);
      expect(uuidV7Millis(id), clock.nowUtc().millisecondsSinceEpoch);
    });

    test('ids sort by creation time', () {
      final clock = FixedClock(DateTime.utc(2026));
      final first = newId(clock: clock);
      clock.advance(const Duration(milliseconds: 1));
      final second = newId(clock: clock);
      expect(first.compareTo(second), lessThan(0));
    });

    test('ids are unique', () {
      final ids = {for (var i = 0; i < 1000; i++) newId()};
      expect(ids, hasLength(1000));
    });
  });

  test('newNodeId is 16 lowercase hex chars', () {
    expect(newNodeId(Random(1)), matches(RegExp(r'^[0-9a-f]{16}$')));
  });

  group('LocalDate', () {
    test('parses and formats ISO dates', () {
      final d = LocalDate.parse('2026-03-08');
      expect(d.toString(), '2026-03-08');
      expect(d, LocalDate(2026, 3, 8));
    });

    test('rejects invalid dates', () {
      expect(() => LocalDate(2026, 2, 29), throwsArgumentError);
      expect(() => LocalDate.parse('2026-3-8'), throwsFormatException);
    });

    test('accepts leap day', () {
      expect(LocalDate(2028, 2, 29).addDays(1), LocalDate(2028, 3, 1));
    });

    test('addDays across DST change is exact (no time component)', () {
      // 2026-03-08 is the America/Toronto spring-forward date.
      expect(LocalDate(2026, 3, 7).addDays(2), LocalDate(2026, 3, 9));
      expect(LocalDate(2026, 3, 7).daysUntil(LocalDate(2026, 3, 9)), 2);
    });

    test('weekday is ISO (Mon=1, Sun=7)', () {
      expect(LocalDate(2026, 11, 30).weekday, DateTime.monday);
      expect(LocalDate(2026, 11, 29).weekday, DateTime.sunday);
    });
  });
}
