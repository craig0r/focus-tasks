import 'package:core/src/local_date.dart';
import 'package:meta/meta.dart';

enum Freq { daily, weekly, monthly, yearly }

/// The subset of RFC 5545 RRULE that Focus Tasks produces and understands:
/// FREQ, INTERVAL, BYDAY (plain weekdays) and BYMONTHDAY (single day).
///
/// Milestone 2 only needs [firstOnOrAfter]; completing a recurring task
/// (next-instance logic) is added in Milestone 4.
@immutable
final class Rrule {
  const new({
    required this.freq,
    this.interval = 1,
    this.byDay = const [],
    this.byMonthDay,
  });

  factory parse(String value) {
    final parts = <String, String>{};
    for (final part in value.split(';')) {
      final kv = part.split('=');
      if (kv.length != 2) throw FormatException('Invalid RRULE part', part);
      parts[kv[0].toUpperCase()] = kv[1].toUpperCase();
    }
    final freq = Freq.values.firstWhere(
      (f) => f.name.toUpperCase() == parts['FREQ'],
      orElse: () => throw FormatException('Invalid FREQ', value),
    );
    return Rrule(
      freq: freq,
      interval: int.parse(parts['INTERVAL'] ?? '1'),
      byDay: [
        if (parts['BYDAY'] case final days?)
          for (final d in days.split(',')) _dayCodes.indexOf(d) + 1,
      ],
      byMonthDay: switch (parts['BYMONTHDAY']) {
        final d? => int.parse(d),
        null => null,
      },
    );
  }

  static const _dayCodes = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

  final Freq freq;
  final int interval;

  /// ISO weekdays (Monday = 1 … Sunday = 7).
  final List<int> byDay;
  final int? byMonthDay;

  /// The first date on or after [from] that satisfies the rule's day
  /// constraints. This becomes the series' first due date (DTSTART).
  LocalDate firstOnOrAfter(LocalDate from) {
    if (byDay.isNotEmpty) {
      var d = from;
      while (!byDay.contains(d.weekday)) {
        d = d.addDays(1);
      }
      return d;
    }
    if (byMonthDay case final day?) {
      var y = from.year;
      var m = from.month;
      // A day like the 31st is skipped in months that lack it (RFC 5545).
      for (var i = 0; i < 24; i++) {
        if (LocalDate.isValid(y, m, day)) {
          final candidate = LocalDate(y, m, day);
          if (!candidate.isBefore(from)) return candidate;
        }
        m++;
        if (m > 12) {
          m = 1;
          y++;
        }
      }
      throw StateError('BYMONTHDAY=$day never occurs');
    }
    return from;
  }

  @override
  bool operator ==(Object other) =>
      other is Rrule && other.toString() == toString();

  @override
  int get hashCode => toString().hashCode;

  @override
  String toString() => [
    'FREQ=${freq.name.toUpperCase()}',
    if (interval != 1) 'INTERVAL=$interval',
    if (byDay.isNotEmpty)
      'BYDAY=${byDay.map((d) => _dayCodes[d - 1]).join(',')}',
    if (byMonthDay != null) 'BYMONTHDAY=$byMonthDay',
  ].join(';');
}
