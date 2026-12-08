import 'package:core/core.dart';
import 'package:test/test.dart';

SyncMeta _meta(String id, {bool deleted = false}) => SyncMeta(
  id: id,
  createdAt: DateTime.utc(2026, 11, 30, 9),
  updatedAt: const Hlc(1764493200000, 0, 'node1'),
  deleted: deleted,
  serverSeq: 42,
);

void main() {
  final records = <SyncedRecord>[
    ListGroup(_meta('g1'), name: 'Work', sortOrder: 1),
    TaskList(
      _meta('l1'),
      groupId: 'g1',
      name: 'Errands',
      emoji: '🛒',
      themeColor: '#3366ff',
      sortOrder: 2.5,
      showCompleted: true,
      sortMode: SortMode.due,
    ),
    Task(
      _meta('t1'),
      listId: 'l1',
      title: 'Buy milk',
      notes: '2%',
      important: true,
      completedAt: DateTime.utc(2026, 11, 30, 10),
      dueDate: LocalDate(2026, 12, 3),
      reminderAt: DateTime.utc(2026, 12, 3, 20),
      recurrence: 'FREQ=WEEKLY;BYDAY=MO',
      myDayDate: LocalDate(2026, 11, 30),
      sortOrder: 0.5,
      source: 'mstodo:abc',
    ),
    Task(_meta('t2'), listId: 'l1', title: 'Bare', sortOrder: 1),
    Step(_meta('s1'), taskId: 't1', title: 'Check fridge', sortOrder: 1),
    Attachment(
      _meta('a1'),
      taskId: 't1',
      filename: 'receipt.pdf',
      mime: 'application/pdf',
      size: 1234,
      sha256: 'deadbeef',
    ),
    PomodoroSession(
      _meta('p1'),
      taskId: 't1',
      kind: PomodoroKind.shortBreak,
      startedAt: DateTime.utc(2026, 11, 30, 9),
      plannedSeconds: 300,
    ),
    Setting(_meta('pomodoro.work_minutes', deleted: true), value: '25'),
  ];

  group('models', () {
    for (final record in records) {
      test('${record.runtimeType} ${record.id} round-trips via JSON', () {
        final json = record.toJson();
        final decoded = recordFromJson(record.table, json);
        expect(decoded.runtimeType, record.runtimeType);
        expect(decoded.toJson(), json);
      });
    }

    test('booleans also decode from SQLite integers', () {
      final json = records[2].toJson()
        ..['important'] = 1
        ..['deleted'] = 0;
      final task = Task.fromJson(json);
      expect(task.important, isTrue);
      expect(task.meta.deleted, isFalse);
    });

    test('My Day membership is by date; open tasks carry over', () {
      final task = records[2] as Task;
      expect(task.isInMyDay(LocalDate(2026, 11, 30)), isTrue);
      expect(task.isLateForMyDay(LocalDate(2026, 11, 30)), isFalse);
      expect(task.isInMyDay(LocalDate(2026, 12, 1)), task.completedAt == null);
      final done = task.copyWith(completedAt: DateTime.utc(2026, 11, 30));
      expect(done.isInMyDay(LocalDate(2026, 12, 1)), isFalse);
    });

    test('a task due today is in My Day without being added', () {
      final today = LocalDate(2026, 12, 8);
      final task = (records[2] as Task).copyWith(
        myDayDate: null,
        dueDate: today,
      );
      expect(task.isInMyDay(today), isTrue);
      expect(task.isAddedToMyDay(today), isFalse);
      expect(task.isInMyDay(today.addDays(1)), isFalse, reason: 'next day');
    });

    test('pomodoro planned end is timestamp-based', () {
      final p = records[6] as PomodoroSession;
      expect(p.plannedEnd, DateTime.utc(2026, 11, 30, 9, 5));
    });

    test('unknown table name is rejected', () {
      expect(() => SyncTable.fromWire('nope'), throwsFormatException);
    });
  });

  group('last-write-wins', () {
    const older = Hlc(1, 0, 'a');
    const newer = Hlc(2, 0, 'a');

    test('applies when nothing stored', () {
      expect(
        shouldApply(
          incoming: older,
          incomingDeleted: false,
          stored: null,
          storedDeleted: false,
        ),
        isTrue,
      );
    });

    test('newer wins, older is stale', () {
      expect(
        shouldApply(
          incoming: newer,
          incomingDeleted: false,
          stored: older,
          storedDeleted: true,
        ),
        isTrue,
      );
      expect(
        shouldApply(
          incoming: older,
          incomingDeleted: true,
          stored: newer,
          storedDeleted: false,
        ),
        isFalse,
      );
    });

    test('tombstone wins an exact tie', () {
      expect(
        shouldApply(
          incoming: older,
          incomingDeleted: true,
          stored: older,
          storedDeleted: false,
        ),
        isTrue,
      );
      expect(
        shouldApply(
          incoming: older,
          incomingDeleted: false,
          stored: older,
          storedDeleted: false,
        ),
        isFalse,
      );
    });
  });

  test('sync DTOs round-trip', () {
    final push = PushRequest([
      for (final r in records) SyncChange.fromRecord(r),
    ]);
    final pushBack = PushRequest.fromJson(push.toJson());
    expect(pushBack.toJson(), push.toJson());

    final pull = PullResponse(changes: push.changes, nextSince: 99, more: true);
    expect(PullResponse.fromJson(pull.toJson()).toJson(), pull.toJson());

    const resp = PushResponse(
      accepted: [Accepted('t1', 7)],
      rejected: [Rejected('t2', 'stale')],
    );
    expect(PushResponse.fromJson(resp.toJson()).toJson(), resp.toJson());
  });
}
