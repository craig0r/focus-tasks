import 'package:core/core.dart';
import 'package:test/test.dart';

final today = LocalDate(2026, 12, 2); // Wednesday
final now = DateTime.utc(2026, 12, 2, 15);
var _n = 0;

Task task(
  String title, {
  double? order,
  bool important = false,
  bool done = false,
  bool deleted = false,
  LocalDate? due,
  LocalDate? myDay,
  DateTime? created,
  String notes = '',
}) {
  _n++;
  return Task(
    SyncMeta(
      id: 'id$_n'.padLeft(6, '0'),
      createdAt: created ?? DateTime.utc(2026, 11),
      updatedAt: const Hlc(0, 0, 'n'),
      deleted: deleted,
    ),
    listId: 'l1',
    title: title,
    notes: notes,
    sortOrder: order ?? _n.toDouble(),
    important: important,
    completedAt: done ? DateTime.utc(2026, 12) : null,
    dueDate: due,
    myDayDate: myDay,
  );
}

List<String> titles(Iterable<Task> ts) => [for (final t in ts) t.title];

void main() {
  group('inSmartList', () {
    final open = task('open');
    final done = task('done', done: true);
    final star = task('star', important: true);
    final starDone = task('starDone', important: true, done: true);
    final due = task('due', due: today);
    final dueDone = task('dueDone', due: today, done: true);
    final mine = task('mine', myDay: today);
    final mineYesterday = task('mineY', myDay: today.addDays(-1));
    final gone = task('gone', deleted: true, myDay: today, important: true);
    final all = [
      open,
      done,
      star,
      starDone,
      due,
      dueDone,
      mine,
      mineYesterday,
      gone,
    ];

    List<String> members(SmartList l) =>
        titles(all.where((t) => inSmartList(l, t, today)));

    test('My Day: added today, due today, or left over and still open', () {
      expect(members(SmartList.myDay), ['due', 'dueDone', 'mine', 'mineY']);
    });

    test('left over from earlier days: overdue or carried over, if open', () {
      final overdue = task('overdue', due: today.addDays(-1));
      final overdueDone = task(
        'overdueDone',
        due: today.addDays(-1),
        done: true,
      );
      final carriedDueToday = task(
        'carriedDueToday',
        myDay: today.addDays(-1),
        due: today,
      );
      final carriedDone = task(
        'carriedDone',
        myDay: today.addDays(-3),
        done: true,
      );
      expect(overdue.isLateForMyDay(today), isTrue);
      expect(overdue.isInMyDay(today), isTrue);
      expect(mineYesterday.isLateForMyDay(today), isTrue);
      expect(overdueDone.isInMyDay(today), isFalse);
      expect(carriedDone.isInMyDay(today), isFalse);
      expect(carriedDueToday.isInMyDay(today), isTrue);
      expect(
        carriedDueToday.isLateForMyDay(today),
        isFalse,
        reason: 'due today',
      );
      expect(due.isLateForMyDay(today), isFalse);
      expect(mine.isLateForMyDay(today), isFalse);
    });
    test('Important excludes completed', () {
      expect(members(SmartList.important), ['star']);
    });
    test('Planned needs a due date and is open', () {
      expect(members(SmartList.planned), ['due']);
    });
    test('All includes completed but not deleted', () {
      expect(members(SmartList.all), hasLength(8));
    });
    test('Completed', () {
      expect(members(SmartList.completed), ['done', 'starDone', 'dueDone']);
    });
  });

  group('plannedBucket (Sunday weeks, today Wed 2 Dec)', () {
    PlannedBucket b(int dayOffset, {int weekStart = DateTime.sunday}) =>
        plannedBucket(today.addDays(dayOffset), today, weekStart);

    test('overdue / today / tomorrow', () {
      expect(b(-1), PlannedBucket.overdue);
      expect(b(0), PlannedBucket.today);
      expect(b(1), PlannedBucket.tomorrow);
    });
    test('this week ends Saturday', () {
      expect(b(2), PlannedBucket.thisWeek); // Fri
      expect(b(3), PlannedBucket.thisWeek); // Sat
      expect(b(4), PlannedBucket.later); // Sun
    });
    test('Monday weeks extend this week to Sunday', () {
      expect(b(4, weekStart: DateTime.monday), PlannedBucket.thisWeek);
      expect(b(5, weekStart: DateTime.monday), PlannedBucket.later);
    });
    test('tomorrow wins even when it starts a new week', () {
      final sat = LocalDate(2026, 12, 5);
      expect(
        plannedBucket(sat.addDays(1), sat, DateTime.sunday),
        PlannedBucket.tomorrow,
      );
    });
  });

  test('groupPlanned orders buckets and tasks', () {
    final groups = groupPlanned(
      [
        task('later', due: today.addDays(30)),
        task('today', due: today),
        task('over2', due: today.addDays(-1)),
        task('over1', due: today.addDays(-5)),
        task('none'),
      ],
      today,
      DateTime.sunday,
    );
    expect(
      [for (final g in groups) g.$1],
      [PlannedBucket.overdue, PlannedBucket.today, PlannedBucket.later],
    );
    expect(titles(groups.first.$2), ['over1', 'over2']);
  });

  group('sortTasks', () {
    final a = task(
      'banana',
      order: 3,
      due: today.addDays(2),
      created: DateTime.utc(2026, 11, 3),
    );
    final b = task(
      'Apple',
      order: 1,
      important: true,
      created: DateTime.utc(2026, 11),
    );
    final c = task(
      'cherry',
      order: 2,
      due: today,
      important: true,
      created: DateTime.utc(2026, 11, 2),
    );
    final ts = [a, b, c];

    test(
      'manual',
      () => expect(titles(sortTasks(ts, SortMode.manual)), [
        'Apple',
        'cherry',
        'banana',
      ]),
    );
    test(
      'due, undated last',
      () => expect(titles(sortTasks(ts, SortMode.due)), [
        'cherry',
        'banana',
        'Apple',
      ]),
    );
    test(
      'importance then manual',
      () => expect(titles(sortTasks(ts, SortMode.importance)), [
        'Apple',
        'cherry',
        'banana',
      ]),
    );
    test(
      'alpha ignores case',
      () => expect(titles(sortTasks(ts, SortMode.alpha)), [
        'Apple',
        'banana',
        'cherry',
      ]),
    );
    test(
      'created newest first',
      () => expect(titles(sortTasks(ts, SortMode.created)), [
        'banana',
        'cherry',
        'Apple',
      ]),
    );
  });

  group('matchesSearch', () {
    final t = task('Buy milk', notes: 'Organic 2%');
    Step step(String title, {bool deleted = false}) => Step(
      SyncMeta(
        id: 's',
        createdAt: now,
        updatedAt: const Hlc(0, 0, 'n'),
        deleted: deleted,
      ),
      taskId: t.id,
      title: title,
      sortOrder: 1,
    );

    test(
      'title, case-insensitive',
      () => expect(matchesSearch(t, [], 'MILK'), isTrue),
    );
    test('notes', () => expect(matchesSearch(t, [], 'organic'), isTrue));
    test(
      'steps',
      () => expect(matchesSearch(t, [step('check fridge')], 'fridge'), isTrue),
    );
    test(
      'deleted steps ignored',
      () => expect(
        matchesSearch(t, [step('fridge', deleted: true)], 'fridge'),
        isFalse,
      ),
    );
    test('all terms required', () {
      expect(matchesSearch(t, [], 'buy organic'), isTrue);
      expect(matchesSearch(t, [], 'buy eggs'), isFalse);
    });
    test(
      'blank query matches nothing',
      () => expect(matchesSearch(t, [], '  '), isFalse),
    );
  });

  test('myDaySuggestions groups once each, skipping My Day (incl. due '
      'today) and done', () {
    final groups = myDaySuggestions(
      [
        task('overdue', due: today.addDays(-2)),
        task('today', due: today),
        task('soon', due: today.addDays(7)),
        task('far', due: today.addDays(8)),
        task('new', created: now.subtract(const Duration(hours: 3))),
        task('old', created: now.subtract(const Duration(days: 3))),
        task('alreadyMine', due: today, myDay: today),
        task('done', due: today, done: true),
      ],
      today: today,
      now: now,
    );
    expect(
      {for (final (g, ts) in groups) g: titles(ts)},
      {
        SuggestionGroup.dueSoon: ['soon'],
        SuggestionGroup.recentlyAdded: ['new'],
      },
    );
  });

  group('orderBetween', () {
    test('empty list starts at 1', () => expect(orderBetween(null, null), 1));
    test('before the first', () => expect(orderBetween(null, 1), 0));
    test('after the last', () => expect(orderBetween(3, null), 4));
    test('between neighbours', () => expect(orderBetween(1, 2), 1.5));
    test('repeated halving eventually needs a rebalance', () {
      var hi = 2.0;
      var steps = 0;
      while (!needsRebalance(1, hi)) {
        hi = orderBetween(1, hi);
        steps++;
      }
      expect(steps, greaterThan(25));
    });
  });

  test('Task.copyWith can clear nullable fields', () {
    final t = task('x', due: today, myDay: today);
    final cleared = t.copyWith(dueDate: null, myDayDate: null, title: 'y');
    expect(cleared.dueDate, isNull);
    expect(cleared.myDayDate, isNull);
    expect(cleared.title, 'y');
    expect(t.copyWith().toJson(), t.toJson());
  });
}
