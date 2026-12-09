import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/task_actions.dart';
import 'package:focus_tasks/providers/view_providers.dart';
import 'package:focus_tasks/ui/about_dialog.dart';
import 'package:focus_tasks/ui/format.dart';
import 'package:focus_tasks/ui/layout.dart';
import 'package:focus_tasks/ui/list_style.dart';
import 'package:focus_tasks/ui/pomodoro_bar.dart';
import 'package:focus_tasks/ui/quick_add_field.dart';
import 'package:focus_tasks/ui/task_tile.dart';
import 'package:material_ui/material_ui.dart';

const Map<SortMode, String> _sortLabels = {
  SortMode.manual: 'Custom order',
  SortMode.due: 'Due date',
  SortMode.importance: 'Importance',
  SortMode.alpha: 'Alphabetically',
  SortMode.created: 'Creation date',
};

class TaskListPane extends ConsumerStatefulWidget {
  const new({required this.quickAddFocus, super.key});

  final FocusNode quickAddFocus;

  @override
  ConsumerState<TaskListPane> createState() => _TaskListPaneState();
}

class _TaskListPaneState extends ConsumerState<TaskListPane> {
  bool _completedExpanded = true;
  bool _suggestionsOpen = false;

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(taskViewProvider);
    final today = ref.watch(todayValueProvider);
    final actions = ref.read(taskActionsProvider);
    final scheme = Theme.of(context).colorScheme;
    final accent = listAccent(view.list, scheme);
    final isMyDay = view.smart == SmartList.myDay;

    final slivers = <Widget>[];
    for (final section in view.sections) {
      if (section.title != null) {
        slivers.add(
          _sectionHeader(
            context,
            '${section.title}  ${section.tasks.length}',
            warning: section.warning,
          ),
        );
      }
      if (view.canReorder && section.title == null) {
        slivers.add(
          SliverReorderableList(
            itemCount: section.tasks.length,
            onReorderItem: (from, to) =>
                unawaited(actions.reorder(section.tasks, from, to)),
            itemBuilder: (context, i) => TaskTile(
              key: ValueKey(section.tasks[i].id),
              task: section.tasks[i],
              showListName: view.showListNames,
              dragHandleIndex: i,
            ),
          ),
        );
      } else {
        slivers.add(
          SliverList.builder(
            itemCount: section.tasks.length,
            itemBuilder: (context, i) => TaskTile(
              key: ValueKey(section.tasks[i].id),
              task: section.tasks[i],
              showListName: view.showListNames,
            ),
          ),
        );
      }
    }
    if (view.completed.isNotEmpty) {
      slivers
        ..add(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () =>
                      setState(() => _completedExpanded = !_completedExpanded),
                  icon: Icon(
                    _completedExpanded
                        ? Icons.expand_more
                        : Icons.chevron_right,
                  ),
                  label: Text('Completed  ${view.completed.length}'),
                ),
              ),
            ),
          ),
        )
        ..add(
          SliverList.builder(
            itemCount: _completedExpanded ? view.completed.length : 0,
            itemBuilder: (context, i) => TaskTile(
              key: ValueKey(view.completed[i].id),
              task: view.completed[i],
              showListName: view.showListNames,
            ),
          ),
        );
    }
    final empty = view.activeCount == 0 && view.completed.isEmpty;
    final size = LayoutSize.of(MediaQuery.sizeOf(context).width);
    final scaffold = Scaffold.maybeOf(context);
    final hasDrawer = scaffold?.hasDrawer ?? false;
    final pad = size == LayoutSize.compact ? 12.0 : 24.0;
    final suggestions = isMyDay && _suggestionsOpen
        ? _SuggestionsPanel(
            fill: size.panelsCover,
            onClose: () => setState(() => _suggestionsOpen = false),
          )
        : null;

    final content = Padding(
      padding: EdgeInsets.fromLTRB(pad, hasDrawer ? 8 : 20, pad, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (hasDrawer)
                IconButton(
                  key: const Key('open-lists'),
                  tooltip: 'Lists',
                  icon: const Icon(Icons.menu),
                  onPressed: scaffold!.openDrawer,
                ),
              if (view.list?.emoji case final e? when e.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(e, style: const TextStyle(fontSize: 26)),
                ),
              Expanded(
                child: Text(
                  view.title,
                  key: const Key('view-title'),
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(color: accent, fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (view.sortMode case final mode?)
                PopupMenuButton<SortMode>(
                  tooltip: 'Sort',
                  initialValue: mode,
                  icon: const Icon(Icons.sort),
                  onSelected: (m) => unawaited(actions.setSortMode(view, m)),
                  itemBuilder: (_) => [
                    for (final m in SortMode.values)
                      PopupMenuItem(value: m, child: Text(_sortLabels[m]!)),
                  ],
                ),
              if (view.list != null ||
                  (view.smart != null && view.sortMode != null))
                IconButton(
                  tooltip: view.showCompleted
                      ? 'Hide completed tasks'
                      : 'Show completed tasks',
                  icon: Icon(
                    view.showCompleted
                        ? Icons.check_circle
                        : Icons.check_circle_outline,
                  ),
                  onPressed: () => unawaited(
                    actions.setShowCompleted(view, show: !view.showCompleted),
                  ),
                ),
              if (isMyDay && size == LayoutSize.compact)
                IconButton(
                  tooltip: 'Suggestions',
                  onPressed: () =>
                      setState(() => _suggestionsOpen = !_suggestionsOpen),
                  icon: const Icon(Icons.lightbulb_outline),
                )
              else if (isMyDay)
                TextButton.icon(
                  onPressed: () =>
                      setState(() => _suggestionsOpen = !_suggestionsOpen),
                  icon: const Icon(Icons.lightbulb_outline),
                  label: const Text('Suggestions'),
                ),
            ],
          ),
          if (isMyDay)
            Padding(
              padding: EdgeInsets.only(left: hasDrawer ? 48 : 0),
              child: Text(
                formatDate(today, today),
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          if (view.sortMode != null && view.sortMode != SortMode.manual)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Sorted by ${_sortLabels[view.sortMode]!.toLowerCase()}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 12),
          const UpdateBanner(),
          const PomodoroBar(),
          const SizedBox(height: 12),
          if (view.quickAdd) ...[
            QuickAddField(focusNode: widget.quickAddFocus),
            const SizedBox(height: 12),
          ],
          Expanded(
            child: empty
                ? Center(
                    child: Text(
                      view.smart == SmartList.myDay
                          ? 'Focus on your day. Add a task or open '
                                'Suggestions.'
                          : 'Nothing here yet.',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  )
                : CustomScrollView(slivers: slivers),
          ),
        ],
      ),
    );

    if (suggestions == null) return content;
    // Narrow: the suggestions cover the list. Wide: a column beside it.
    if (size.panelsCover) {
      return Stack(
        children: [
          Positioned.fill(child: content),
          Positioned.fill(child: suggestions),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: content),
        suggestions,
      ],
    );
  }

  Widget _sectionHeader(
    BuildContext context,
    String text, {
    bool warning = false,
  }) {
    final theme = Theme.of(context);
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
        child: Text(
          text,
          style: theme.textTheme.titleSmall?.copyWith(
            color: warning ? theme.colorScheme.error : null,
          ),
        ),
      ),
    );
  }
}

