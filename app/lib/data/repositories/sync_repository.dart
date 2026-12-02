import 'package:core/core.dart';
import 'package:drift/drift.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/data/db/mappers.dart';
import 'package:focus_tasks/data/repositories/local_settings_repository.dart';
import 'package:focus_tasks/data/repositories/stamper.dart';

/// How each synced drift table maps to `core` records.
final class _Spec {
  const new(this.table, this.sync, this.read, this.write);

  final TableInfo<Table, Object?> table;
  final SyncTable sync;
  final SyncedRecord Function(Object? row) read;
  final Insertable<Object?> Function(SyncedRecord record, {required bool dirty})
  write;
}

/// Push/pull plumbing for the client side of CLAUDE.md §4.
///
/// Every local write sets `dirty = 1` (see the repositories). Here dirty
/// rows are collected for pushing, marked clean once the server accepts them
/// (only if unchanged meanwhile), and remote rows are applied by the same
/// last-write-wins rule the server uses.
class SyncRepository {
  new(this._db, this._stamper, this._local);

  static const cursorKey = 'sync.cursor';

  final AppDatabase _db;
  final Stamper _stamper;
  final LocalSettingsRepository _local;

  /// Push order: parents before children (not required for correctness,
  /// since rows are independent, but keeps a partial first sync tidy).
  late final List<_Spec> _specs = [
    _Spec(
      _db.listGroups,
      SyncTable.listGroups,
      (r) => groupFromRow(r! as ListGroupRow),
      (r, {required dirty}) => groupToRow(r as ListGroup, dirty: dirty),
    ),
    _Spec(
      _db.taskLists,
      SyncTable.lists,
      (r) => listFromRow(r! as TaskListRow),
      (r, {required dirty}) => listToRow(r as TaskList, dirty: dirty),
    ),
    _Spec(
      _db.tasks,
      SyncTable.tasks,
      (r) => taskFromRow(r! as TaskRow),
      (r, {required dirty}) => taskToRow(r as Task, dirty: dirty),
    ),
    _Spec(
      _db.steps,
      SyncTable.steps,
      (r) => stepFromRow(r! as StepRow),
      (r, {required dirty}) => stepToRow(r as Step, dirty: dirty),
    ),
    _Spec(
      _db.pomodoroSessions,
      SyncTable.pomodoroSessions,
      (r) => pomodoroFromRow(r! as PomodoroSessionRow),
      (r, {required dirty}) =>
          pomodoroToRow(r as PomodoroSession, dirty: dirty),
    ),
    _Spec(
      _db.settings,
      SyncTable.settings,
      (r) => settingFromRow(r! as SettingRow),
      (r, {required dirty}) => settingToRow(r as Setting, dirty: dirty),
    ),
  ];

  _Spec? _specFor(SyncTable t) {
    for (final s in _specs) {
      if (s.sync == t) return s;
    }
    return null; // attachments: not synced until a later milestone
  }

  GeneratedColumn<String> _text(_Spec s, String name) =>
      s.table.columnsByName[name]! as GeneratedColumn<String>;

  Expression<bool> _isDirty(_Spec s) =>
      (s.table.columnsByName['dirty']! as GeneratedColumn<bool>).equals(true);

  // --- Cursor ----------------------------------------------------------------

  Future<int> cursor() async =>
      int.tryParse(await _local.get(cursorKey) ?? '') ?? 0;

  Future<void> setCursor(int value) => _local.set(cursorKey, '$value');

  // --- Push ------------------------------------------------------------------

  /// Up to [limit] dirty rows across all synced tables.
  Future<List<SyncChange>> dirtyChanges({int limit = 500}) async {
    final out = <SyncChange>[];
    for (final s in _specs) {
      if (out.length >= limit) break;
      final query = _db.select(s.table)
        ..where((_) => _isDirty(s))
        ..limit(limit - out.length);
      for (final row in await query.get()) {
        out.add(SyncChange.fromRecord(s.read(row)));
      }
    }
    return out;
  }

  Future<int> dirtyCount() async {
    var n = 0;
    for (final s in _specs) {
      final count = countAll(filter: _isDirty(s));
      n +=
          await (_db.selectOnly(
            s.table,
          )..addColumns([count])).map((r) => r.read(count)).getSingle() ??
          0;
    }
    return n;
  }

