import 'package:core/core.dart';
import 'package:drift/drift.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/data/db/mappers.dart';
import 'package:focus_tasks/data/repositories/stamper.dart';

/// Lists and list groups.
class ListsRepository {
  new(this._db, this._stamper);

  final AppDatabase _db;
  final Stamper _stamper;

  Stream<List<ListGroup>> watchGroups() =>
      (_db.select(_db.listGroups)
            ..where((g) => g.deleted.equals(false))
            ..orderBy([(g) => OrderingTerm.asc(g.sortOrder)]))
          .watch()
          .map((rows) => rows.map(groupFromRow).toList());

  Stream<List<TaskList>> watchLists() =>
      (_db.select(_db.taskLists)
            ..where((l) => l.deleted.equals(false))
            ..orderBy([(l) => OrderingTerm.asc(l.sortOrder)]))
          .watch()
          .map((rows) => rows.map(listFromRow).toList());

  Future<List<TaskList>> allLists() async {
    final rows =
        await (_db.select(_db.taskLists)
              ..where((l) => l.deleted.equals(false))
              ..orderBy([(l) => OrderingTerm.asc(l.sortOrder)]))
            .get();
    return rows.map(listFromRow).toList();
  }

  Future<TaskList> createList(
    String name, {
    String? groupId,
    String? emoji,
    String? themeColor,
  }) => _db.transaction(() async {
    final max =
        await (_db.selectOnly(_db.taskLists)
              ..addColumns([_db.taskLists.sortOrder.max()])
              ..where(_db.taskLists.deleted.equals(false)))
            .map((r) => r.read(_db.taskLists.sortOrder.max()))
            .getSingle();
    final list = TaskList(
      _stamper.create(),
      name: name,
      groupId: groupId,
      emoji: emoji,
      themeColor: themeColor,
      sortOrder: orderBetween(max, null),
    );
    await _db.into(_db.taskLists).insert(listToRow(list));
    await _stamper.persist();
    return list;
  });

  Future<TaskList> saveList(TaskList list) => _db.transaction(() async {
    final saved = list.copyWith(
      meta: _stamper.touch(list.meta, deleted: false),
    );
    await _db.into(_db.taskLists).insertOnConflictUpdate(listToRow(saved));
    await _stamper.persist();
    return saved;
  });

  /// Soft-deletes [list] with all its tasks and their steps.
  Future<void> deleteList(TaskList list) => _db.transaction(() async {
    await _db
        .into(_db.taskLists)
        .insertOnConflictUpdate(
          listToRow(
            list.copyWith(meta: _stamper.touch(list.meta, deleted: true)),
          ),
        );
    final tasks = await (_db.select(
      _db.tasks,
    )..where((t) => t.listId.equals(list.id) & t.deleted.equals(false))).get();
    for (final row in tasks) {
      final t = taskFromRow(row);
      await _db
          .into(_db.tasks)
          .insertOnConflictUpdate(
            taskToRow(t.copyWith(meta: _stamper.touch(t.meta, deleted: true))),
          );
      final steps = await (_db.select(
        _db.steps,
      )..where((s) => s.taskId.equals(t.id) & s.deleted.equals(false))).get();
      for (final sr in steps) {
        final s = stepFromRow(sr);
        await _db
            .into(_db.steps)
            .insertOnConflictUpdate(
              stepToRow(
                s.copyWith(meta: _stamper.touch(s.meta, deleted: true)),
              ),
            );
      }
    }
    await _stamper.persist();
  });

  Future<ListGroup> createGroup(String name) => _db.transaction(() async {
    final max =
        await (_db.selectOnly(_db.listGroups)
              ..addColumns([_db.listGroups.sortOrder.max()])
              ..where(_db.listGroups.deleted.equals(false)))
            .map((r) => r.read(_db.listGroups.sortOrder.max()))
            .getSingle();
    final group = ListGroup(
      _stamper.create(),
      name: name,
      sortOrder: orderBetween(max, null),
    );
    await _db.into(_db.listGroups).insert(groupToRow(group));
    await _stamper.persist();
    return group;
  });

  Future<ListGroup> saveGroup(ListGroup group) => _db.transaction(() async {
    final saved = group.copyWith(
      meta: _stamper.touch(group.meta, deleted: false),
    );
    await _db.into(_db.listGroups).insertOnConflictUpdate(groupToRow(saved));
    await _stamper.persist();
    return saved;
  });

  /// Deletes [group]; its lists become ungrouped (To Do's "Ungroup lists").
  Future<void> deleteGroup(ListGroup group) => _db.transaction(() async {
    final lists =
        await (_db.select(_db.taskLists)..where(
              (l) => l.groupId.equals(group.id) & l.deleted.equals(false),
            ))
            .get();
    for (final row in lists) {
      final l = listFromRow(row);
      await _db
          .into(_db.taskLists)
          .insertOnConflictUpdate(
            listToRow(l.copyWith(meta: _stamper.touch(l.meta), groupId: null)),
          );
    }
    await _db
        .into(_db.listGroups)
        .insertOnConflictUpdate(
          groupToRow(
            group.copyWith(meta: _stamper.touch(group.meta, deleted: true)),
          ),
        );
    await _stamper.persist();
  });
}