const Map<SuggestionGroup, String> _suggestionTitles = {
  SuggestionGroup.dueSoon: 'Due soon',
  SuggestionGroup.recentlyAdded: 'Recently added',
};

class _SuggestionsPanel extends ConsumerWidget {
  const new({required this.onClose, this.fill = false});

  final VoidCallback onClose;

  /// Covers the task list (narrow layouts) instead of a 300 px column.
  final bool fill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(suggestionsProvider);
    final today = ref.watch(todayValueProvider);
    final lists = ref.watch(listsByIdProvider);
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      child: SizedBox(
        width: fill ? null : 300,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: const Text('Suggestions'),
              trailing: IconButton(
                icon: const Icon(Icons.close),
                onPressed: onClose,
              ),
            ),
            Expanded(
              child: groups.isEmpty
                  ? const Center(child: Text('No suggestions right now.'))
                  : ListView(
                      children: [
                        for (final (group, tasks) in groups) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                            child: Text(
                              _suggestionTitles[group]!,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          for (final t in tasks)
                            ListTile(
                              dense: true,
                              title: Text(t.title),
                              subtitle: Text(
                                [
                                  lists[t.listId]?.name ?? '',
                                  if (t.dueDate case final d?)
                                    formatDue(d, today),
                                ].where((s) => s.isNotEmpty).join(' · '),
                              ),
                              trailing: IconButton(
                                tooltip: 'Add to My Day',
                                icon: const Icon(Icons.add),
                                onPressed: () => unawaited(
                                  ref.read(taskActionsProvider).addToMyDay(t),
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
