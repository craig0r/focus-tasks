import 'package:core/src/local_date.dart';
import 'package:core/src/models/synced_record.dart';

enum SortMode { manual, due, importance, alpha, created }

enum PomodoroKind { work, shortBreak, longBreak }

/// Sentinel for `copyWith` parameters that may be set to null.
const Object _unset = Object();

T _or<T>(Object? value, T current) =>
    identical(value, _unset) ? current : value as T;

final class ListGroup extends SyncedRecord {
  const new(super.meta, {required this.name, required this.sortOrder});

  factory fromJson(Map<String, Object?> json) {
    final r = JsonReader(json);
    return ListGroup(
      SyncMeta.fromJson(json),
      name: r.string('name'),
      sortOrder: r.real('sort_order'),
    );
  }

  final String name;
  final double sortOrder;

  @override
  SyncTable get table => SyncTable.listGroups;

  ListGroup copyWith({SyncMeta? meta, String? name, double? sortOrder}) =>
      ListGroup(
        meta ?? this.meta,
        name: name ?? this.name,
        sortOrder: sortOrder ?? this.sortOrder,
      );

  @override
  Map<String, Object?> fieldsToJson() => {
    'name': name,
    'sort_order': sortOrder,
  };
}

final class TaskList extends SyncedRecord {
  const new(
    super.meta, {
    required this.name,
    required this.sortOrder,
    this.groupId,
    this.emoji,
    this.themeColor,
    this.showCompleted = false,
    this.sortMode = SortMode.manual,
  });

  factory fromJson(Map<String, Object?> json) {
    final r = JsonReader(json);
    return TaskList(
      SyncMeta.fromJson(json),
      groupId: r.stringOrNull('group_id'),
      name: r.string('name'),
      emoji: r.stringOrNull('emoji'),
      themeColor: r.stringOrNull('theme_color'),
      sortOrder: r.real('sort_order'),
      showCompleted: r.boolOr('show_completed', defaultValue: false),
      sortMode: r.enumValue('sort_mode', SortMode.values),
    );
  }

  final String? groupId;
  final String name;
  final String? emoji;

  /// `#RRGGBB`.
  final String? themeColor;
  final double sortOrder;
  final bool showCompleted;
  final SortMode sortMode;

  @override
  SyncTable get table => SyncTable.lists;

  TaskList copyWith({
    SyncMeta? meta,
    Object? groupId = _unset,
    String? name,
    Object? emoji = _unset,
    Object? themeColor = _unset,
    double? sortOrder,
    bool? showCompleted,
    SortMode? sortMode,
  }) => TaskList(
    meta ?? this.meta,
    groupId: _or(groupId, this.groupId),
    name: name ?? this.name,
    emoji: _or(emoji, this.emoji),
    themeColor: _or(themeColor, this.themeColor),
    sortOrder: sortOrder ?? this.sortOrder,
    showCompleted: showCompleted ?? this.showCompleted,
    sortMode: sortMode ?? this.sortMode,
  );

  @override
  Map<String, Object?> fieldsToJson() => {
    'group_id': groupId,
    'name': name,
    'emoji': emoji,
    'theme_color': themeColor,
    'sort_order': sortOrder,
    'show_completed': showCompleted,
    'sort_mode': sortMode.name,
  };
}

final class Task extends SyncedRecord {
  const new(
    super.meta, {
    required this.listId,
    required this.title,
    required this.sortOrder,
    this.notes = '',
    this.important = false,
    this.completedAt,
    this.dueDate,
    this.reminderAt,
    this.recurrence,
    this.myDayDate,
    this.source,
  });

  factory fromJson(Map<String, Object?> json) {
    final r = JsonReader(json);
    return Task(
      SyncMeta.fromJson(json),
      listId: r.string('list_id'),
      title: r.string('title'),
      notes: r.stringOrNull('notes') ?? '',
      important: r.boolOr('important', defaultValue: false),
      completedAt: r.utcOrNull('completed_at'),
      dueDate: r.dateOrNull('due_date'),
      reminderAt: r.utcOrNull('reminder_at'),
      recurrence: r.stringOrNull('recurrence'),
      myDayDate: r.dateOrNull('my_day_date'),
      sortOrder: r.real('sort_order'),
      source: r.stringOrNull('source'),
    );
  }

