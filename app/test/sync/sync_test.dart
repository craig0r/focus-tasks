import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focus_tasks/services/sync_api.dart';

import 'sync_harness.dart';

void main() {
  late FakeServer server;
  late Device a;
  late Device b;

  setUp(() async {
    server = FakeServer();
    a = await Device.create('A');
    b = await Device.create('B');
  });

  tearDown(() async {
    await a.close();
    await b.close();
    server.close();
  });

  /// Real time passing: every device and the server move together.
  void tick(Duration d) {
    a.clock.advance(d);
    b.clock.advance(d);
    (server.clock as FixedClock).advance(d);
  }

  Future<void> syncAll() async {
    await a.sync(server);
    await b.sync(server);
    await a.sync(server);
  }

  test('a second install receives everything and converges exactly', () async {
    final group = await a.services.lists.createGroup('Home');
    final list = await a.services.lists.createList(
      'Groceries',
      groupId: group.id,
      emoji: '🛒',
    );
    final t = await a.services.tasks.create(
      listId: list.id,
      title: 'Milk',
      dueDate: LocalDate(2026, 12, 3),
      recurrence: 'FREQ=WEEKLY',
    );
    await a.services.tasks.addStep(t.id, 'Check fridge');
    await a.services.settings.set('theme', 'dark');
    await a.services.pomodoro.start(
      PomodoroKind.work,
      plannedSeconds: 1500,
      taskId: t.id,
    );

    final pushed = await a.sync(server);
    expect(pushed.pushed, greaterThan(5));
    await b.sync(server);
    await a.sync(server);

    expect(await b.snapshot(), await a.snapshot());
    expect(await b.services.settings.get('theme'), 'dark');
  });

  test('the second install adopts the first one\'s "Tasks" list', () async {
    final aDefault = await a.defaultListId();
    await a.addTask('From A');
    await a.sync(server);
    await b.sync(server);

    final names = (await b.lists()).map((l) => l.name).toList();
    expect(names, ['Tasks'], reason: 'no duplicate default list');
    expect(await b.defaultListId(), aDefault);
    expect((await b.tasks()).single.title, 'From A');
  });

  test('a used local default list is kept, not discarded', () async {
    await a.addTask('From A');
    await a.sync(server);
    await b.addTask('Typed on B before enabling sync');
    await b.sync(server);
    await a.sync(server);
    expect((await b.tasks()).map((t) => t.title).toSet(), {
      'From A',
      'Typed on B before enabling sync',
    });
    expect(await a.snapshot(), await b.snapshot());
  });

  test('offline edits on both devices reconcile', () async {
    await syncAll();
    await a.addTask('A offline');
    await b.addTask('B offline');
    await syncAll();
    final titles = {for (final t in await a.tasks()) t.title};
    expect(titles, {'A offline', 'B offline'});
    expect(await a.snapshot(), await b.snapshot());
  });

  test('conflicting edits: the later edit wins on both devices', () async {
    final t = await a.addTask('Original');
    await syncAll();

    tick(const Duration(minutes: 1));
    await b.services.tasks.save(
      (await b.services.tasks.byId(t.id))!.copyWith(title: 'B edit'),
    );
    tick(const Duration(minutes: 1));
    await a.services.tasks.save(
      (await a.services.tasks.byId(t.id))!.copyWith(title: 'A edit'),
    );

    // A pushes first; B's older edit is then rejected as stale and replaced.
    await a.sync(server);
    await b.sync(server);
    expect((await b.services.tasks.byId(t.id))!.title, 'A edit');
    await a.sync(server);
    expect(await a.snapshot(), await b.snapshot());
  });

  test('the later edit wins even if it syncs second', () async {
    final t = await a.addTask('Original');
    await syncAll();
    tick(const Duration(minutes: 1));
    await a.services.tasks.save(
      (await a.services.tasks.byId(t.id))!.copyWith(title: 'A older'),
    );
    tick(const Duration(minutes: 1));
    await b.services.tasks.save(
      (await b.services.tasks.byId(t.id))!.copyWith(title: 'B newer'),
    );

    await b.sync(server);
    await a.sync(server); // A's push is stale; A pulls B's version
    expect((await a.services.tasks.byId(t.id))!.title, 'B newer');
    expect(await a.services.sync.dirtyCount(), 0, reason: 'no retry loop');
  });

  test('delete vs edit: whichever happened later wins', () async {
    final t = await a.addTask('Doomed');
    await syncAll();
    tick(const Duration(minutes: 1));
    await b.services.tasks.save(
      (await b.services.tasks.byId(t.id))!.copyWith(notes: 'edited'),
    );
    tick(const Duration(minutes: 1));
    await a.services.tasks.delete((await a.services.tasks.byId(t.id))!);
    await syncAll();
    await b.sync(server);
    expect(await b.tasks(), isEmpty, reason: 'later delete wins');
    expect(
      (await b.allTasksIncludingDeleted()).single.meta.deleted,
      isTrue,
      reason: 'tombstone kept, never hard-deleted',
    );
  });

  test('steps and completion of a recurring task sync', () async {
    final t = await a.services.tasks.create(
      listId: await a.defaultListId(),
      title: 'Standup',
      dueDate: LocalDate(2026, 12, 2),
      recurrence: 'FREQ=DAILY',
    );
    await a.services.tasks.addStep(t.id, 'Notes');
    await syncAll();
    await b.services.tasks.setCompleted(
      (await b.services.tasks.byId(t.id))!,
      completed: true,
    );
    await b.sync(server);
    await a.sync(server);
    final open = (await a.tasks()).where((x) => !x.isCompleted).single;
    expect(open.dueDate, LocalDate(2026, 12, 3));
    expect((await a.services.tasks.stepsOf(open.id)).single.title, 'Notes');
  });

  test('large changes push and pull in batches', () async {
    for (var i = 0; i < 25; i++) {
      await a.addTask('Task $i');
    }
    final requestsBefore = server.requests;
    await a.sync(server, batchSize: 10);
    expect(
      server.requests - requestsBefore,
      greaterThan(4),
      reason: 'several pushes and pulls',
    );
    await b.sync(server, batchSize: 10);
    expect(await b.tasks(), hasLength(25));
    expect(await b.services.sync.cursor(), server.store.lastSeq);
  });

  test('an edit made while a push is in flight stays dirty', () async {
    final t = await a.addTask('First');
    final batch = await a.services.sync.dirtyChanges();
    final response = await server.api().push(batch);
    await a.services.tasks.save(t.copyWith(title: 'Edited meanwhile'));
    await a.services.sync.recordPushResult(batch, response);
    final dirty = await a.services.sync.dirtyChanges();
    expect(dirty.map((c) => c.row['title']), contains('Edited meanwhile'));
  });

  test('pulling advances the local clock past remote edits', () async {
    // B's clock runs 30 s ahead (within the allowed drift).
    final t = await a.addTask('X');
    await syncAll();
    b.clock.advance(const Duration(seconds: 30));
    final bEdit = await b.services.tasks.save(
      (await b.services.tasks.byId(t.id))!.copyWith(title: 'B'),
    );
    await b.sync(server);
    await a.sync(server);
    // A edits "earlier" by wall clock, but its HLC must still be newer.
    final edited = await a.services.tasks.save(
      (await a.services.tasks.byId(t.id))!.copyWith(title: 'A'),
    );
    await a.sync(server);
    await b.sync(server);
    expect(
      a.clock.nowUtc().isBefore(b.clock.nowUtc()),
      isTrue,
      reason: "A's wall clock is behind B's",
    );
    expect(
      edited.meta.updatedAt > bEdit.meta.updatedAt,
      isTrue,
      reason: "but having seen B's edit, its HLC is newer",
    );
    expect((await b.services.tasks.byId(t.id))!.title, 'A');
  });

  test('a PC clock far ahead of the server is reported, edits kept', () async {
    final ahead = await Device.create(
      'Ahead',
      clock: FixedClock.local(2026, 12, 2, 9, 30),
    );
    addTearDown(ahead.close);
    await ahead.addTask('From the future');
    await expectLater(
      ahead.sync(server),
      throwsA(
        isA<SyncException>().having(
          (e) => e.kind,
          'kind',
          SyncErrorKind.clockDrift,
        ),
      ),
    );
    expect(await ahead.services.sync.dirtyCount(), greaterThan(0));
  });

  test('a wrong token is reported as unauthorized', () async {
    await expectLater(
      SyncApiProbe.pushWith(server, 'wrong-token'),
      throwsA(
        isA<SyncException>().having(
          (e) => e.kind,
          'kind',
          SyncErrorKind.unauthorized,
        ),
      ),
    );
  });

  test('re-upload restores a server that lost its data', () async {
    await a.addTask('Precious');
    await a.sync(server);
    final fresh = FakeServer();
    addTearDown(fresh.close);
    await a.services.sync.markAllForUpload();
    await a.sync(fresh);
    final c = await Device.create('C');
    addTearDown(c.close);
    await c.sync(fresh);
    expect((await c.tasks()).single.title, 'Precious');
  });

  test(
    'local writes are dirty; synced rows are clean with server_seq',
    () async {
      await a.addTask('X');
      expect(await a.services.sync.dirtyCount(), greaterThan(0));
      await a.sync(server);
      expect(await a.services.sync.dirtyCount(), 0);
      final row = await a.db.select(a.db.tasks).getSingle();
      expect(row.serverSeq, isNotNull);
      expect(row.dirty, isFalse);
    },
  );
}

/// Pushes with an arbitrary token.
abstract final class SyncApiProbe {
  static Future<void> pushWith(FakeServer server, String token) async {
    final api = server.api(token: token);
    await api.push(const []);
  }
}
