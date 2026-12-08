import 'package:core/core.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:focus_tasks/providers/core_providers.dart';

/// What the middle pane shows.
@immutable
sealed class Selection {
  const new();
}

@immutable
final class SmartSelection extends Selection {
  const new(this.list);
  final SmartList list;

  @override
  bool operator ==(Object other) =>
      other is SmartSelection && other.list == list;
  @override
  int get hashCode => list.hashCode;
}

@immutable
final class ListSelection extends Selection {
  const new(this.listId);
  final String listId;

  @override
  bool operator ==(Object other) =>
      other is ListSelection && other.listId == listId;
  @override
  int get hashCode => listId.hashCode;
}

@immutable
final class SearchSelection extends Selection {
  const new(this.query, this.previous);
  final String query;

  /// Where to return when the search is cleared.
  final Selection previous;

  @override
  bool operator ==(Object other) =>
      other is SearchSelection &&
      other.query == query &&
      other.previous == previous;
  @override
  int get hashCode => Object.hash(query, previous);
}

class SelectionNotifier extends Notifier<Selection> {
  @override
  Selection build() => const SmartSelection(SmartList.myDay);

  // Reads better than a setter at call sites (`notifier.select(x)`).
  // ignore: use_setters_to_change_properties
  void select(Selection selection) => state = selection;

  void search(String query) {
    final current = state;
    final previous = current is SearchSelection ? current.previous : current;
    state = query.trim().isEmpty ? previous : SearchSelection(query, previous);
  }
}

final selectionProvider = NotifierProvider<SelectionNotifier, Selection>(
  SelectionNotifier.new,
);

class SelectedTaskNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  // A setter would read oddly at call sites (`notifier.taskId = x`).
  // ignore: use_setters_to_change_properties
  void select(String? taskId) => state = taskId;
}

final selectedTaskIdProvider = NotifierProvider<SelectedTaskNotifier, String?>(
  SelectedTaskNotifier.new,
);

final selectedTaskProvider = Provider<Task?>((ref) {
  final id = ref.watch(selectedTaskIdProvider);
  if (id == null) return null;
  final tasks = ref.watch(tasksProvider).value ?? const <Task>[];
  for (final t in tasks) {
    if (t.id == id) return t;
  }
  return null;
});

final class TaskSection {
  const new(this.title, this.tasks, {this.warning = false});

  /// Null for the main, untitled section.
  final String? title;
  final List<Task> tasks;

  /// Shown in the error colour (My Day's overdue section).
  final bool warning;
}

/// Everything the task-list pane renders, derived from the selection.
final class TaskViewData {
  const new({
    required this.title,
    required this.sections,
    required this.completed,
    required this.showCompleted,
    this.smart,
    this.list,
    this.sortMode,
    this.canReorder = false,
    this.quickAdd = true,
    this.quickAddListId,
    this.quickAddMyDay,
    this.quickAddDue,
    this.quickAddImportant = false,
    this.showListNames = true,
  });

  final String title;
  final SmartList? smart;
  final TaskList? list;

  /// Null when sorting is not offered (search, Planned, Completed).
  final SortMode? sortMode;
  final bool canReorder;
  final List<TaskSection> sections;

  /// Completed tasks shown in a collapsible section (empty when hidden).
  final List<Task> completed;
  final bool showCompleted;

  final bool quickAdd;
  final String? quickAddListId;
  final LocalDate? quickAddMyDay;
  final LocalDate? quickAddDue;
  final bool quickAddImportant;
  final bool showListNames;

  int get activeCount => sections.fold(0, (n, s) => n + s.tasks.length);
}

const Map<SmartList, String> smartListTitles = {
  SmartList.myDay: 'My Day',
  SmartList.important: 'Important',
  SmartList.planned: 'Planned',
  SmartList.all: 'All',
  SmartList.completed: 'Completed',
};

const Map<PlannedBucket, String> plannedBucketTitles = {
  PlannedBucket.overdue: 'Earlier',
  PlannedBucket.today: 'Today',
  PlannedBucket.tomorrow: 'Tomorrow',
  PlannedBucket.thisWeek: 'Later this week',
  PlannedBucket.later: 'Later',
};

List<Task> _completedNewestFirst(Iterable<Task> tasks) =>
    tasks.toList()..sort((a, b) => b.completedAt!.compareTo(a.completedAt!));

/// The main pane's view (follows [selectionProvider]).
final taskViewProvider = Provider<TaskViewData>(
  (ref) => ref.watch(taskViewForProvider(ref.watch(selectionProvider))),
);

