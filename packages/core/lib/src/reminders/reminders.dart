import 'package:core/src/models/models.dart';

/// A reminder that should be shown now.
typedef DueReminder = ({Task task, bool missed});

/// Reminders to show at [now].
///
/// [fired] maps task id to the `reminderAt` it last fired for, so a changed
/// or snoozed reminder fires again. Reminders that came due more than
/// [missedWindow] ago (the app was closed or asleep) are reported with
/// `missed: true`; anything older than [maxLate] is skipped entirely and
/// should just be recorded as handled.
List<DueReminder> dueReminders(
  Iterable<Task> tasks, {
  required DateTime now,
  required Map<String, DateTime> fired,
  Duration missedWindow = const Duration(minutes: 2),
  Duration maxLate = const Duration(hours: 24),
}) {
  final result = <DueReminder>[];
  for (final t in tasks) {
    final at = t.reminderAt;
    if (at == null || t.meta.deleted || t.isCompleted) continue;
    if (at.isAfter(now) || fired[t.id] == at) continue;
    final late = now.difference(at);
    if (late > maxLate) continue;
    result.add((task: t, missed: late > missedWindow));
  }
  result.sort((a, b) => a.task.reminderAt!.compareTo(b.task.reminderAt!));
  return result;
}

/// Reminders too old to show that should be marked handled without
/// notifying.
Iterable<Task> staleReminders(
  Iterable<Task> tasks, {
  required DateTime now,
  required Map<String, DateTime> fired,
  Duration maxLate = const Duration(hours: 24),
}) => tasks.where((t) {
  final at = t.reminderAt;
  return at != null &&
      !t.meta.deleted &&
      !t.isCompleted &&
      fired[t.id] != at &&
      now.difference(at) > maxLate;
});

/// The next reminder strictly after [now] that has not fired, if any.
DateTime? nextReminderAfter(
  Iterable<Task> tasks, {
  required DateTime now,
  required Map<String, DateTime> fired,
}) {
  DateTime? next;
  for (final t in tasks) {
    final at = t.reminderAt;
    if (at == null || t.meta.deleted || t.isCompleted || fired[t.id] == at) {
      continue;
    }
    if (at.isAfter(now) && (next == null || at.isBefore(next))) next = at;
  }
  return next;
}

/// Snooze options offered on a reminder.
const snoozeDurations = <Duration>[Duration(minutes: 10), Duration(hours: 1)];
