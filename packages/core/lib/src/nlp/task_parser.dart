import 'package:core/src/clock.dart';
import 'package:core/src/local_date.dart';
import 'package:core/src/recurrence/rrule.dart';
import 'package:meta/meta.dart';

/// What a recognised phrase sets.
enum NlKind { date, time, recurrence, importance }

/// A phrase the parser recognised and applied. `[start, end)` are offsets
/// into the original input, for inline highlighting.
@immutable
final class NlMatch {
  const new(this.start, this.end, this.kind, this.text);

  final int start;
  final int end;
  final NlKind kind;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is NlMatch &&
      other.start == start &&
      other.end == end &&
      other.kind == kind &&
      other.text == text;

  @override
  int get hashCode => Object.hash(start, end, kind, text);

  @override
  String toString() => 'NlMatch($kind "$text" @$start)';
}

/// A phrase the user dismissed (clicked the highlight or pressed Backspace
/// right after it). Identified by where it starts and its exact text, so it
/// stays dismissed while the user keeps typing after it.
@immutable
final class DismissedPhrase {
  const new(this.start, this.text);

  factory fromMatch(NlMatch match) => DismissedPhrase(match.start, match.text);

  final int start;
  final String text;

  int get end => start + text.length;

  @override
  bool operator ==(Object other) =>
      other is DismissedPhrase && other.start == start && other.text == text;

  @override
  int get hashCode => Object.hash(start, text);
}

/// The result of parsing quick-add input.
@immutable
final class ParsedTask {
  const new({
    required this.title,
    required this.matches,
    this.dueDate,
    this.reminderAt,
    this.recurrence,
    this.important = false,
  });

  /// Input with the applied phrases removed and whitespace tidied.
  final String title;
  final LocalDate? dueDate;

  /// Reminder instant in UTC.
  final DateTime? reminderAt;

  /// RRULE body, e.g. `FREQ=WEEKLY;BYDAY=MO`.
  final String? recurrence;
  final bool important;

  /// Phrases that were applied, in input order.
  final List<NlMatch> matches;

  @override
  String toString() =>
      'ParsedTask("$title", due: $dueDate, reminder: $reminderAt, '
      'rrule: $recurrence, important: $important)';
}

/// Rule-based natural-language parser for task input (CLAUDE.md §5).
final class TaskParser {
  /// [weekStart] is an ISO weekday (`DateTime.sunday` by default, en-CA).
  /// It decides what "next Friday" and "next week" mean.
  new({required this.clock, this.weekStart = DateTime.sunday})
    : assert(weekStart >= 1 && weekStart <= 7, 'weekStart is an ISO weekday');

  final Clock clock;
  final int weekStart;

