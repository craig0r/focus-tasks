import 'package:meta/meta.dart';

/// A calendar date with no time or zone (stored as `YYYY-MM-DD`).
/// Used for `due_date` and `my_day_date`, matching To Do semantics.
@immutable
final class LocalDate implements Comparable<LocalDate> {
  new(this.year, this.month, this.day) {
    final check = DateTime.utc(year, month, day);
    if (check.year != year || check.month != month || check.day != day) {
      throw ArgumentError('Invalid date $year-$month-$day');
    }
  }

  /// The calendar date of [dateTime] as-is (no zone conversion).
  factory fromDateTime(DateTime dateTime) =>
      LocalDate(dateTime.year, dateTime.month, dateTime.day);

  factory parse(String value) {
    final match = _pattern.firstMatch(value);
    if (match == null) throw FormatException('Invalid date', value);
    return LocalDate(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    );
  }

  static final _pattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  final int year;
  final int month;
  final int day;

  /// ISO weekday: Monday = 1 … Sunday = 7.
  int get weekday => _asUtc.weekday;

  DateTime get _asUtc => DateTime.utc(year, month, day);

  LocalDate addDays(int days) =>
      LocalDate.fromDateTime(DateTime.utc(year, month, day + days));

  /// Adds calendar months, clamping the day to the target month's length
  /// (31 Jan + 1 month = 28/29 Feb).
  LocalDate addMonths(int months) {
    final index = year * 12 + (month - 1) + months;
    final y = index ~/ 12;
    final m = index % 12 + 1;
    final last = daysInMonth(y, m);
    return LocalDate(y, m, day > last ? last : day);
  }

  LocalDate addYears(int years) => addMonths(years * 12);

  int daysUntil(LocalDate other) => other._asUtc.difference(_asUtc).inDays;

  static int daysInMonth(int year, int month) =>
      DateTime.utc(year, month + 1, 0).day;

  static bool isValid(int year, int month, int day) =>
      month >= 1 && month <= 12 && day >= 1 && day <= daysInMonth(year, month);

  @override
  int compareTo(LocalDate other) => _asUtc.compareTo(other._asUtc);

  bool isBefore(LocalDate other) => compareTo(other) < 0;
  bool isAfter(LocalDate other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is LocalDate &&
      other.year == year &&
      other.month == month &&
      other.day == day;

  @override
  int get hashCode => Object.hash(year, month, day);

  @override
  String toString() =>
      '${year.toString().padLeft(4, '0')}-'
      '${month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';
}
