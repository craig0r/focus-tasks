import 'package:core/src/local_date.dart';
import 'package:core/src/models/models.dart';

/// Built-in views (CLAUDE.md §6).
enum SmartList { myDay, important, planned, all, completed }

/// Whether [task] belongs in [list] on [today]. Deleted tasks never do.
///
/// My Day holds tasks added to it today, tasks due today, and open tasks
/// left over from earlier days (overdue or carried over).
/// My Day and All include completed tasks (shown in a collapsible Completed
/// section); Important and Planned show only open tasks; Completed only
/// completed ones.
bool inSmartList(SmartList list, Task task, LocalDate today) {
  if (task.meta.deleted) return false;
  return switch (list) {
    SmartList.myDay => task.isInMyDay(today),
    SmartList.important => task.important && !task.isCompleted,
    SmartList.planned => task.dueDate != null && !task.isCompleted,
    SmartList.all => true,
    SmartList.completed => task.isCompleted,
  };
}

/// Planned is grouped by when tasks are due.
enum PlannedBucket { overdue, today, tomorrow, thisWeek, later }

/// [weekStart] is an ISO weekday. "This week" runs to the day before the
/// next week starts.
PlannedBucket plannedBucket(LocalDate due, LocalDate today, int weekStart) {
  if (due.isBefore(today)) return PlannedBucket.overdue;
  if (due == today) return PlannedBucket.today;
  if (due == today.addDays(1)) return PlannedBucket.tomorrow;
  final startOfWeek = today.addDays(-((today.weekday - weekStart) % 7));
  final endOfWeek = startOfWeek.addDays(6);
  return due.isAfter(endOfWeek) ? PlannedBucket.later : PlannedBucket.thisWeek;
}

/// Planned tasks grouped into non-empty buckets, in bucket order, each sorted
/// by due date then manual order.
List<(PlannedBucket, List<Task>)> groupPlanned(
  Iterable<Task> tasks,
  LocalDate today,
  int weekStart,
) {
  final groups = <PlannedBucket, List<Task>>{};
  for (final t in sortTasks(
    tasks.where((t) => t.dueDate != null),
    SortMode.due,
  )) {
    groups
        .putIfAbsent(plannedBucket(t.dueDate!, today, weekStart), () => [])
        .add(t);
  }
  return [
    for (final b in PlannedBucket.values)
      if (groups[b] case final list?) (b, list),
  ];
}

/// Sorts tasks for display. Ties always fall back to manual order, so the
/// result is stable and deterministic.
List<Task> sortTasks(Iterable<Task> tasks, SortMode mode) {
  int manual(Task a, Task b) {
    final byOrder = a.sortOrder.compareTo(b.sortOrder);
    return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
  }

  final compare = switch (mode) {
    SortMode.manual => manual,
    SortMode.due => (Task a, Task b) {
      final (da, db) = (a.dueDate, b.dueDate);
      if (da == null && db == null) return manual(a, b);
      if (da == null) return 1;
      if (db == null) return -1;
      final c = da.compareTo(db);
      return c != 0 ? c : manual(a, b);
    },
    SortMode.importance => (
      Task a,
      Task b,
    ) => a.important == b.important ? manual(a, b) : (a.important ? -1 : 1),
    SortMode.alpha => (Task a, Task b) {
      final c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return c != 0 ? c : manual(a, b);
    },
    SortMode.created => (Task a, Task b) {
      final c = b.meta.createdAt.compareTo(a.meta.createdAt);
      return c != 0 ? c : manual(a, b);
    },
  };
  return tasks.toList()..sort(compare);
}

/// Case-insensitive search across title, notes and step titles. Every
/// whitespace-separated term must appear somewhere.
bool matchesSearch(Task task, Iterable<Step> steps, String query) {
  final terms = query
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty);
  if (terms.isEmpty) return false;
  final haystack = [
    task.title,
    task.notes,
    for (final s in steps)
      if (!s.meta.deleted) s.title,
  ].join('\n').toLowerCase();
  return terms.every(haystack.contains);
}

enum SuggestionGroup { dueSoon, recentlyAdded }

/// My Day suggestions: open tasks not already in today's My Day (tasks due
/// today or overdue are in it automatically, so they are never suggested).
/// Each task appears once, in the first group that fits. "Due soon" is the next
/// [soonDays] days; "recently added" is created within [recentWindow] of
/// [now] with no due date.
List<(SuggestionGroup, List<Task>)> myDaySuggestions(
  Iterable<Task> tasks, {
  required LocalDate today,
  required DateTime now,
  int soonDays = 7,
  Duration recentWindow = const Duration(days: 2),
}) {
  final groups = <SuggestionGroup, List<Task>>{};
  for (final t in tasks) {
    if (t.meta.deleted || t.isCompleted || t.isInMyDay(today)) continue;
    final due = t.dueDate;
    final group = switch (due) {
      final d? when !d.isAfter(today.addDays(soonDays)) =>
        SuggestionGroup.dueSoon,
      null when now.difference(t.meta.createdAt) <= recentWindow =>
        SuggestionGroup.recentlyAdded,
      _ => null,
    };
    if (group != null) groups.putIfAbsent(group, () => []).add(t);
  }
  return [
    for (final g in SuggestionGroup.values)
      if (groups[g] case final list?)
        (
          g,
          g == SuggestionGroup.recentlyAdded
              ? sortTasks(list, SortMode.created)
              : sortTasks(list, SortMode.due),
        ),
  ];
}

/// A sort key strictly between [before] and [after] (either may be null for
/// the start/end of the list). Fractional indexing: reordering touches one
/// row. Doubles give ~50 halvings between neighbours before precision runs
/// out; [needsRebalance] detects that so callers can renumber.
double orderBetween(double? before, double? after) {
  if (before == null && after == null) return 1;
  if (before == null) return after! - 1;
  if (after == null) return before + 1;
  return before + (after - before) / 2;
}

bool needsRebalance(double before, double after) =>
    (after - before).abs() < 1e-9;
