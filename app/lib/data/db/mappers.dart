import 'package:core/core.dart';
import 'package:drift/drift.dart';
import 'package:focus_tasks/data/db/database.dart';

// Conversions between drift rows and `core` models. Repositories hand core
// models to the rest of the app; drift types stay inside lib/data.

SyncMeta _meta(
  String id,
  String createdAt,
  String updatedAt,
  bool deleted,
  int? serverSeq,
) => SyncMeta(
  id: id,
  createdAt: DateTime.parse(createdAt).toUtc(),
  updatedAt: Hlc.parse(updatedAt),
  deleted: deleted,
  serverSeq: serverSeq,
);

String? _utc(DateTime? t) => t == null ? null : utcString(t);
DateTime? _parseUtc(String? s) => s == null ? null : DateTime.parse(s).toUtc();
LocalDate? _date(String? s) => s == null ? null : LocalDate.parse(s);

ListGroup groupFromRow(ListGroupRow r) => ListGroup(
  _meta(r.id, r.createdAt, r.updatedAt, r.deleted, r.serverSeq),
  name: r.name,
  sortOrder: r.sortOrder,
);

ListGroupsCompanion groupToRow(ListGroup g, {bool dirty = true}) =>
    ListGroupsCompanion(
      id: Value(g.id),
      createdAt: Value(utcString(g.meta.createdAt)),
      updatedAt: Value(g.meta.updatedAt.toString()),
      deleted: Value(g.meta.deleted),
      serverSeq: Value(g.meta.serverSeq),
      dirty: Value(dirty),
      name: Value(g.name),
      sortOrder: Value(g.sortOrder),
    );

TaskList listFromRow(TaskListRow r) => TaskList(
  _meta(r.id, r.createdAt, r.updatedAt, r.deleted, r.serverSeq),
  groupId: r.groupId,
  name: r.name,
  emoji: r.emoji,
  themeColor: r.themeColor,
  sortOrder: r.sortOrder,
  showCompleted: r.showCompleted,
  sortMode: SortMode.values.asNameMap()[r.sortMode] ?? SortMode.manual,
);

TaskListsCompanion listToRow(TaskList l, {bool dirty = true}) =>
    TaskListsCompanion(
      id: Value(l.id),
      createdAt: Value(utcString(l.meta.createdAt)),
      updatedAt: Value(l.meta.updatedAt.toString()),
      deleted: Value(l.meta.deleted),
      serverSeq: Value(l.meta.serverSeq),
      dirty: Value(dirty),
      groupId: Value(l.groupId),
      name: Value(l.name),
      emoji: Value(l.emoji),
      themeColor: Value(l.themeColor),
      sortOrder: Value(l.sortOrder),
      showCompleted: Value(l.showCompleted),
      sortMode: Value(l.sortMode.name),
    );

Task taskFromRow(TaskRow r) => Task(
  _meta(r.id, r.createdAt, r.updatedAt, r.deleted, r.serverSeq),
  listId: r.listId,
  title: r.title,
  notes: r.notes,
  important: r.important,
  completedAt: _parseUtc(r.completedAt),
  dueDate: _date(r.dueDate),
  reminderAt: _parseUtc(r.reminderAt),
  recurrence: r.recurrence,
  myDayDate: _date(r.myDayDate),
  sortOrder: r.sortOrder,
  source: r.source,
);

TasksCompanion taskToRow(Task t, {bool dirty = true}) => TasksCompanion(
  id: Value(t.id),
  createdAt: Value(utcString(t.meta.createdAt)),
  updatedAt: Value(t.meta.updatedAt.toString()),
  deleted: Value(t.meta.deleted),
  serverSeq: Value(t.meta.serverSeq),
  dirty: Value(dirty),
  listId: Value(t.listId),
  title: Value(t.title),
  notes: Value(t.notes),
  important: Value(t.important),
  completedAt: Value(_utc(t.completedAt)),
  dueDate: Value(t.dueDate?.toString()),
  reminderAt: Value(_utc(t.reminderAt)),
  recurrence: Value(t.recurrence),
  myDayDate: Value(t.myDayDate?.toString()),
  sortOrder: Value(t.sortOrder),
  source: Value(t.source),
);

Step stepFromRow(StepRow r) => Step(
  _meta(r.id, r.createdAt, r.updatedAt, r.deleted, r.serverSeq),
  taskId: r.taskId,
  title: r.title,
  completed: r.completed,
  sortOrder: r.sortOrder,
);

StepsCompanion stepToRow(Step s, {bool dirty = true}) => StepsCompanion(
  id: Value(s.id),
  createdAt: Value(utcString(s.meta.createdAt)),
  updatedAt: Value(s.meta.updatedAt.toString()),
  deleted: Value(s.meta.deleted),
  serverSeq: Value(s.meta.serverSeq),
  dirty: Value(dirty),
  taskId: Value(s.taskId),
  title: Value(s.title),
  completed: Value(s.completed),
  sortOrder: Value(s.sortOrder),
);

Setting settingFromRow(SettingRow r) => Setting(
  _meta(r.id, r.createdAt, r.updatedAt, r.deleted, r.serverSeq),
  value: r.value,
);

SettingsCompanion settingToRow(Setting s, {bool dirty = true}) =>
    SettingsCompanion(
      id: Value(s.id),
      createdAt: Value(utcString(s.meta.createdAt)),
      updatedAt: Value(s.meta.updatedAt.toString()),
      deleted: Value(s.meta.deleted),
      serverSeq: Value(s.meta.serverSeq),
      dirty: Value(dirty),
      value: Value(s.value),
    );

PomodoroSession pomodoroFromRow(PomodoroSessionRow r) => PomodoroSession(
  _meta(r.id, r.createdAt, r.updatedAt, r.deleted, r.serverSeq),
  taskId: r.taskId,
  kind: PomodoroKind.values.asNameMap()[r.kind] ?? PomodoroKind.work,
  startedAt: DateTime.parse(r.startedAt).toUtc(),
  endedAt: _parseUtc(r.endedAt),
  plannedSeconds: r.plannedSeconds,
  completed: r.completed,
);

PomodoroSessionsCompanion pomodoroToRow(
  PomodoroSession s, {
  bool dirty = true,
}) => PomodoroSessionsCompanion(
  id: Value(s.id),
  createdAt: Value(utcString(s.meta.createdAt)),
  updatedAt: Value(s.meta.updatedAt.toString()),
  deleted: Value(s.meta.deleted),
  serverSeq: Value(s.meta.serverSeq),
  dirty: Value(dirty),
  taskId: Value(s.taskId),
  kind: Value(s.kind.name),
  startedAt: Value(utcString(s.startedAt)),
  endedAt: Value(_utc(s.endedAt)),
  plannedSeconds: Value(s.plannedSeconds),
  completed: Value(s.completed),
);
