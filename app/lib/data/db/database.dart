import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';

/// Sync columns shared by every synced table (CLAUDE.md §3). Timestamps are
/// stored as text: `created_at` UTC ISO-8601, `updated_at` an HLC string.
mixin SyncColumns on Table {
  TextColumn get id => text()();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  IntColumn get serverSeq => integer().nullable()();

  /// Client-only: 1 = needs push.
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('ListGroupRow')
class ListGroups extends Table with SyncColumns {
  TextColumn get name => text()();
  RealColumn get sortOrder => real()();
}

@DataClassName('TaskListRow')
class TaskLists extends Table with SyncColumns {
  @override
  String get tableName => 'lists';

  TextColumn get groupId => text().nullable()();
  TextColumn get name => text()();
  TextColumn get emoji => text().nullable()();
  TextColumn get themeColor => text().nullable()();
  RealColumn get sortOrder => real()();
  BoolColumn get showCompleted =>
      boolean().withDefault(const Constant(false))();
  TextColumn get sortMode => text().withDefault(const Constant('manual'))();
}

@DataClassName('TaskRow')
@TableIndex(name: 'tasks_list_id', columns: {#listId})
@TableIndex(name: 'tasks_due_date', columns: {#dueDate})
@TableIndex(name: 'tasks_my_day_date', columns: {#myDayDate})
class Tasks extends Table with SyncColumns {
  TextColumn get listId => text()();
  TextColumn get title => text()();
  TextColumn get notes => text().withDefault(const Constant(''))();
  BoolColumn get important => boolean().withDefault(const Constant(false))();
  TextColumn get completedAt => text().nullable()();
  TextColumn get dueDate => text().nullable()();
  TextColumn get reminderAt => text().nullable()();
  TextColumn get recurrence => text().nullable()();
  TextColumn get myDayDate => text().nullable()();
  RealColumn get sortOrder => real()();
  TextColumn get source => text().nullable()();
}

@DataClassName('StepRow')
@TableIndex(name: 'steps_task_id', columns: {#taskId})
class Steps extends Table with SyncColumns {
  TextColumn get taskId => text()();
  TextColumn get title => text()();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();
  RealColumn get sortOrder => real()();
}

/// Schema only; implemented in Milestone 7+.
@DataClassName('AttachmentRow')
class Attachments extends Table with SyncColumns {
  TextColumn get taskId => text()();
  TextColumn get filename => text()();
  TextColumn get mime => text()();
  IntColumn get size => integer()();
  TextColumn get sha256 => text()();
}

/// Schema only; implemented in Milestone 6.
@DataClassName('PomodoroSessionRow')
class PomodoroSessions extends Table with SyncColumns {
  TextColumn get taskId => text().nullable()();
  TextColumn get kind => text()();
  TextColumn get startedAt => text()();
  TextColumn get endedAt => text().nullable()();
  IntColumn get plannedSeconds => integer()();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();
}

/// Synced key/value settings; the row id is the key.
@DataClassName('SettingRow')
class Settings extends Table with SyncColumns {
  TextColumn get value => text()();
}

/// Device-local, never synced (node id, HLC state, window geometry).
@DataClassName('LocalSettingRow')
class LocalSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

@DriftDatabase(
  tables: [
    ListGroups,
    TaskLists,
    Tasks,
    Steps,
    Attachments,
    PomodoroSessions,
    Settings,
    LocalSettings,
  ],
)
class AppDatabase extends _$AppDatabase {
  new(super.e);

  /// The on-disk database in the app-support folder (%APPDATA% on Windows,
  /// deliberately not Documents, which is often OneDrive-synced).
  factory open() => AppDatabase(
    driftDatabase(
      name: 'focus_tasks',
      native: const DriftNativeOptions(
        databaseDirectory: getApplicationSupportDirectory,
        // A notification button handled while the app is open (Android
        // runs it in a second isolate) writes through the same connection,
        // so the open UI sees the change.
        shareAcrossIsolates: true,
      ),
    ),
  );

  @override
  int get schemaVersion => 1;
}
