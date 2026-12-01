import 'package:core/src/clock.dart';
import 'package:core/src/local_date.dart';
import 'package:core/src/models/models.dart';
import 'package:core/src/models/synced_record.dart';
import 'package:core/src/recurrence/rrule.dart';

/// Dates for the instance that follows a completed recurring task.
typedef NextInstance = ({LocalDate dueDate, DateTime? reminderAt});

/// When completing [task] should create another instance, its due date and
/// reminder; otherwise null (no or unparseable recurrence).
///
/// Matches To Do: the next due date is the next occurrence after the
/// completed instance's due date (or after today if it had none), even if
/// that is still in the past. A reminder keeps its local wall time and moves
/// by the same number of days as the due date.
NextInstance? nextInstance(Task task, Clock clock) {
  final raw = task.recurrence;
  if (raw == null) return null;
  final Rrule rule;
  try {
    rule = Rrule.parse(raw);
  } on FormatException {
    return null;
  }

  final reminderLocal = task.reminderAt == null
      ? null
      : clock.localTime(task.reminderAt!);
  final base =
      task.dueDate ??
      (reminderLocal == null
          ? clock.today()
          : LocalDate.fromDateTime(reminderLocal));
  final due = rule.nextAfter(base);

  DateTime? reminder;
  if (reminderLocal != null) {
    final reminderDate = LocalDate.fromDateTime(reminderLocal);
    reminder = clock.atLocal(
      reminderDate.addDays(base.daysUntil(due)),
      reminderLocal.hour,
      reminderLocal.minute,
    );
  }
  return (dueDate: due, reminderAt: reminder);
}

/// Copies of [steps] for the next instance: same titles and order, all
/// incomplete. [newStep] supplies fresh metadata for each copy.
List<Step> stepsForNextInstance(
  Iterable<Step> steps,
  String nextTaskId,
  SyncMeta Function() newStep,
) => [
  for (final s in steps)
    if (!s.meta.deleted)
      Step(
        newStep(),
        taskId: nextTaskId,
        title: s.title,
        sortOrder: s.sortOrder,
      ),
];