  ParsedTask parse(String input, {Set<DismissedPhrase> dismissed = const {}}) {
    final today = clock.today();
    final ctx = _Ctx(today, weekStart);
    final quoted = _quotedRanges(input);

    bool blocked(int start, int end) =>
        quoted.any((q) => start < q.$2 && q.$1 < end) ||
        dismissed.any((d) => start < d.end && d.start < end);

    // 1. Collect every valid candidate from every rule.
    final candidates = <_Candidate>[];
    for (final rule in _rules) {
      for (final m in rule.pattern.allMatches(input)) {
        if (blocked(m.start, m.end)) continue;
        final value = rule.build(m, ctx);
        if (value != null) candidates.add(_Candidate(m.start, m.end, value));
      }
    }
    final bang = _importance.firstMatch(input);
    if (bang != null && !blocked(bang.start, bang.end)) {
      candidates.add(_Candidate(bang.start, bang.end, const _Important()));
    }

    // 2. Resolve overlaps: longest phrase wins ("every Monday" over
    //    "Monday", "on the 1st" over nothing shorter, etc.).
    candidates.sort((a, b) {
      final byLength = (b.end - b.start).compareTo(a.end - a.start);
      return byLength != 0 ? byLength : b.start.compareTo(a.start);
    });
    final chosen = <_Candidate>[];
    for (final c in candidates) {
      if (chosen.every((o) => c.end <= o.start || o.end <= c.start)) {
        chosen.add(c);
      }
    }
    chosen.sort((a, b) => a.start.compareTo(b.start));

    // 3. Of each kind, the last phrase in the input wins.
    _Candidate? lastOf<T extends _Value>() =>
        chosen.lastWhereOrNull((c) => c.value is T);
    final date = lastOf<_DateValue>();
    final time = lastOf<_TimeValue>();
    final recur = lastOf<_RecurValue>();
    final important = lastOf<_Important>();
    final applied = [?date, ?time, ?recur, ?important]
      ..sort((a, b) => a.start.compareTo(b.start));

    // 4. Compute due date and reminder.
    final dateValue = date?.value as _DateValue?;
    final rule = (recur?.value as _RecurValue?)?.rule;
    var due = dateValue?.date ?? rule?.firstOnOrAfter(today);

    final timeValue =
        time?.value as _TimeValue? ??
        (dateValue?.tonight ?? false ? const _TimeValue(20, 0) : null);

    DateTime? reminder;
    if (timeValue != null) {
      final now = clock.nowUtc();
      bool passed(LocalDate d) =>
          !clock.atLocal(d, timeValue.hour, timeValue.minute).isAfter(now);
      if (due == null) {
        // Time with no date: today if still ahead, otherwise tomorrow.
        due = passed(today) ? today.addDays(1) : today;
      } else if (dateValue == null && rule != null && passed(due)) {
        // "every day at 7am" typed at 9am starts tomorrow.
        due = rule.firstOnOrAfter(due.addDays(1));
      }
      reminder = clock.atLocal(due, timeValue.hour, timeValue.minute);
    }

    return ParsedTask(
      title: _title(input, applied),
      dueDate: due,
      reminderAt: reminder,
      recurrence: rule?.toString(),
      important: important != null,
      matches: [
        for (final c in applied)
          NlMatch(
            c.start,
            c.end,
            c.value.kind,
            input.substring(c.start, c.end),
          ),
      ],
    );
  }

  static String _title(String input, List<_Candidate> applied) {
    final buffer = StringBuffer();
    var pos = 0;
    for (final c in applied) {
      buffer
        ..write(input.substring(pos, c.start))
        ..write(' ');
      pos = c.end;
    }
    buffer.write(input.substring(pos));
    return buffer
        .toString()
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAllMapped(RegExp(r'\s+([,.;:!?])'), (m) => m[1]!)
        .replaceAll(RegExp(r'^[\s,;:\-]+|[\s,;:\-]+$'), '');
  }

  /// `[start, end)` ranges inside double quotes. An unclosed quote runs to
  /// the end of the input, so nothing is parsed while a quote is being typed.
  static List<(int, int)> _quotedRanges(String input) => [
    for (final m in RegExp(r'"[^"]*(?:"|$)|“[^”]*(?:”|$)').allMatches(input))
      (m.start, m.end),
  ];
}

// ---------------------------------------------------------------------------
// Rules
// ---------------------------------------------------------------------------

final class _Ctx {
  new(this.today, this.weekStart);
  final LocalDate today;
  final int weekStart;

  LocalDate get startOfWeek =>
      today.addDays(-((today.weekday - weekStart) % 7));
}

sealed class _Value {
  const new();
  NlKind get kind;
}

final class _DateValue extends _Value {
  const new(this.date, {this.tonight = false});
  final LocalDate date;
  final bool tonight;
  @override
  NlKind get kind => NlKind.date;
}

final class _TimeValue extends _Value {
  const new(this.hour, this.minute);
  final int hour;
  final int minute;
  @override
  NlKind get kind => NlKind.time;
}

final class _RecurValue extends _Value {
  const new(this.rule);
  final Rrule rule;
  @override
  NlKind get kind => NlKind.recurrence;
}

final class _Important extends _Value {
  const new();
  @override
  NlKind get kind => NlKind.importance;
}

final class _Candidate {
  new(this.start, this.end, this.value);
  final int start;
  final int end;
  final _Value value;
}

final class _Rule {
  new(String body, this.build)
    : pattern = RegExp(
        // Whole words only, preceded by start/space (CLAUDE.md §5).
        '(?<=^|\\s)(?:$body)(?=\$|[\\s,.;:!?)])',
        caseSensitive: false,
      );

  final RegExp pattern;
  final _Value? Function(RegExpMatch m, _Ctx ctx) build;
}

final _importance = RegExp(r'(?<!!)!{1,2}\s*$');

const _wdAny =
    'monday|tuesday|wednesday|thursday|friday|saturday|sunday|'
    'mon|tues|tue|wed|thurs|thur|thu|fri|sat|sun';

