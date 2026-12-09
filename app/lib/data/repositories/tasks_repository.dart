import 'package:core/core.dart';
import 'package:drift/drift.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/data/db/mappers.dart';
import 'package:focus_tasks/data/repositories/stamper.dart';

/// A deleted task and its steps, enough to undo the delete.
typedef DeletedTask = ({Task task, List<Step> steps});

/// Result of completing a task: the saved task and, for a recurring task,
/// the next instance that was created.
typedef Completion = ({Task task, Task? next});

/// Tasks and steps. Every write stamps a fresh HLC, marks the row dirty and
/// soft-deletes instead of removing (CLAUDE.md §3).
class TasksRepository {
  new(this._db, this._stamper);

  final AppDatabase _db;
  final Stamper _stamper;

  Clock get _clock => _stamper.clock;

  // --- Reads ---------------------------------------------------------------

  Stream<List<Task>> watchAll() =>
      (_db.select(_db.tasks)..where((t) => t.deleted.equals(false)))
          .watch()
          .map((rows) => rows.map(taskFromRow).toList());

  /// One-off read of every live task.
  Future<List<Task>> allLive() async => (await (_db.select(
    _db.tasks,
  )..where((t) => t.deleted.equals(false))).get()).map(taskFromRow).toList();

  /// Live steps of every task, grouped by task id and sorted.
  Stream<Map<String, List<Step>>> watchAllSteps() =>
      (_db.select(_db.steps)
            ..where((s) => s.deleted.equals(false))
            ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
          .watch()
          .map((rows) {
            final byTask = <String, List<Step>>{};
            for (final r in rows) {
              byTask.putIfAbsent(r.taskId, () => []).add(stepFromRow(r));
            }
            return byTask;
          });

  Future<Task?> byId(String id) async {
    final row = await (_db.select(
      _db.tasks,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : taskFromRow(row);
  }

  Future<List<Step>> stepsOf(String taskId) async {
    final rows =
        await (_db.select(_db.steps)
              ..where((s) => s.taskId.equals(taskId) & s.deleted.equals(false))
              ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
            .get();
    return rows.map(stepFromRow).toList();
  }

  // --- Task writes ---------------------------------------------------------

  /// Creates a task at the top of [listId], as To Do does.
  Future<Task> create({
    required String listId,
    required String title,
    LocalDate? dueDate,
    DateTime? reminderAt,
    String? recurrence,
    bool important = false,
    LocalDate? myDayDate,
  }) => _db.transaction(() async {
    final task = Task(
      _stamper.create(),
      listId: listId,
      title: title,
      dueDate: dueDate,
      reminderAt: reminderAt,
      recurrence: recurrence,
      important: important,
      myDayDate: myDayDate,
      sortOrder: orderBetween(null, await _minOrder(listId)),
    );
    await _db.into(_db.tasks).insert(taskToRow(task));
    await _stamper.persist();
    return task;
  });

  /// Writes [task] (any field changes) with a fresh HLC. Also used to undo:
  /// saving an earlier snapshot restores it.
  Future<Task> save(Task task) => _db.transaction(() async {
    final saved = task.copyWith(
      meta: _stamper.touch(task.meta, deleted: false),
    );
    await _db.into(_db.tasks).insertOnConflictUpdate(taskToRow(saved));
    await _stamper.persist();
    return saved;
  });

  /// Marks [task] complete or not. Completing a recurring task also creates
  /// the next instance (CLAUDE.md §3): same list, title, notes, importance
  /// and recurrence, steps copied as incomplete, next due date and reminder
  /// from the RRULE. The completed instance drops its recurrence, so the
  /// series continues only in the new instance (un-completing it later can't
  /// spawn a duplicate).
  Future<Completion> setCompleted(Task task, {required bool completed}) =>
      _db.transaction(() async {
        if (!completed) {
          return (
            task: await save(task.copyWith(completedAt: null)),
            next: null,
          );
        }
        final dates = task.isCompleted ? null : nextInstance(task, _clock);
        final saved = await save(
          task.copyWith(
            completedAt: _clock.nowUtc(),
            recurrence: dates == null ? task.recurrence : null,
          ),
        );
        if (dates == null) return (task: saved, next: null);

        final next = Task(
          _stamper.create(),
          listId: task.listId,
          title: task.title,
          notes: task.notes,
          important: task.important,
          dueDate: dates.dueDate,
          reminderAt: dates.reminderAt,
          recurrence: task.recurrence,
          sortOrder: task.sortOrder,
        );
        await _db.into(_db.tasks).insert(taskToRow(next));
        for (final s in stepsForNextInstance(
          await stepsOf(task.id),
          next.id,
          _stamper.create,
        )) {
          await _db.into(_db.steps).insert(stepToRow(s));
        }
        await _stamper.persist();
        return (task: saved, next: next);
      });

  /// Moves [task] to the top of [listId].
  Future<Task> move(Task task, String listId) async {
    if (task.listId == listId) return task;
    return await save(
      task.copyWith(
        listId: listId,
        sortOrder: orderBetween(null, await _minOrder(listId)),
      ),
    );
  }

  /// Places [task] between [before] and [after] (either may be null for the
  /// list's start or end). Renumbers the list if the gap has run out.
  Future<void> reorder(Task task, {Task? before, Task? after}) async {
    if (before != null &&
        after != null &&
        needsRebalance(before.sortOrder, after.sortOrder)) {
      await _rebalance(task.listId);
      final b = await byId(before.id);
      final a = await byId(after.id);
      final t = await byId(task.id);
      if (b == null || a == null || t == null) return;
      return await reorder(t, before: b, after: a);
    }
    await save(
      task.copyWith(
        sortOrder: orderBetween(before?.sortOrder, after?.sortOrder),
      ),
    );
  }

  /// Soft-deletes [task] and its steps; returns what is needed to undo.
  Future<DeletedTask> delete(Task task) => _db.transaction(() async {
    final steps = await stepsOf(task.id);
    await _db
        .into(_db.tasks)
        .insertOnConflictUpdate(
          taskToRow(
            task.copyWith(meta: _stamper.touch(task.meta, deleted: true)),
          ),
        );
    for (final s in steps) {
      await _db
          .into(_db.steps)
          .insertOnConflictUpdate(
            stepToRow(s.copyWith(meta: _stamper.touch(s.meta, deleted: true))),
          );
    }
    await _stamper.persist();
    return (task: task, steps: steps);
  });

  Future<void> restore(DeletedTask deleted) => _db.transaction(() async {
    await save(deleted.task);
    for (final s in deleted.steps) {
      await saveStep(s);
    }
  });

  // --- Steps ---------------------------------------------------------------

  Future<Step> addStep(String taskId, String title) =>
      _db.transaction(() async {
        final last =
            await (_db.selectOnly(_db.steps)
                  ..addColumns([_db.steps.sortOrder.max()])
                  ..where(
                    _db.steps.taskId.equals(taskId) &
                        _db.steps.deleted.equals(false),
                  ))
                .map((r) => r.read(_db.steps.sortOrder.max()))
                .getSingle();
        final step = Step(
          _stamper.create(),
          taskId: taskId,
          title: title,
          sortOrder: orderBetween(last, null),
        );
        await _db.into(_db.steps).insert(stepToRow(step));
        await _stamper.persist();
        return step;
      });

  Future<Step> saveStep(Step step) => _db.transaction(() async {
    final saved = step.copyWith(
      meta: _stamper.touch(step.meta, deleted: false),
    );
    await _db.into(_db.steps).insertOnConflictUpdate(stepToRow(saved));
    await _stamper.persist();
    return saved;
  });

  Future<void> deleteStep(Step step) => _db.transaction(() async {
    await _db
        .into(_db.steps)
        .insertOnConflictUpdate(
          stepToRow(
            step.copyWith(meta: _stamper.touch(step.meta, deleted: true)),
          ),
        );
    await _stamper.persist();
  });

  // --- Helpers -------------------------------------------------------------

  Future<double?> _minOrder(String listId) =>
      (_db.selectOnly(_db.tasks)
            ..addColumns([_db.tasks.sortOrder.min()])
            ..where(
              _db.tasks.listId.equals(listId) & _db.tasks.deleted.equals(false),
            ))
          .map((r) => r.read(_db.tasks.sortOrder.min()))
          .getSingle();

  Future<void> _rebalance(String listId) => _db.transaction(() async {
    final rows =
        await (_db.select(_db.tasks)
              ..where((t) => t.listId.equals(listId) & t.deleted.equals(false))
              ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
            .get();
    for (final (i, row) in rows.indexed) {
      final t = taskFromRow(row);
      await _db
          .into(_db.tasks)
          .insertOnConflictUpdate(
            taskToRow(
              t.copyWith(meta: _stamper.touch(t.meta), sortOrder: i + 1.0),
            ),
          );
    }
    await _stamper.persist();
  });
}