/// The view for any [Selection]; compact mode shows its own list.
final ProviderFamily<TaskViewData, Selection> taskViewForProvider =
    Provider.family<TaskViewData, Selection>((ref, selection) {
      final tasks = ref.watch(tasksProvider).value ?? const <Task>[];
      final today = ref.watch(todayValueProvider);
      final weekStart = ref.watch(weekStartProvider);
      final lists = ref.watch(listsByIdProvider);

      ({List<Task> active, List<Task> done}) split(Iterable<Task> ts) => (
        active: [
          for (final t in ts)
            if (!t.isCompleted) t,
        ],
        done: _completedNewestFirst(ts.where((t) => t.isCompleted)),
      );

      switch (selection) {
        case SearchSelection(:final query):
          final steps = ref.watch(stepsByTaskProvider).value ?? const {};
          final hits = tasks.where(
            (t) => matchesSearch(t, steps[t.id] ?? const [], query),
          );
          final parts = split(hits);
          return TaskViewData(
            title: 'Searching for "$query"',
            sections: [
              TaskSection(null, sortTasks(parts.active, SortMode.due)),
            ],
            completed: parts.done,
            showCompleted: true,
            quickAdd: false,
          );

        case ListSelection(:final listId):
          final list = lists[listId];
          final parts = split(tasks.where((t) => t.listId == listId));
          final mode = list?.sortMode ?? SortMode.manual;
          return TaskViewData(
            title: list?.name ?? '',
            list: list,
            sortMode: mode,
            canReorder: mode == SortMode.manual,
            sections: [TaskSection(null, sortTasks(parts.active, mode))],
            completed: (list?.showCompleted ?? false) ? parts.done : const [],
            showCompleted: list?.showCompleted ?? false,
            quickAddListId: listId,
            showListNames: false,
          );

        case SmartSelection(list: final smart):
          final members = tasks.where((t) => inSmartList(smart, t, today));
          final title = smartListTitles[smart]!;
          switch (smart) {
            case SmartList.planned:
              return TaskViewData(
                title: title,
                smart: smart,
                sections: [
                  for (final (bucket, ts) in groupPlanned(
                    members,
                    today,
                    weekStart,
                  ))
                    TaskSection(plannedBucketTitles[bucket], ts),
                ],
                completed: const [],
                showCompleted: false,
                quickAddDue: today,
              );
            case SmartList.completed:
              return TaskViewData(
                title: title,
                smart: smart,
                sections: [TaskSection(null, _completedNewestFirst(members))],
                completed: const [],
                showCompleted: false,
                quickAdd: false,
              );
            case SmartList.myDay || SmartList.important || SmartList.all:
              final mode = ref.watch(smartSortModeProvider(smart));
              final show = ref.watch(smartShowCompletedProvider(smart));
              final parts = split(members);
              // My Day: tasks left over from earlier days come first, under
              // a red "Overdue" heading, oldest due first.
              final late = smart == SmartList.myDay
                  ? [
                      for (final t in parts.active)
                        if (t.isLateForMyDay(today)) t,
                    ]
                  : const <Task>[];
              final rest = [
                for (final t in parts.active)
                  if (!late.contains(t)) t,
              ];
              return TaskViewData(
                title: title,
                smart: smart,
                sortMode: mode,
                sections: [
                  if (late.isNotEmpty)
                    TaskSection(
                      'Overdue',
                      sortTasks(late, SortMode.due),
                      warning: true,
                    ),
                  TaskSection(null, sortTasks(rest, mode)),
                ],
                completed: show ? parts.done : const [],
                showCompleted: show,
                quickAddMyDay: smart == SmartList.myDay ? today : null,
                quickAddImportant: smart == SmartList.important,
              );
          }
      }
    });

/// Open-task counts for the sidebar.
final smartCountsProvider = Provider<Map<SmartList, int>>((ref) {
  final tasks = ref.watch(tasksProvider).value ?? const <Task>[];
  final today = ref.watch(todayValueProvider);
  return {
    for (final s in SmartList.values)
      if (s != SmartList.completed)
        s: tasks
            .where((t) => !t.isCompleted && inSmartList(s, t, today))
            .length,
  };
});

final listCountsProvider = Provider<Map<String, int>>((ref) {
  final counts = <String, int>{};
  for (final t in ref.watch(tasksProvider).value ?? const <Task>[]) {
    if (!t.isCompleted) counts[t.listId] = (counts[t.listId] ?? 0) + 1;
  }
  return counts;
});

final suggestionsProvider = Provider<List<(SuggestionGroup, List<Task>)>>((
  ref,
) {
  final tasks = ref.watch(tasksProvider).value ?? const <Task>[];
  return myDaySuggestions(
    tasks,
    today: ref.watch(todayValueProvider),
    now: ref.watch(clockProvider).nowUtc(),
  );
});
