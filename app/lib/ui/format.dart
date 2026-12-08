import 'package:core/core.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "Fri 27 Nov" (adds the year when it is not this year).
String formatDate(LocalDate d, LocalDate today) {
  final base = '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
  return d.year == today.year ? base : '$base ${d.year}';
}

/// "Today", "Tomorrow", "Yesterday", else [formatDate].
String formatDue(LocalDate d, LocalDate today) {
  if (d == today) return 'Today';
  if (d == today.addDays(1)) return 'Tomorrow';
  if (d == today.addDays(-1)) return 'Yesterday';
  return formatDate(d, today);
}

/// "From yesterday" / "From Mon 7 Dec": when a task carried over in My Day
/// was added to it.
String formatCarriedOver(LocalDate added, LocalDate today) =>
    added == today.addDays(-1)
    ? 'From yesterday'
    : 'From ${formatDate(added, today)}';

/// "3:00 PM" in the clock's zone.
String formatTime(DateTime instant, Clock clock) {
  final t = clock.localTime(instant);
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// "Fri 27 Nov, 3:00 PM".
String formatReminder(DateTime instant, Clock clock) {
  final local = clock.localTime(instant);
  return '${formatDue(LocalDate.fromDateTime(local), clock.today())}, '
      '${formatTime(instant, clock)}';
}

const _dayNames = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', //
  'Friday', 'Saturday', 'Sunday',
];

/// Human description of an RRULE we produce, e.g. "Weekly on Monday".
String describeRecurrence(String rrule) {
  final Rrule r;
  try {
    r = Rrule.parse(rrule);
  } on FormatException {
    return 'Repeats';
  }
  final every = r.interval == 1;
  if (r.freq == Freq.weekly &&
      r.byDay.length == 5 &&
      r.byDay.every((d) => d <= 5)) {
    return 'Weekdays';
  }
  final base = switch (r.freq) {
    Freq.daily => every ? 'Daily' : 'Every ${r.interval} days',
    Freq.weekly => every ? 'Weekly' : 'Every ${r.interval} weeks',
    Freq.monthly => every ? 'Monthly' : 'Every ${r.interval} months',
    Freq.yearly => every ? 'Yearly' : 'Every ${r.interval} years',
  };
  if (r.byDay.isNotEmpty) {
    return '$base on ${r.byDay.map((d) => _dayNames[d - 1]).join(', ')}';
  }
  if (r.byMonthDay case final day?) return '$base on day $day';
  return base;
}

/// Quick-add preview: "Due Fri 27 Nov · Reminder 3:00 PM · Weekly".
String describeParsed(ParsedTask p, Clock clock) {
  final today = clock.today();
  return [
    if (p.dueDate case final d?) 'Due ${formatDate(d, today)}',
    if (p.reminderAt case final r?) 'Reminder ${formatTime(r, clock)}',
    if (p.recurrence case final r?) describeRecurrence(r),
    if (p.important) 'Important',
  ].join(' · ');
}