/// "sat" and "sun" are common English words, so on their own (no "on",
/// "next", "this" or "every") only the full names count.
const _wdBare =
    'monday|tuesday|wednesday|thursday|friday|saturday|sunday|'
    'mon|tues|tue|wed|thurs|thur|thu|fri';

const _month =
    'january|february|march|april|may|june|july|august|september|october|'
    'november|december|jan|feb|mar|apr|jun|jul|aug|sept|sep|oct|nov|dec';

const _ord = '(?:st|nd|rd|th)';

const _num =
    r'\d{1,3}|a|an|one|two|three|four|five|six|seven|eight|nine|ten|'
    'eleven|twelve';

const _ampm = r'am|pm|a\.m\.|p\.m\.';

int _weekday(String name) =>
    const [
      'mo',
      'tu',
      'we',
      'th',
      'fr',
      'sa',
      'su',
    ].indexOf(name.substring(0, 2).toLowerCase()) +
    1;

int _monthNumber(String name) =>
    const [
      'jan', 'feb', 'mar', 'apr', 'may', 'jun', //
      'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
    ].indexOf(name.substring(0, 3).toLowerCase()) +
    1;

int _number(String s) => switch (s.toLowerCase()) {
  'a' || 'an' || 'one' => 1,
  'two' => 2,
  'three' => 3,
  'four' => 4,
  'five' => 5,
  'six' => 6,
  'seven' => 7,
  'eight' => 8,
  'nine' => 9,
  'ten' => 10,
  'eleven' => 11,
  'twelve' => 12,
  final digits => int.parse(digits),
};

_DateValue _nextWeekday(_Ctx c, int weekday) =>
    _DateValue(c.today.addDays((weekday - c.today.weekday) % 7));

/// Next [month]/[day] on or after today, rolling into later years (and
/// skipping to a leap year for 29 Feb). Null if the date never exists.
_DateValue? _monthDay(_Ctx c, int month, int day) {
  for (var y = c.today.year; y < c.today.year + 9; y++) {
    if (!LocalDate.isValid(y, month, day)) continue;
    final d = LocalDate(y, month, day);
    if (!d.isBefore(c.today)) return _DateValue(d);
  }
  return null;
}

/// Next day-of-month [day] on or after today, skipping months that lack it.
_DateValue? _dayOfMonth(_Ctx c, int day) {
  if (day < 1 || day > 31) return null;
  return _DateValue(
    Rrule(freq: Freq.monthly, byMonthDay: day).firstOnOrAfter(c.today),
  );
}

_TimeValue? _time(String hourText, String? minuteText, String? ampmText) {
  final hour = int.parse(hourText);
  final minute = minuteText == null ? 0 : int.parse(minuteText);
  if (minute > 59) return null;
  if (ampmText != null) {
    if (hour < 1 || hour > 12) return null;
    final pm = ampmText.toLowerCase().startsWith('p');
    return _TimeValue(hour % 12 + (pm ? 12 : 0), minute);
  }
  if (hour > 23) return null;
  if (hour >= 1 && hour <= 12) {
    // Bare hour: 1–7 → PM, 8–11 → AM, 12 → noon.
    return _TimeValue(hour <= 7 ? hour + 12 : hour, minute);
  }
  return _TimeValue(hour, minute);
}

Rrule _every(String? count, String unit, {int? monthDay}) {
  final interval = switch (count?.toLowerCase()) {
    null => 1,
    'other' => 2,
    final n => _number(n),
  };
  final freq = switch (unit.toLowerCase().substring(0, 1)) {
    'd' => Freq.daily,
    'w' => Freq.weekly,
    'm' => Freq.monthly,
    _ => Freq.yearly,
  };
  return Rrule(freq: freq, interval: interval, byMonthDay: monthDay);
}

