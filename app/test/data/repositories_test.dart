import 'package:core/core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focus_tasks/data/app_services.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/data/repositories/settings_repository.dart';

void main() {
  late AppDatabase db;
  late FixedClock clock;
  late AppServices s;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    clock = FixedClock.local(2026, 12, 2, 10);
    s = await AppServices.open(db, clock);
  });

  tearDown(() => db.close());

  Future<String> defaultList() async =>
      (await s.settings.get(SettingKeys.defaultListId))!;

  test('first run creates a default "Tasks" list once', () async {
    final lists = await s.lists.allLists();
    expect(lists.map((l) => l.name), ['Tasks']);
    expect(await defaultList(), lists.single.id);
    await s.ensureDefaultList();
    expect(await s.lists.allLists(), hasLength(1));
  });

  test('new tasks go to the top and are dirty with an HLC', () async {
    final listId = await defaultList();
    final a = await s.tasks.create(listId: listId, title: 'a');
    clock.advance(const Duration(seconds: 1));
    final b = await s.tasks.create(listId: listId, title: 'b');
    expect(b.sortOrder, lessThan(a.sortOrder));
    expect(b.meta.updatedAt > a.meta.updatedAt, isTrue);
    expect(isUuidV7(a.id), isTrue);

    final row = await (db.select(
      db.tasks,
    )..where((t) => t.id.equals(a.id))).getSingle();
    expect(row.dirty, isTrue);
    expect(row.serverSeq, isNull);
  });

  test('save stamps a newer HLC each time', () async {
    final t = await s.tasks.create(listId: await defaultList(), title: 'x');
    final saved = await s.tasks.save(t.copyWith(title: 'y'));
    expect(saved.meta.updatedAt > t.meta.updatedAt, isTrue);
    expect((await s.tasks.byId(t.id))!.title, 'y');
  });

  test('complete and uncomplete', () async {
    final t = await s.tasks.create(listId: await defaultList(), title: 'x');
    final done = (await s.tasks.setCompleted(t, completed: true)).task;
    expect(done.completedAt, clock.nowUtc());
    final open = (await s.tasks.setCompleted(done, completed: false)).task;
    expect(open.completedAt, isNull);
  });

  test('completing a recurring task creates the next instance', () async {
    final listId = await defaultList();
    final created = await s.tasks.create(
      listId: listId,
      title: 'Standup',
      dueDate: LocalDate(2026, 12, 2),
      reminderAt: clock.atLocal(LocalDate(2026, 12, 2), 9, 30),
      recurrence: 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
      important: true,
      myDayDate: LocalDate(2026, 12, 2),
    );
    final t = await s.tasks.save(created.copyWith(notes: 'agenda'));
    final step = await s.tasks.addStep(t.id, 'blockers');
    await s.tasks.saveStep(step.copyWith(completed: true));

    final result = await s.tasks.setCompleted(t, completed: true);
    final next = result.next!;
    expect(result.task.recurrence, isNull, reason: 'series moves on');
    expect(next.title, 'Standup');
    expect(next.notes, 'agenda');
    expect(next.important, isTrue);
    expect(next.listId, listId);
    expect(next.recurrence, 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR');
    expect(next.dueDate, LocalDate(2026, 12, 3));
    expect(next.reminderAt, clock.atLocal(LocalDate(2026, 12, 3), 9, 30));
    expect(next.myDayDate, isNull, reason: 'My Day is not carried over');
    expect(next.isCompleted, isFalse);
    final nextSteps = await s.tasks.stepsOf(next.id);
    expect(nextSteps.map((st) => (st.title, st.completed)), [
      ('blockers', false),
    ]);

    // Completing the already-completed instance again creates nothing new.
    final again = await s.tasks.setCompleted(result.task, completed: true);
    expect(again.next, isNull);
  });

  test(
    'delete is a soft delete of task and steps, and undo restores',
    () async {
      final t = await s.tasks.create(listId: await defaultList(), title: 'x');
      await s.tasks.addStep(t.id, 'one');
      await s.tasks.addStep(t.id, 'two');

      final deleted = await s.tasks.delete(t);
      expect(await s.tasks.watchAll().first, isEmpty);
      expect(await s.tasks.stepsOf(t.id), isEmpty);
      final rows = await db.select(db.tasks).get();
      expect(rows.single.deleted, isTrue, reason: 'tombstone kept');

      await s.tasks.restore(deleted);
      expect((await s.tasks.watchAll().first).single.title, 'x');
      expect((await s.tasks.stepsOf(t.id)).map((st) => st.title), [
        'one',
        'two',
      ]);
    },
  );

  test('move puts the task at the top of the target list', () async {
    final home = await defaultList();
    final other = await s.lists.createList('Groceries');
    final existing = await s.tasks.create(listId: other.id, title: 'eggs');
    final t = await s.tasks.create(listId: home, title: 'milk');
    final moved = await s.tasks.move(t, other.id);
    expect(moved.listId, other.id);
    expect(moved.sortOrder, lessThan(existing.sortOrder));
  });

  test(
    'reorder places between neighbours and rebalances when needed',
    () async {
      final listId = await defaultList();
      final c = await s.tasks.create(listId: listId, title: 'c');
      final b = await s.tasks.create(listId: listId, title: 'b');
      final a = await s.tasks.create(listId: listId, title: 'a');
      await s.tasks.reorder(c, before: a, after: b);

      Future<List<String>> order() async => sortTasks(
        await s.tasks.watchAll().first,
        SortMode.manual,
      ).map((t) => t.title).toList();
      expect(await order(), ['a', 'c', 'b']);

      // Force a gap too small to split.
      final a2 = await s.tasks.save(
        (await s.tasks.byId(a.id))!.copyWith(sortOrder: 1),
      );
      final b2 = await s.tasks.save(
        (await s.tasks.byId(b.id))!.copyWith(sortOrder: 1 + 1e-12),
      );
      await s.tasks.reorder((await s.tasks.byId(c.id))!, before: a2, after: b2);
      expect(await order(), ['a', 'c', 'b']);
    },
  );

  test(
    'deleting a list deletes its tasks; deleting a group ungroups',
    () async {
      final group = await s.lists.createGroup('Home');
      final list = await s.lists.createList('Chores', groupId: group.id);
      await s.tasks.create(listId: list.id, title: 'vacuum');

      await s.lists.deleteGroup(group);
      expect(await s.lists.watchGroups().first, isEmpty);
      final chores = (await s.lists.allLists()).firstWhere(
        (l) => l.name == 'Chores',
      );
      expect(chores.groupId, isNull);

      await s.lists.deleteList(chores);
      expect((await s.lists.allLists()).map((l) => l.name), ['Tasks']);
      expect(await s.tasks.watchAll().first, isEmpty);
    },
  );

  test('settings use the key as row id and update in place', () async {
    await s.settings.set(SettingKeys.theme, 'dark');
    await s.settings.set(SettingKeys.theme, 'light');
    expect(await s.settings.get(SettingKeys.theme), 'light');
    final rows = await (db.select(
      db.settings,
    )..where((r) => r.id.equals(SettingKeys.theme))).get();
    expect(rows, hasLength(1));
  });

  test('HLC state survives reopening (monotonic across restarts)', () async {
    final t = await s.tasks.create(listId: await defaultList(), title: 'x');
    clock.set(
      clock.nowUtc().subtract(const Duration(hours: 1)),
    ); // clock went back
    final reopened = await AppServices.open(db, clock);
    final saved = await reopened.tasks.save(t.copyWith(title: 'y'));
    expect(saved.meta.updatedAt > t.meta.updatedAt, isTrue);
    expect(saved.meta.updatedAt.nodeId, t.meta.updatedAt.nodeId);
  });

  test('schema matches the CLAUDE.md table names', () {
    expect(
      db.allTables.map((t) => t.actualTableName).toSet(),
      containsAll(<String>[
        'list_groups',
        'lists',
        'tasks',
        'steps',
        'attachments',
        'pomodoro_sessions',
        'settings',
        'local_settings',
      ]),
    );
  });
}
