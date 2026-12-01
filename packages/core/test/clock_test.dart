import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  test('today is the Toronto date, not the UTC date', () {
    // 23:30 EST on 30 Nov = 04:30 UTC on 1 Dec.
    final clock = FixedClock.local(2026, 11, 30, 23, 30);
    expect(clock.nowUtc().day, 1);
    expect(clock.today(), LocalDate(2026, 11, 30));
  });

  test('zone is configurable', () {
    final clock = FixedClock(DateTime.utc(2026, 12, 1, 4, 30), zone: 'UTC');
    expect(clock.today(), LocalDate(2026, 12, 1));
  });

  test('atLocal converts with the right offset either side of DST', () {
    final clock = FixedClock.local(2026, 3, 1);
    expect(
      clock.atLocal(LocalDate(2026, 3, 7), 9),
      DateTime.utc(2026, 3, 7, 14),
      reason: 'EST is UTC-5',
    );
    expect(
      clock.atLocal(LocalDate(2026, 3, 9), 9),
      DateTime.utc(2026, 3, 9, 13),
      reason: 'EDT is UTC-4',
    );
  });

  test('atLocal in the spring-forward gap shifts forward', () {
    final clock = FixedClock.local(2026, 3, 1);
    // 02:30 does not exist on 8 Mar 2026 in Toronto; 03:30 EDT = 07:30 UTC.
    expect(
      clock.atLocal(LocalDate(2026, 3, 8), 2, 30),
      DateTime.utc(2026, 3, 8, 7, 30),
    );
  });

  test('atLocal in the fall-back overlap picks the first (EDT) 01:30', () {
    final clock = FixedClock.local(2026, 10, 1);
    // 01:30 happens twice on 1 Nov 2026; the earlier one is 05:30 UTC.
    expect(
      clock.atLocal(LocalDate(2026, 11, 1), 1, 30),
      DateTime.utc(2026, 11, 1, 5, 30),
    );
  });

  test('FixedClock.local reports a plain UTC DateTime', () {
    final now = FixedClock.local(2026, 12, 2, 10).nowUtc();
    expect(now.runtimeType, DateTime(0).runtimeType);
    expect(now, DateTime.utc(2026, 12, 2, 15));
    expect(DateTime.utc(2026, 12, 2, 15), now);
  });

  test('SystemClock defaults to America/Toronto', () {
    expect(const SystemClock().location.name, 'America/Toronto');
  });
}