final List<_Rule> _rules = [
  // --- Dates ---------------------------------------------------------------
  _Rule('today', (m, c) => _DateValue(c.today)),
  _Rule('tonight', (m, c) => _DateValue(c.today, tonight: true)),
  _Rule('tomorrow|tmrw', (m, c) => _DateValue(c.today.addDays(1))),
  _Rule('(?:on|this)\\s+($_wdAny)', (m, c) => _nextWeekday(c, _weekday(m[1]!))),
  _Rule('($_wdBare)', (m, c) => _nextWeekday(c, _weekday(m[1]!))),
  _Rule(
    'next\\s+($_wdAny)',
    (m, c) => _DateValue(
      c.startOfWeek.addDays(7 + (_weekday(m[1]!) - c.weekStart) % 7),
    ),
  ),
  _Rule(
    r'this\s+weekend|on\s+the\s+weekend',
    (m, c) => _DateValue(
      c.today.weekday >= DateTime.saturday
          ? c.today
          : c.today.addDays(DateTime.saturday - c.today.weekday),
    ),
  ),
  _Rule(r'next\s+week', (m, c) => _DateValue(c.startOfWeek.addDays(7))),
  _Rule('in\\s+($_num)\\s+(days?|weeks?|months?|years?)', (m, c) {
    final n = _number(m[1]!);
    return _DateValue(switch (m[2]!.toLowerCase()[0]) {
      'd' => c.today.addDays(n),
      'w' => c.today.addDays(7 * n),
      'm' => c.today.addMonths(n),
      _ => c.today.addYears(n),
    });
  }),
  _Rule(
    'on\\s+the\\s+(\\d{1,2})$_ord',
    (m, c) => _dayOfMonth(c, int.parse(m[1]!)),
  ),
  _Rule(
    '(?:on\\s+)?($_month)\\.?\\s+(\\d{1,2})$_ord?',
    (m, c) => _monthDay(c, _monthNumber(m[1]!), int.parse(m[2]!)),
  ),
  _Rule(
    '(?:on\\s+)?(?:the\\s+)?(\\d{1,2})$_ord?\\s+(?:of\\s+)?($_month)\\.?',
    (m, c) => _monthDay(c, _monthNumber(m[2]!), int.parse(m[1]!)),
  ),
  _Rule(r'(?:on\s+)?(\d{4})-(\d{2})-(\d{2})', (m, c) {
    final (y, mo, d) = (int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    return LocalDate.isValid(y, mo, d) ? _DateValue(LocalDate(y, mo, d)) : null;
  }),

  // --- Times ---------------------------------------------------------------
  _Rule(
    'at\\s+(\\d{1,2})(?::(\\d{2}))?\\s*($_ampm)?',
    (m, c) => _time(m[1]!, m[2], m[3]),
  ),
  _Rule(
    '(\\d{1,2})(?::(\\d{2}))?\\s*($_ampm)',
    (m, c) => _time(m[1]!, m[2], m[3]),
  ),
  _Rule(r'(?:at\s+)?noon', (m, c) => const _TimeValue(12, 0)),

  // --- Recurrence ----------------------------------------------------------
  _Rule('daily', (m, c) => const _RecurValue(Rrule(freq: Freq.daily))),
  _Rule('weekly', (m, c) => const _RecurValue(Rrule(freq: Freq.weekly))),
  _Rule(
    'fortnightly',
    (m, c) => const _RecurValue(Rrule(freq: Freq.weekly, interval: 2)),
  ),
  _Rule('monthly', (m, c) => const _RecurValue(Rrule(freq: Freq.monthly))),
  _Rule(
    'yearly|annually',
    (m, c) => const _RecurValue(Rrule(freq: Freq.yearly)),
  ),
  _Rule(
    r'every\s+weekday',
    (m, c) =>
        const _RecurValue(Rrule(freq: Freq.weekly, byDay: [1, 2, 3, 4, 5])),
  ),
  _Rule(
    'every\\s+($_wdAny)',
    (m, c) => _RecurValue(Rrule(freq: Freq.weekly, byDay: [_weekday(m[1]!)])),
  ),
  _Rule(
    'every\\s+(?:(other|$_num)\\s+)?(days?|weeks?|months?|years?)',
    (m, c) => _RecurValue(_every(m[1], m[2]!)),
  ),
  _Rule('(?:every\\s+(?:(other|$_num)\\s+)?months?|monthly)\\s+on\\s+the\\s+'
      '(\\d{1,2})$_ord', (m, c) {
    final day = int.parse(m[2]!);
    if (day < 1 || day > 31) return null;
    return _RecurValue(_every(m[1], 'month', monthDay: day));
  }),
];

extension<T> on List<T> {
  T? lastWhereOrNull(bool Function(T) test) {
    for (var i = length - 1; i >= 0; i--) {
      if (test(this[i])) return this[i];
    }
    return null;
  }
}