  /// Records the server's answer to pushing [pushed]. A row is marked clean
  /// only if it still has the HLC that was pushed (an edit made while the
  /// request was in flight stays dirty for the next push).
  ///
  /// Rejections: `stale` (the server has a newer version, which the next
  /// pull brings) and `invalid` are marked clean so they don't retry
  /// forever. `clock_drift` stays dirty: this PC's clock is wrong, and the
  /// edit should go up once it's fixed. Returns the drift rejections.
  Future<List<Rejected>> recordPushResult(
    List<SyncChange> pushed,
    PushResponse response,
  ) async {
    final byId = {for (final c in pushed) c.row['id']: c};
    final drift = <Rejected>[];
    await _db.transaction(() async {
      for (final a in response.accepted) {
        final change = byId[a.id];
        if (change != null) await _markClean(change, serverSeq: a.serverSeq);
      }
      for (final r in response.rejected) {
        if (r.reason == 'clock_drift') {
          drift.add(r);
          continue;
        }
        final change = byId[r.id];
        if (change != null) await _markClean(change);
      }
    });
    return drift;
  }

  Future<void> _markClean(SyncChange change, {int? serverSeq}) async {
    final s = _specFor(change.table);
    if (s == null) return;
    // Plain SQL: drift's typed update() can't take a table chosen at runtime.
    await _db.customUpdate(
      'UPDATE ${s.table.actualTableName} '
      'SET dirty = 0, server_seq = COALESCE(?, server_seq) '
      'WHERE id = ? AND updated_at = ?',
      variables: [
        Variable<int>(serverSeq),
        Variable<String>(change.row['id']! as String),
        Variable<String>(change.row['updated_at']! as String),
      ],
      updates: {s.table},
    );
  }

  // --- Pull ------------------------------------------------------------------

  /// Applies pulled rows. A remote row replaces the local one if its HLC is
  /// newer (tombstones win ties), even over an unpushed local edit: that's
  /// record-level last-write-wins. Returns how many rows changed locally.
  /// Rows with a timestamp too far in the future are skipped.
  Future<int> applyRemote(List<SyncChange> changes) async {
    var applied = 0;
    await _db.transaction(() async {
      for (final change in changes) {
        final s = _specFor(change.table);
        if (s == null) continue;
        final SyncedRecord record;
        try {
          record = recordFromJson(change.table, change.row);
          _stamper.observe(record.meta.updatedAt);
        } on Object {
          continue;
        }
        final local = await (_db.select(
          s.table,
        )..where((_) => _text(s, 'id').equals(record.id))).getSingleOrNull();
        if (local != null) {
          final current = s.read(local).meta;
          if (!shouldApply(
            incoming: record.meta.updatedAt,
            incomingDeleted: record.meta.deleted,
            stored: current.updatedAt,
            storedDeleted: current.deleted,
          )) {
            // Ours is newer (an unpushed edit) or identical: keep it, but
            // remember the server's seq if it's our own row coming back.
            if (current.updatedAt == record.meta.updatedAt) {
              await _markClean(change, serverSeq: record.meta.serverSeq);
            }
            continue;
          }
        }
        await _db
            .into(s.table)
            .insertOnConflictUpdate(s.write(record, dirty: false));
        applied++;
      }
      await _stamper.persist();
    });
    return applied;
  }

  /// Before a device's first sync with a server that already has data:
  /// drops this device's untouched auto-created default list and its
  /// `default_list_id` setting, so the server's "Tasks" list and default
  /// are adopted instead of ending up with two "Tasks" lists.
  ///
  /// "Untouched" means never synced, still named "Tasks" with no group,
  /// emoji or colour, and no tasks ever (not even deleted ones). Those rows
  /// were never sent anywhere, so removing them outright is safe.
  Future<bool> dropPristineLocalDefault() => _db.transaction(() async {
    final setting = await (_db.select(
      _db.settings,
    )..where((s) => s.id.equals('default_list_id'))).getSingleOrNull();
    if (setting == null || setting.serverSeq != null) return false;
    final list = await (_db.select(
      _db.taskLists,
    )..where((l) => l.id.equals(setting.value))).getSingleOrNull();
    if (list == null ||
        list.serverSeq != null ||
        list.deleted ||
        list.name != 'Tasks' ||
        list.groupId != null ||
        list.emoji != null ||
        list.themeColor != null) {
      return false;
    }
    final used =
        await (_db.select(_db.tasks)
              ..where((t) => t.listId.equals(list.id))
              ..limit(1))
            .get();
    if (used.isNotEmpty) return false;
    await (_db.delete(_db.taskLists)..where((l) => l.id.equals(list.id))).go();
    await (_db.delete(
      _db.settings,
    )..where((s) => s.id.equals('default_list_id'))).go();
    return true;
  });

  /// Marks every row dirty and resets the pull cursor: used after switching
  /// servers or restoring the server from an older backup.
  Future<void> markAllForUpload() => _db.transaction(() async {
    for (final s in _specs) {
      await _db.customUpdate(
        'UPDATE ${s.table.actualTableName} SET dirty = 1',
        updates: {s.table},
      );
    }
    await setCursor(0);
  });
}