  final String listId;
  final String title;
  final String notes;
  final bool important;
  final DateTime? completedAt;
  final LocalDate? dueDate;
  final DateTime? reminderAt;

  /// RFC 5545 RRULE body, e.g. `FREQ=WEEKLY;BYDAY=MO`.
  final String? recurrence;
  final LocalDate? myDayDate;
  final double sortOrder;

  /// Import provenance, e.g. `mstodo:<graph-id>`.
  final String? source;

  bool get isCompleted => completedAt != null;

  /// In My Day: added to it today, due today, or left over from an earlier
  /// day ([isLateForMyDay]). Tasks due today or overdue join automatically.
  bool isInMyDay(LocalDate today) =>
      isAddedToMyDay(today) || isDueOn(today) || isLateForMyDay(today);

  /// Explicitly added to today's My Day (`my_day_date`).
  bool isAddedToMyDay(LocalDate today) => myDayDate == today;

  bool isDueOn(LocalDate date) => dueDate == date;

  /// Open and due before [today].
  bool isOverdue(LocalDate today) {
    final due = dueDate;
    return !isCompleted && due != null && due.isBefore(today);
  }

  /// Open and added to the My Day of an earlier day.
  bool isCarriedOver(LocalDate today) {
    final added = myDayDate;
    return !isCompleted && added != null && added.isBefore(today);
  }

  /// Left over from an earlier day: overdue, or carried over from an earlier
  /// My Day (unless it is due today). Shown in red at the top of My Day.
  bool isLateForMyDay(LocalDate today) =>
      isOverdue(today) || (isCarriedOver(today) && !isDueOn(today));

  @override
  SyncTable get table => SyncTable.tasks;

  Task copyWith({
    SyncMeta? meta,
    String? listId,
    String? title,
    String? notes,
    bool? important,
    Object? completedAt = _unset,
    Object? dueDate = _unset,
    Object? reminderAt = _unset,
    Object? recurrence = _unset,
    Object? myDayDate = _unset,
    double? sortOrder,
    Object? source = _unset,
  }) => Task(
    meta ?? this.meta,
    listId: listId ?? this.listId,
    title: title ?? this.title,
    notes: notes ?? this.notes,
    important: important ?? this.important,
    completedAt: _or(completedAt, this.completedAt),
    dueDate: _or(dueDate, this.dueDate),
    reminderAt: _or(reminderAt, this.reminderAt),
    recurrence: _or(recurrence, this.recurrence),
    myDayDate: _or(myDayDate, this.myDayDate),
    sortOrder: sortOrder ?? this.sortOrder,
    source: _or(source, this.source),
  );

  @override
  Map<String, Object?> fieldsToJson() => {
    'list_id': listId,
    'title': title,
    'notes': notes,
    'important': important,
    'completed_at': completedAt == null ? null : utcString(completedAt!),
    'due_date': dueDate?.toString(),
    'reminder_at': reminderAt == null ? null : utcString(reminderAt!),
    'recurrence': recurrence,
    'my_day_date': myDayDate?.toString(),
    'sort_order': sortOrder,
    'source': source,
  };
}

final class Step extends SyncedRecord {
  const new(
    super.meta, {
    required this.taskId,
    required this.title,
    required this.sortOrder,
    this.completed = false,
  });

  factory fromJson(Map<String, Object?> json) {
    final r = JsonReader(json);
    return Step(
      SyncMeta.fromJson(json),
      taskId: r.string('task_id'),
      title: r.string('title'),
      completed: r.boolOr('completed', defaultValue: false),
      sortOrder: r.real('sort_order'),
    );
  }

  final String taskId;
  final String title;
  final bool completed;
  final double sortOrder;

  @override
  SyncTable get table => SyncTable.steps;

  Step copyWith({
    SyncMeta? meta,
    String? taskId,
    String? title,
    bool? completed,
    double? sortOrder,
  }) => Step(
    meta ?? this.meta,
    taskId: taskId ?? this.taskId,
    title: title ?? this.title,
    completed: completed ?? this.completed,
    sortOrder: sortOrder ?? this.sortOrder,
  );

