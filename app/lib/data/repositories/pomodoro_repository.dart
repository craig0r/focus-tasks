import 'package:core/core.dart';
import 'package:drift/drift.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/data/db/mappers.dart';
import 'package:focus_tasks/data/repositories/stamper.dart';

/// Pomodoro sessions (synced, so a running timer follows you between
/// devices).
class PomodoroRepository {
  new(this._db, this._stamper);

  final AppDatabase _db;
  final Stamper _stamper;

  Stream<List<PomodoroSession>> watchAll() =>
      (_db.select(_db.pomodoroSessions)
            ..where((s) => s.deleted.equals(false))
            ..orderBy([(s) => OrderingTerm.asc(s.startedAt)]))
          .watch()
          .map((rows) => rows.map(pomodoroFromRow).toList());

  Future<List<PomodoroSession>> all() async {
    final rows = await (_db.select(
      _db.pomodoroSessions,
    )..where((s) => s.deleted.equals(false))).get();
    return rows.map(pomodoroFromRow).toList();
  }

  /// Starts a session now.
  Future<PomodoroSession> start(
    PomodoroKind kind, {
    required int plannedSeconds,
    String? taskId,
  }) => _db.transaction(() async {
    final session = PomodoroSession(
      _stamper.create(),
      kind: kind,
      startedAt: _stamper.clock.nowUtc(),
      plannedSeconds: plannedSeconds,
      taskId: taskId,
    );
    await _db.into(_db.pomodoroSessions).insert(pomodoroToRow(session));
    await _stamper.persist();
    return session;
  });

  /// Ends [session]: completed at its planned end, or abandoned now.
  Future<PomodoroSession> finish(
    PomodoroSession session, {
    required bool completed,
  }) => _db.transaction(() async {
    final ended = session.copyWith(
      meta: _stamper.touch(session.meta),
      endedAt: completed ? session.plannedEnd : _stamper.clock.nowUtc(),
      completed: completed,
    );
    await _db
        .into(_db.pomodoroSessions)
        .insertOnConflictUpdate(pomodoroToRow(ended));
    await _stamper.persist();
    return ended;
  });
}
