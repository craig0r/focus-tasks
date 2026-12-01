import 'package:core/core.dart';
import 'package:test/test.dart';

LocalDate d(int y, int m, int day) => LocalDate(y, m, day);

Task task({
  String? rrule,
  LocalDate? due,
  DateTime? reminder,
  bool deleted = false,
  bool done = false,
  String id = 't1',
}) => Task(
  SyncMeta(
    id: id,
    createdAt: DateTime.utc(2026, 11),
    updatedAt: const Hlc(0, 0, 'n'),
    deleted: deleted,
  ),
  listId: 'l1',
  title: 'x',
  sortOrder: 1,
  recurrence: rrule,
  dueDate: due,
  reminderAt: reminder,
  completedAt: done ? DateTime.utc(2026, 12) : null,
);

void main() {
  group('Rrule.nextAfter', () {
    LocalDate next(String rule, LocalDate after) =>
        Rrule.parse(rule).nextAfter(after);

    test('daily and every N days', () {
      expect(next('FREQ=DAILY', d(2026, 12, 2)), d(2026, 12, 3));
      expect(next('FREQ=DAILY;INTERVAL=3', d(2026, 12, 2)), d(2026, 12, 5));
      expect(next('FREQ=DAILY', d(2026, 12, 31)), d(2027, 1, 1));
    });

    test('weekly without BYDAY keeps the weekday', () {
      expect(next('FREQ=WEEKLY', d(2026, 12, 2)), d(2026, 12, 9));
      expect(next('FREQ=WEEKLY;INTERVAL=2', d(2026, 12, 2)), d(2026, 12, 16));
    });

    test('weekly with several days walks through the week', () {
      const rule = 'FREQ=WEEKLY;BYDAY=MO,WE,FR';
      expect(next(rule, d(2026, 12, 2)), d(2026, 12, 4)); // Wed -> Fri
      expect(next(rule, d(2026, 12, 4)), d(2026, 12, 7)); // Fri -> Mon
    });

    test('weekdays skip the weekend from Fri, Sat or Sun', () {
      const rule = 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR';
      expect(next(rule, d(2026, 12, 4)), d(2026, 12, 7));
      expect(next(rule, d(2026, 12, 5)), d(2026, 12, 7));
      expect(next(rule, d(2026, 12, 6)), d(2026, 12, 7));
    });

    test('every 2 weeks on Monday jumps a week', () {
      expect(
        next('FREQ=WEEKLY;INTERVAL=2;BYDAY=MO', d(2026, 12, 7)),
        d(2026, 12, 21),
      );
    });

    test('monthly without BYMONTHDAY clamps to month end', () {
      expect(next('FREQ=MONTHLY', d(2026, 12, 2)), d(2027, 1, 2));
      expect(next('FREQ=MONTHLY', d(2027, 1, 31)), d(2027, 2, 28));
      expect(next('FREQ=MONTHLY', d(2028, 1, 31)), d(2028, 2, 29));
    });

    test('monthly BYMONTHDAY skips months without the day', () {
      expect(
        next('FREQ=MONTHLY;BYMONTHDAY=31', d(2027, 1, 31)),
        d(2027, 3, 31),
      );
      expect(
        next('FREQ=MONTHLY;BYMONTHDAY=31', d(2027, 1, 15)),
        d(2027, 1, 31),
      );
      expect(
        next('FREQ=MONTHLY;INTERVAL=2;BYMONTHDAY=15', d(2027, 1, 15)),
        d(2027, 3, 15),
      );
      expect(next('FREQ=MONTHLY;BYMONTHDAY=1', d(2026, 12, 1)), d(2027, 1, 1));
    });

    test('yearly, including 29 Feb', () {
      expect(next('FREQ=YEARLY', d(2026, 12, 2)), d(2027, 12, 2));
      expect(next('FREQ=YEARLY', d(2028, 2, 29)), d(2029, 2, 28));
    });

    test('invalid BYDAY is rejected', () {
      expect(() => Rrule.parse('FREQ=WEEKLY;BYDAY=XX'), throwsFormatException);
    });
  });

  group('nextInstance', () {
    final clock = FixedClock.local(2026, 12, 2, 10);

    test('daily: due and reminder move one day, same wall time', () {
      final n = nextInstance(
        task(
          rrule: 'FREQ=DAILY',
          due: d(2026, 12, 2),
          reminder: clock.atLocal(d(2026, 12, 2), 9),
        ),
        clock,
      )!;
      expect(n.dueDate, d(2026, 12, 3));
      expect(n.reminderAt, clock.atLocal(d(2026, 12, 3), 9));
    });

    test('reminder keeps its wall time across the DST change', () {
      final c = FixedClock.local(2026, 3, 7, 10);
      final n = nextInstance(
        task(
          rrule: 'FREQ=WEEKLY',
          due: d(2026, 3, 7),
          reminder: c.atLocal(d(2026, 3, 7), 9),
        ),
        c,
      )!;
      expect(n.dueDate, d(2026, 3, 14));
      expect(n.reminderAt, DateTime.utc(2026, 3, 14, 13), reason: '09:00 EDT');
    });

    test('reminder on a different day than the due date keeps the offset', () {
      final n = nextInstance(
        task(
          rrule: 'FREQ=WEEKLY',
          due: d(2026, 12, 10),
          reminder: clock.atLocal(d(2026, 12, 9), 18),
        ),
        clock,
      )!;
      expect(n.dueDate, d(2026, 12, 17));
      expect(n.reminderAt, clock.atLocal(d(2026, 12, 16), 18));
    });

    test('overdue instance: next follows the old due date (as To Do)', () {
      final n = nextInstance(
        task(rrule: 'FREQ=DAILY', due: d(2026, 11, 25)),
        clock,
      )!;
      expect(n.dueDate, d(2026, 11, 26));
      expect(n.reminderAt, isNull);
    });

    test('no due date: based on the reminder date, else today', () {
      final withReminder = nextInstance(
        task(rrule: 'FREQ=DAILY', reminder: clock.atLocal(d(2026, 12, 5), 9)),
        clock,
      )!;
      expect(withReminder.dueDate, d(2026, 12, 6));
      expect(withReminder.reminderAt, clock.atLocal(d(2026, 12, 6), 9));
      expect(
        nextInstance(task(rrule: 'FREQ=DAILY'), clock)!.dueDate,
        d(2026, 12, 3),
      );
    });

    test('no or invalid recurrence gives null', () {
      expect(nextInstance(task(due: d(2026, 12, 2)), clock), isNull);
      expect(nextInstance(task(rrule: 'nonsense'), clock), isNull);
    });

    test('steps are copied incomplete, deleted ones dropped', () {
      Step step(String title, {bool done = false, bool deleted = false}) =>
          Step(
            SyncMeta(
              id: title,
              createdAt: DateTime.utc(2026),
              updatedAt: const Hlc(0, 0, 'n'),
              deleted: deleted,
            ),
            taskId: 't1',
            title: title,
            completed: done,
            sortOrder: title.length.toDouble(),
          );
      var n = 0;
      final copies = stepsForNextInstance(
        [step('a', done: true), step('bb'), step('gone', deleted: true)],
        't2',
        () => SyncMeta(
          id: 's${n++}',
          createdAt: DateTime.utc(2026),
          updatedAt: const Hlc(0, 0, 'n'),
        ),
      );
      expect(copies.map((s) => (s.title, s.completed, s.taskId)), [
        ('a', false, 't2'),
        ('bb', false, 't2'),
      ]);
      expect(copies.map((s) => s.id), ['s0', 's1']);
    });
  });

  group('reminders', () {
    final now = DateTime.utc(2026, 12, 2, 15);
    final due = task(
      id: 'due',
      reminder: now.subtract(const Duration(minutes: 1)),
    );
    final missed = task(
      id: 'missed',
      reminder: now.subtract(const Duration(hours: 3)),
    );
    final stale = task(
      id: 'stale',
      reminder: now.subtract(const Duration(days: 2)),
    );
    final future = task(
      id: 'future',
      reminder: now.add(const Duration(minutes: 5)),
    );
    final later = task(
      id: 'later',
      reminder: now.add(const Duration(hours: 5)),
    );
    final done = task(id: 'done', reminder: now, done: true);
    final gone = task(id: 'gone', reminder: now, deleted: true);
    final all = [due, missed, stale, future, later, done, gone];

    test('due now, flags missed ones, skips stale/future/done/deleted', () {
      final r = dueReminders(all, now: now, fired: const {});
      expect(
        [for (final x in r) (x.task.id, x.missed)],
        [('missed', true), ('due', false)],
      );
    });

    test('fired reminders do not repeat, but a changed time does', () {
      expect(
        dueReminders([due], now: now, fired: {'due': due.reminderAt!}),
        isEmpty,
      );
      expect(
        dueReminders(
          [due],
          now: now,
          fired: {'due': now.subtract(const Duration(hours: 1))},
        ),
        hasLength(1),
        reason: 'snoozed/edited reminder fires again',
      );
    });

    test('stale reminders are reported for silent handling', () {
      expect(staleReminders(all, now: now, fired: const {}).map((t) => t.id), [
        'stale',
      ]);
    });

    test('next reminder is the soonest unfired future one', () {
      expect(
        nextReminderAfter(all, now: now, fired: const {}),
        future.reminderAt,
      );
      expect(
        nextReminderAfter(all, now: now, fired: {'future': future.reminderAt!}),
        later.reminderAt,
      );
    });
  });
}
