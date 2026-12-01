import 'package:core/core.dart';
import 'package:test/test.dart';

// Reference "now" values (America/Toronto wall time).
// 2026-11-30 is a Monday, so 2 Dec is Wednesday and 27 Nov is Friday.
FixedClock wed() => FixedClock.local(2026, 12, 2, 10); // Wed 10:00
FixedClock fri() => FixedClock.local(2026, 11, 27, 9); // Fri 09:00
FixedClock sat() => FixedClock.local(2026, 11, 28, 9);
FixedClock sun() => FixedClock.local(2026, 11, 29, 9);

final class Case {
  new(
    this.input, {
    this.title,
    this.due,
    this.at,
    this.rrule,
    this.important = false,
    FixedClock Function()? clock,
    this.weekStart = DateTime.sunday,
    this.note,
  }) : clock = clock ?? wed;

  final String input;
  final String? title;
  final String? due;

  /// Expected reminder as local wall time `HH:MM` on [due].
  final String? at;
  final String? rrule;
  final bool important;
  final FixedClock Function() clock;
  final int weekStart;
  final String? note;
}

final cases = <Case>[
  // --- Plain titles ------------------------------------------------------
  Case('Buy milk', title: 'Buy milk'),
  Case('  Buy   milk  ', title: 'Buy milk'),

  // --- today / tonight / tomorrow ----------------------------------------
  Case('Buy milk today', title: 'Buy milk', due: '2026-12-02'),
  Case('Buy milk tonight', title: 'Buy milk', due: '2026-12-02', at: '20:00'),
  Case('Call mom tomorrow', title: 'Call mom', due: '2026-12-03'),
  Case('Call mom tmrw', title: 'Call mom', due: '2026-12-03'),
  Case('TOMORROW call mom', title: 'call mom', due: '2026-12-03'),
  Case('Tonight at 9pm movie', title: 'movie', due: '2026-12-02', at: '21:00'),

  // --- Weekdays (today is Wednesday) -------------------------------------
  Case('Pay bill on Friday', title: 'Pay bill', due: '2026-12-04'),
  Case('Pay bill Friday', title: 'Pay bill', due: '2026-12-04'),
  Case('Pay bill fri', title: 'Pay bill', due: '2026-12-04'),
  Case('Pay bill this Friday', title: 'Pay bill', due: '2026-12-04'),
  Case('Pay bill Monday', title: 'Pay bill', due: '2026-12-07'),
  Case('Pay bill tues', title: 'Pay bill', due: '2026-12-08'),
  Case('Pay bill thurs', title: 'Pay bill', due: '2026-12-03'),
  Case(
    'Pay bill on Wednesday',
    title: 'Pay bill',
    due: '2026-12-02',
    note: 'same weekday = today',
  ),
  Case('Pay bill wed', title: 'Pay bill', due: '2026-12-02'),
  Case('Mow lawn on sat', title: 'Mow lawn', due: '2026-12-05'),
  Case('Brunch Sunday', title: 'Brunch', due: '2026-12-06'),
  Case(
    'Sat on the couch',
    title: 'Sat on the couch',
    note: 'bare "sat" is a word',
  ),
  Case('Watch the sun set', title: 'Watch the sun set'),
  Case('Fridays are fun', title: 'Fridays are fun', note: 'whole words only'),

  // --- next <weekday> / next week (Sunday-start weeks) -------------------
  Case('Pay bill next Friday', title: 'Pay bill', due: '2026-12-11'),
  Case('next Sunday', title: '', due: '2026-12-06'),
  Case('next Wednesday', title: '', due: '2026-12-09'),
  Case('next Monday', title: '', due: '2026-12-07'),
  Case('NEXT FRIDAY call', title: 'call', due: '2026-12-11'),
  Case('Plan next week', title: 'Plan', due: '2026-12-06'),

  // --- Monday-start weeks -------------------------------------------------
  Case('next Sunday', due: '2026-12-13', weekStart: DateTime.monday),
  Case('next Friday', due: '2026-12-11', weekStart: DateTime.monday),
  Case('next Monday', due: '2026-12-07', weekStart: DateTime.monday),
  Case('next week', due: '2026-12-07', weekStart: DateTime.monday),

  // --- Weekend ------------------------------------------------------------
  Case('Clean garage this weekend', title: 'Clean garage', due: '2026-12-05'),
  Case('Clean garage on the weekend', title: 'Clean garage', due: '2026-12-05'),
  Case('this weekend', due: '2026-11-28', clock: sat, note: 'Saturday = today'),
  Case('this weekend', due: '2026-11-29', clock: sun, note: 'Sunday = today'),
  Case('this weekend', due: '2026-11-28', clock: fri),

  // --- Relative -----------------------------------------------------------
  Case('Renew in 3 days', title: 'Renew', due: '2026-12-05'),
  Case('Renew in 1 day', title: 'Renew', due: '2026-12-03'),
  Case('Renew in 2 weeks', title: 'Renew', due: '2026-12-16'),
  Case('Renew in one week', title: 'Renew', due: '2026-12-09'),
  Case('Renew in a month', title: 'Renew', due: '2027-01-02'),
  Case('Renew in six months', title: 'Renew', due: '2027-06-02'),
  Case('Renew in a year', title: 'Renew', due: '2027-12-02'),
  Case(
    'in a month',
    due: '2027-02-28',
    clock: () => FixedClock.local(2027, 1, 31, 9),
    note: 'clamps to month end',
  ),
  Case(
    'in a month',
    due: '2028-02-29',
    clock: () => FixedClock.local(2028, 1, 31, 9),
    note: 'leap year',
  ),

  // --- Day of month -------------------------------------------------------
  Case('Rent on the 15th', title: 'Rent', due: '2026-12-15'),
  Case(
    'Rent on the 1st',
    title: 'Rent',
    due: '2027-01-01',
    note: 'rolls to next month',
  ),
  Case('Rent on the 2nd', title: 'Rent', due: '2026-12-02', note: 'today'),
  Case('Rent on the 3rd', title: 'Rent', due: '2026-12-03'),
  Case(
    'on the 31st',
    due: '2027-03-31',
    clock: () => FixedClock.local(2027, 2, 5, 9),
    note: 'February has no 31st',
  ),
  Case('Rent on the 32nd', title: 'Rent on the 32nd'),

  // --- Month + day --------------------------------------------------------
  Case('Dentist Dec 3', title: 'Dentist', due: '2026-12-03'),
  Case('Dentist 3 Dec', title: 'Dentist', due: '2026-12-03'),
  Case('Dentist on Dec 3', title: 'Dentist', due: '2026-12-03'),
  Case('Party December 25', title: 'Party', due: '2026-12-25'),
  Case('Party Dec. 24th', title: 'Party', due: '2026-12-24'),
  Case('Dentist Dec 2', title: 'Dentist', due: '2026-12-02', note: 'today'),
  Case(
    'Dentist Dec 1',
    title: 'Dentist',
    due: '2027-12-01',
    note: 'past: next year',
  ),
  Case('Dentist on Jan 5', title: 'Dentist', due: '2027-01-05'),
  Case('Dentist the 3rd of March', title: 'Dentist', due: '2027-03-03'),
  Case(
    'Birthday Feb 29',
    title: 'Birthday',
    due: '2028-02-29',
    note: 'next leap year',
  ),
  Case('Birthday Feb 30', title: 'Birthday Feb 30', note: 'never exists'),
  Case('may 5 people come', due: '2027-05-05', title: 'people come'),

  // --- ISO dates ----------------------------------------------------------
  Case('Ship 2026-12-03', title: 'Ship', due: '2026-12-03'),
  Case('Ship on 2027-06-15', title: 'Ship', due: '2027-06-15'),
  Case(
    'Ship 2025-01-01',
    title: 'Ship',
    due: '2025-01-01',
    note: 'explicit year: no roll',
  ),
  Case('Ship 2026-02-30', title: 'Ship 2026-02-30', note: 'invalid date'),
  Case('Call 03/04', title: 'Call 03/04', note: 'ambiguous numeric not parsed'),

  // --- Times (now = 10:00) -----------------------------------------------
  Case('Call at 3pm', title: 'Call', due: '2026-12-02', at: '15:00'),
  Case(
    'Call at 9am',
    title: 'Call',
    due: '2026-12-03',
    at: '09:00',
    note: 'passed: tomorrow',
  ),
  Case('Call at 15:00', title: 'Call', due: '2026-12-02', at: '15:00'),
  Case(
    'Call at 3',
    title: 'Call',
    due: '2026-12-02',
    at: '15:00',
    note: '1-7 = PM',
  ),
  Case('Call at 7', title: 'Call', due: '2026-12-02', at: '19:00'),
  Case('Call at 1', title: 'Call', due: '2026-12-02', at: '13:00'),
  Case(
    'Call at 8',
    title: 'Call',
    due: '2026-12-03',
    at: '08:00',
    note: '8-11 = AM',
  ),
  Case('Call at 11', title: 'Call', due: '2026-12-02', at: '11:00'),
  Case(
    'Call at 12',
    title: 'Call',
    due: '2026-12-02',
    at: '12:00',
    note: '12 = noon',
  ),
  Case('Call at 3:30', title: 'Call', due: '2026-12-02', at: '15:30'),
  Case(
    'Call at 10',
    title: 'Call',
    due: '2026-12-03',
    at: '10:00',
    note: 'not strictly ahead',
  ),
  Case('Call 3pm', title: 'Call', due: '2026-12-02', at: '15:00'),
  Case('Call 4:45 pm', title: 'Call', due: '2026-12-02', at: '16:45'),
  Case('Call at 3 p.m.', title: 'Call', due: '2026-12-02', at: '15:00'),
  Case('Call at 12am', title: 'Call', due: '2026-12-03', at: '00:00'),
  Case('Call at 12pm', title: 'Call', due: '2026-12-02', at: '12:00'),
  Case('Lunch at noon', title: 'Lunch', due: '2026-12-02', at: '12:00'),
  Case('Call tomorrow at 3pm', title: 'Call', due: '2026-12-03', at: '15:00'),
  Case('Call at 3pm tomorrow', title: 'Call', due: '2026-12-03', at: '15:00'),
  Case('Call Friday at 9am', title: 'Call', due: '2026-12-04', at: '09:00'),
  Case(
    'Call today at 9am',
    title: 'Call',
    due: '2026-12-02',
    at: '09:00',
    note: 'explicit date kept',
  ),
  Case('Call at 25', title: 'Call at 25', note: 'invalid hour'),
  Case('Call at 13pm', title: 'Call at 13pm', note: 'invalid 12h'),
  Case('Call at 9:75', title: 'Call at 9:75', note: 'invalid minute'),

  // --- Recurrence ---------------------------------------------------------
  Case(
    'Vitamins every day',
    title: 'Vitamins',
    rrule: 'FREQ=DAILY',
    due: '2026-12-02',
  ),
  Case(
    'Vitamins daily',
    title: 'Vitamins',
    rrule: 'FREQ=DAILY',
    due: '2026-12-02',
  ),
  Case(
    'Standup every weekday',
    title: 'Standup',
    rrule: 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
    due: '2026-12-02',
  ),
  Case(
    'Standup every weekday',
    rrule: 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
    due: '2026-11-30',
    clock: sat,
  ),
  Case(
    'Trash every Monday',
    title: 'Trash',
    rrule: 'FREQ=WEEKLY;BYDAY=MO',
    due: '2026-12-07',
  ),
  Case(
    'Trash every wed',
    title: 'Trash',
    rrule: 'FREQ=WEEKLY;BYDAY=WE',
    due: '2026-12-02',
  ),
  Case(
    'Trash every sat',
    title: 'Trash',
    rrule: 'FREQ=WEEKLY;BYDAY=SA',
    due: '2026-12-05',
  ),
  Case('Trash weekly', title: 'Trash', rrule: 'FREQ=WEEKLY', due: '2026-12-02'),
  Case(
    'Payroll every 2 weeks',
    title: 'Payroll',
    rrule: 'FREQ=WEEKLY;INTERVAL=2',
    due: '2026-12-02',
  ),
  Case(
    'Payroll every other week',
    title: 'Payroll',
    rrule: 'FREQ=WEEKLY;INTERVAL=2',
    due: '2026-12-02',
  ),
  Case(
    'Payroll fortnightly',
    title: 'Payroll',
    rrule: 'FREQ=WEEKLY;INTERVAL=2',
    due: '2026-12-02',
  ),
  Case(
    'Water plants every 3 days',
    title: 'Water plants',
    rrule: 'FREQ=DAILY;INTERVAL=3',
    due: '2026-12-02',
  ),
  Case(
    'Budget monthly',
    title: 'Budget',
    rrule: 'FREQ=MONTHLY',
    due: '2026-12-02',
  ),
  Case(
    'Budget every month',
    title: 'Budget',
    rrule: 'FREQ=MONTHLY',
    due: '2026-12-02',
  ),
  Case(
    'Rent every month on the 1st',
    title: 'Rent',
    rrule: 'FREQ=MONTHLY;BYMONTHDAY=1',
    due: '2027-01-01',
  ),
  Case(
    'Rent monthly on the 15th',
    title: 'Rent',
    rrule: 'FREQ=MONTHLY;BYMONTHDAY=15',
    due: '2026-12-15',
  ),
  Case(
    'Backup every month on the 31st',
    title: 'Backup',
    rrule: 'FREQ=MONTHLY;BYMONTHDAY=31',
    due: '2026-12-31',
  ),
  Case('Taxes yearly', title: 'Taxes', rrule: 'FREQ=YEARLY', due: '2026-12-02'),
  Case(
    'Taxes annually',
    title: 'Taxes',
    rrule: 'FREQ=YEARLY',
    due: '2026-12-02',
  ),
  Case(
    'Taxes every year',
    title: 'Taxes',
    rrule: 'FREQ=YEARLY',
    due: '2026-12-02',
  ),
  Case(
    'Walk every day at 7am',
    title: 'Walk',
    rrule: 'FREQ=DAILY',
    due: '2026-12-03',
    at: '07:00',
    note: 'passed today',
  ),
  Case(
    'Walk every day at 3pm',
    title: 'Walk',
    rrule: 'FREQ=DAILY',
    due: '2026-12-02',
    at: '15:00',
  ),
  Case(
    'Review every Friday at 9am',
    title: 'Review',
    rrule: 'FREQ=WEEKLY;BYDAY=FR',
    due: '2026-12-04',
    at: '09:00',
  ),
  Case(
    'Gym every Monday Dec 14',
    title: 'Gym',
    rrule: 'FREQ=WEEKLY;BYDAY=MO',
    due: '2026-12-14',
    note: 'explicit date wins',
  ),

  // --- Importance ---------------------------------------------------------
  Case('Taxes!', title: 'Taxes', important: true),
  Case('Taxes !!', title: 'Taxes', important: true),
  Case('Taxes!!!', title: 'Taxes!!!', note: 'three is not a marker'),
  Case(
    'Call mom tomorrow!',
    title: 'Call mom',
    due: '2026-12-03',
    important: true,
  ),
  Case('Wow! great', title: 'Wow! great'),

  // --- Ambiguity rules ----------------------------------------------------
  Case(
    'Move Monday meeting to Friday',
    title: 'Move Monday meeting to',
    due: '2026-12-04',
    note: 'last date wins',
  ),
  Case(
    'Read "Friday Night Lights"',
    title: 'Read "Friday Night Lights"',
    note: 'quotes',
  ),
  Case(
    'Read “Friday Night Lights”',
    title: 'Read “Friday Night Lights”',
    note: 'curly quotes',
  ),
  Case(
    'Read "Friday',
    title: 'Read "Friday',
    note: 'unclosed quote while typing',
  ),
  Case('Read "Friday" tomorrow', title: 'Read "Friday"', due: '2026-12-03'),
  Case(
    '(Friday) review',
    title: '(Friday) review',
    note: 'must follow start/space',
  ),
  Case("today's agenda", title: "today's agenda"),
  Case(
    'Buy milk tomorrow, then eggs',
    title: 'Buy milk, then eggs',
    due: '2026-12-03',
  ),

  // --- Today is Friday ----------------------------------------------------
  Case('Report Friday', title: 'Report', due: '2026-11-27', clock: fri),
  Case('Report fri', title: 'Report', due: '2026-11-27', clock: fri),
  Case('Report next Friday', title: 'Report', due: '2026-12-04', clock: fri),
  Case('Report Thursday', title: 'Report', due: '2026-12-03', clock: fri),

  // --- Month / year rollover ----------------------------------------------
  Case(
    'tomorrow',
    due: '2027-01-01',
    clock: () => FixedClock.local(2026, 12, 31, 9),
  ),
  Case(
    'in 2 days',
    due: '2027-01-02',
    clock: () => FixedClock.local(2026, 12, 31, 9),
  ),
  Case(
    'Monday',
    due: '2027-01-04',
    clock: () => FixedClock.local(2026, 12, 31, 9),
  ),
  Case(
    'next week',
    due: '2027-01-03',
    clock: () => FixedClock.local(2026, 12, 31, 9),
  ),
  Case(
    'tomorrow',
    due: '2026-12-01',
    clock: () => FixedClock.local(2026, 11, 30, 9),
  ),

  // --- Leap years ---------------------------------------------------------
  Case(
    'tomorrow',
    due: '2028-02-29',
    clock: () => FixedClock.local(2028, 2, 28, 9),
  ),
  Case(
    'tomorrow',
    due: '2027-03-01',
    clock: () => FixedClock.local(2027, 2, 28, 9),
  ),
  Case(
    'in 1 year',
    due: '2029-02-28',
    clock: () => FixedClock.local(2028, 2, 29, 9),
  ),

  // --- Late night: Toronto date, not UTC date -----------------------------
  Case(
    'today',
    due: '2026-12-02',
    clock: () => FixedClock.local(2026, 12, 2, 23, 30),
  ),
  Case(
    'tomorrow',
    due: '2026-12-03',
    clock: () => FixedClock.local(2026, 12, 2, 23, 30),
  ),
  Case(
    'at 9am',
    due: '2026-12-03',
    at: '09:00',
    clock: () => FixedClock.local(2026, 12, 2, 23, 30),
  ),
  Case(
    'at 11:45pm',
    due: '2026-12-02',
    at: '23:45',
    clock: () => FixedClock.local(2026, 12, 2, 23, 30),
  ),
];