  @override
  Map<String, Object?> fieldsToJson() => {
    'task_id': taskId,
    'title': title,
    'completed': completed,
    'sort_order': sortOrder,
  };
}

/// Schema only for now; implemented in Milestone 7+.
final class Attachment extends SyncedRecord {
  const new(
    super.meta, {
    required this.taskId,
    required this.filename,
    required this.mime,
    required this.size,
    required this.sha256,
  });

  factory fromJson(Map<String, Object?> json) {
    final r = JsonReader(json);
    return Attachment(
      SyncMeta.fromJson(json),
      taskId: r.string('task_id'),
      filename: r.string('filename'),
      mime: r.string('mime'),
      size: r.integer('size'),
      sha256: r.string('sha256'),
    );
  }

  final String taskId;
  final String filename;
  final String mime;
  final int size;
  final String sha256;

  @override
  SyncTable get table => SyncTable.attachments;

  @override
  Map<String, Object?> fieldsToJson() => {
    'task_id': taskId,
    'filename': filename,
    'mime': mime,
    'size': size,
    'sha256': sha256,
  };
}

final class PomodoroSession extends SyncedRecord {
  const new(
    super.meta, {
    required this.kind,
    required this.startedAt,
    required this.plannedSeconds,
    this.taskId,
    this.endedAt,
    this.completed = false,
  });

  factory fromJson(Map<String, Object?> json) {
    final r = JsonReader(json);
    return PomodoroSession(
      SyncMeta.fromJson(json),
      taskId: r.stringOrNull('task_id'),
      kind: r.enumValue('kind', PomodoroKind.values),
      startedAt: r.utc('started_at'),
      endedAt: r.utcOrNull('ended_at'),
      plannedSeconds: r.integer('planned_seconds'),
      completed: r.boolOr('completed', defaultValue: false),
    );
  }

  final String? taskId;
  final PomodoroKind kind;
  final DateTime startedAt;
  final DateTime? endedAt;
  final int plannedSeconds;
  final bool completed;

  /// When the session is due to finish (timestamp-based, survives sleep).
  DateTime get plannedEnd => startedAt.add(Duration(seconds: plannedSeconds));

  PomodoroSession copyWith({
    SyncMeta? meta,
    Object? taskId = _unset,
    Object? endedAt = _unset,
    bool? completed,
  }) => PomodoroSession(
    meta ?? this.meta,
    taskId: _or(taskId, this.taskId),
    kind: kind,
    startedAt: startedAt,
    plannedSeconds: plannedSeconds,
    endedAt: _or(endedAt, this.endedAt),
    completed: completed ?? this.completed,
  );

  @override
  SyncTable get table => SyncTable.pomodoroSessions;

  @override
  Map<String, Object?> fieldsToJson() => {
    'task_id': taskId,
    'kind': kind.name,
    'started_at': utcString(startedAt),
    'ended_at': endedAt == null ? null : utcString(endedAt!),
    'planned_seconds': plannedSeconds,
    'completed': completed,
  };
}

/// A synced key/value setting. The row id *is* the key, so the same setting
/// edited on two devices resolves as one row under last-write-wins.
final class Setting extends SyncedRecord {
  const new(super.meta, {required this.value});

  factory fromJson(Map<String, Object?> json) {
    final r = JsonReader(json);
    return Setting(SyncMeta.fromJson(json), value: r.string('value'));
  }

  String get key => id;
  final String value;

  @override
  SyncTable get table => SyncTable.settings;

  Setting copyWith({SyncMeta? meta, String? value}) =>
      Setting(meta ?? this.meta, value: value ?? this.value);

  @override
  Map<String, Object?> fieldsToJson() => {'value': value};
}

/// Decode a row of [table] from sync JSON.
SyncedRecord recordFromJson(SyncTable table, Map<String, Object?> json) =>
    switch (table) {
      SyncTable.listGroups => ListGroup.fromJson(json),
      SyncTable.lists => TaskList.fromJson(json),
      SyncTable.tasks => Task.fromJson(json),
      SyncTable.steps => Step.fromJson(json),
      SyncTable.attachments => Attachment.fromJson(json),
      SyncTable.pomodoroSessions => PomodoroSession.fromJson(json),
      SyncTable.settings => Setting.fromJson(json),
    };