void main() {
  group('table', () {
    for (final (i, c) in cases.indexed) {
      final label =
          '#${i + 1} "${c.input}"${c.note == null ? '' : ' (${c.note})'}';
      test(label, () {
        final clock = c.clock();
        final result = TaskParser(
          clock: clock,
          weekStart: c.weekStart,
        ).parse(c.input);
        if (c.title != null) expect(result.title, c.title, reason: 'title');
        expect(result.dueDate?.toString(), c.due, reason: 'due');
        expect(result.recurrence, c.rrule, reason: 'rrule');
        expect(result.important, c.important, reason: 'important');
        if (c.at == null) {
          expect(result.reminderAt, isNull, reason: 'reminder');
        } else {
          final [h, m] = c.at!.split(':').map(int.parse).toList();
          expect(
            result.reminderAt,
            clock.atLocal(LocalDate.parse(c.due!), h, m),
            reason: 'reminder',
          );
        }
      });
    }
  });

  group('DST (America/Toronto)', () {
    test('reminder after spring-forward uses EDT (UTC-4)', () {
      final p = TaskParser(clock: FixedClock.local(2026, 3, 7, 10));
      expect(
        p.parse('tomorrow at 9am').reminderAt,
        DateTime.utc(2026, 3, 8, 13),
      );
    });

    test('reminder before spring-forward uses EST (UTC-5)', () {
      final p = TaskParser(clock: FixedClock.local(2026, 3, 6, 10));
      expect(
        p.parse('tomorrow at 9am').reminderAt,
        DateTime.utc(2026, 3, 7, 14),
      );
    });

    test('nonexistent 2:30am on spring-forward day shifts to 3:30 EDT', () {
      final p = TaskParser(clock: FixedClock.local(2026, 3, 7, 10));
      expect(
        p.parse('tomorrow at 2:30am').reminderAt,
        DateTime.utc(2026, 3, 8, 7, 30),
      );
    });

    test('reminder after fall-back uses EST (UTC-5)', () {
      final p = TaskParser(clock: FixedClock.local(2026, 10, 31, 10));
      expect(
        p.parse('tomorrow at 9am').reminderAt,
        DateTime.utc(2026, 11, 1, 14),
      );
    });

    test('daily reminder keeps its wall time across the change', () {
      final p = TaskParser(clock: FixedClock.local(2026, 3, 7, 10));
      final r = p.parse('every day at 9am');
      expect(r.dueDate, LocalDate(2026, 3, 8));
      expect(r.reminderAt, DateTime.utc(2026, 3, 8, 13));
    });

    test('"in 1 day" across spring-forward is one calendar day', () {
      final p = TaskParser(clock: FixedClock.local(2026, 3, 7, 23, 30));
      expect(p.parse('in 1 day').dueDate, LocalDate(2026, 3, 8));
    });
  });

  group('matches and dismissal', () {
    final parser = TaskParser(clock: wed());

    test('reports offsets of applied phrases for highlighting', () {
      final r = parser.parse('Call mom tomorrow at 3pm!');
      expect(r.matches, const [
        NlMatch(9, 17, NlKind.date, 'tomorrow'),
        NlMatch(18, 24, NlKind.time, 'at 3pm'),
        NlMatch(24, 25, NlKind.importance, '!'),
      ]);
    });

    test('earlier, unused date phrases are not reported', () {
      final r = parser.parse('Move Monday meeting to Friday');
      expect(r.matches.map((m) => m.text), ['Friday']);
    });

    test('dismissing a phrase keeps it in the title', () {
      const input = 'Read Friday Night Lights';
      final first = parser.parse(input);
      expect(first.dueDate, LocalDate(2026, 12, 4));
      final second = parser.parse(
        input,
        dismissed: {DismissedPhrase.fromMatch(first.matches.single)},
      );
      expect(second.dueDate, isNull);
      expect(second.title, input);
      expect(second.matches, isEmpty);
    });

    test('dismissal survives typing after the phrase', () {
      final r = parser.parse(
        'Read Friday Night Lights tomorrow',
        dismissed: {const DismissedPhrase(5, 'Friday')},
      );
      expect(r.title, 'Read Friday Night Lights');
      expect(r.dueDate, LocalDate(2026, 12, 3));
    });

    test('dismissing "every Monday" does not fall back to "Monday"', () {
      final r = parser.parse(
        'Read every Monday',
        dismissed: {const DismissedPhrase(5, 'every Monday')},
      );
      expect(r.recurrence, isNull);
      expect(r.dueDate, isNull);
    });

    test('dismissing importance keeps the bang', () {
      final r = parser.parse(
        'Wow!',
        dismissed: {const DismissedPhrase(3, '!')},
      );
      expect(r.important, isFalse);
      expect(r.title, 'Wow!');
    });
  });

  group('Rrule', () {
    test('round-trips through parse/toString', () {
      for (final s in [
        'FREQ=DAILY',
        'FREQ=WEEKLY;INTERVAL=2',
        'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
        'FREQ=MONTHLY;BYMONTHDAY=31',
        'FREQ=YEARLY',
      ]) {
        expect(Rrule.parse(s).toString(), s);
      }
    });

    test('firstOnOrAfter skips months without the day', () {
      const r = Rrule(freq: Freq.monthly, byMonthDay: 30);
      expect(r.firstOnOrAfter(LocalDate(2027, 2, 1)), LocalDate(2027, 3, 30));
    });
  });
}
