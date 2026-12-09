import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/pomodoro_providers.dart';
import 'package:focus_tasks/providers/task_actions.dart';
import 'package:focus_tasks/providers/view_providers.dart';
import 'package:focus_tasks/ui/format.dart';
import 'package:focus_tasks/ui/layout.dart';
import 'package:focus_tasks/ui/undo.dart';
import 'package:material_ui/material_ui.dart';

/// One task row. Drag it onto a sidebar list to move it.
class TaskTile extends ConsumerWidget {
  const new({
    required this.task,
    this.showListName = true,
    this.dragHandleIndex,
    super.key,
  });

  final Task task;
  final bool showListName;

  /// When set, shows a reorder handle for that index in a reorderable list.
  final int? dragHandleIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedTaskIdProvider) == task.id;
    final scheme = Theme.of(context).colorScheme;
    final row = _TileBody(
      task: task,
      showListName: showListName,
      selected: selected,
    );

    final tile = Row(
      children: [
        Expanded(child: row),
        if (dragHandleIndex case final i?)
          ReorderableDragStartListener(
            index: i,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6),
              child: Icon(Icons.drag_indicator, size: 18),
            ),
          ),
      ],
    );
    // On touch screens a drag would fight scrolling, and the lists are in
    // the drawer anyway: long-press opens the menu (with Move to…).
    if (touchFirst) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: tile,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Draggable<Task>(
        data: task,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(8),
          color: scheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Text(task.title),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.4, child: row),
        child: tile,
      ),
    );
  }
}

class _TileBody extends ConsumerWidget {
  const new({
    required this.task,
    required this.showListName,
    required this.selected,
  });

  final Task task;
  final bool showListName;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final actions = ref.read(taskActionsProvider);
    final today = ref.watch(todayValueProvider);
    final clock = ref.watch(clockProvider);
    final steps = ref.watch(stepsByTaskProvider).value?[task.id] ?? const [];
    final list = ref.watch(listsByIdProvider)[task.listId];
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 12);

    final details = <Widget>[
      if (showListName && list != null) Text(list.name, style: muted),
      if (task.isAddedToMyDay(today) || task.isDueOn(today))
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.wb_sunny_outlined,
              size: 13,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 3),
            Text('My Day', style: muted),
          ],
        )
      else if (task.isCarriedOver(today) && task.myDayDate != null)
        // Left in an earlier My Day and not done: carried over, in red.
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wb_sunny_outlined, size: 13, color: scheme.error),
            const SizedBox(width: 3),
            Text(
              formatCarriedOver(task.myDayDate!, today),
              style: muted.copyWith(color: scheme.error),
            ),
          ],
        ),
      if (steps.isNotEmpty)
        Text(
          '${steps.where((s) => s.completed).length} of ${steps.length}',
          style: muted,
        ),
      if (task.dueDate case final due?)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.calendar_today_outlined,
              size: 13,
              color: !task.isCompleted && due.isBefore(today)
                  ? scheme.error
                  : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 3),
            Text(
              formatDue(due, today),
              style: muted.copyWith(
                color: !task.isCompleted && due.isBefore(today)
                    ? scheme.error
                    : null,
              ),
            ),
          ],
        ),
      if (task.reminderAt case final r?)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.notifications_none,
              size: 13,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 3),
            Text(formatTime(r, clock), style: muted),
          ],
        ),
      if (task.recurrence != null)
        Icon(Icons.repeat, size: 13, color: scheme.onSurfaceVariant),
      if (task.notes.trim().isNotEmpty)
        Icon(
          Icons.sticky_note_2_outlined,
          size: 13,
          color: scheme.onSurfaceVariant,
        ),
    ];

    return Material(
      color: selected ? scheme.secondaryContainer : scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => ref.read(selectedTaskIdProvider.notifier).select(task.id),
        onSecondaryTapUp: (d) =>
            unawaited(showTaskMenu(context, ref, task, d.globalPosition)),
        onTapDown: (d) => _lastPress = d.globalPosition,
        onLongPress: touchFirst
            ? () => unawaited(showTaskMenu(context, ref, task, _lastPress))
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            children: [
              IconButton(
                tooltip: task.isCompleted
                    ? 'Mark as not completed'
                    : 'Mark as completed',
                icon: Icon(
                  task.isCompleted
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  color: task.isCompleted ? scheme.primary : null,
                ),
                onPressed: () => unawaited(
                  runWithUndo(
                    context,
                    () => actions.setCompleted(
                      task,
                      completed: !task.isCompleted,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      task.title,
                      style: TextStyle(
                        decoration: task.isCompleted
                            ? TextDecoration.lineThrough
                            : null,
                        color: task.isCompleted
                            ? scheme.onSurfaceVariant
                            : null,
                      ),
                    ),
                    if (details.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Wrap(
                          spacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: details,
                        ),
                      ),
                  ],
                ),
              ),
              if (!task.isCompleted)
                IconButton(
                  tooltip: 'Start a Pomodoro for this task',
                  icon: const Icon(Icons.timer_outlined, size: 20),
                  onPressed: () => unawaited(
                    ref
                        .read(pomodoroProvider.notifier)
                        .startFocus(taskId: task.id),
                  ),
                ),
              IconButton(
                tooltip: task.important
                    ? 'Remove importance'
                    : 'Mark as important',
                icon: Icon(
                  task.important ? Icons.star : Icons.star_border,
                  color: task.important ? scheme.primary : null,
                ),
                onPressed: () => unawaited(actions.toggleImportant(task)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where the last press on a task landed, to place its long-press menu.
Offset _lastPress = Offset.zero;

/// Right-click (or long-press) menu for a task.
Future<void> showTaskMenu(
  BuildContext context,
  WidgetRef ref,
  Task task,
  Offset position,
) async {
  final actions = ref.read(taskActionsProvider);
  final today = ref.read(todayValueProvider);
  final lists = ref.read(listsProvider).value ?? const <TaskList>[];
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final choice = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(
      position & const Size(1, 1),
      Offset.zero & overlay.size,
    ),
    items: [
      PopupMenuItem(
        value: 'myday',
        enabled: !task.isDueOn(today) && !task.isOverdue(today),
        child: Text(
          task.isDueOn(today)
              ? 'In My Day (due today)'
              : task.isOverdue(today)
              ? 'In My Day (overdue)'
              : task.isInMyDay(today)
              ? 'Remove from My Day'
              : 'Add to My Day',
        ),
      ),
      PopupMenuItem(
        value: 'important',
        child: Text(task.important ? 'Remove importance' : 'Mark as important'),
      ),
      PopupMenuItem(
        value: 'complete',
        child: Text(
          task.isCompleted ? 'Mark as not completed' : 'Mark as completed',
        ),
      ),
      const PopupMenuDivider(),
      for (final l in lists)
        if (l.id != task.listId)
          PopupMenuItem(
            value: 'move:${l.id}',
            child: Text('Move to ${l.name}'),
          ),
      const PopupMenuDivider(),
      const PopupMenuItem(value: 'delete', child: Text('Delete task')),
    ],
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case 'myday':
      await actions.toggleMyDay(task);
    case 'important':
      await actions.toggleImportant(task);
    case 'complete':
      await runWithUndo(
        context,
        () => actions.setCompleted(task, completed: !task.isCompleted),
      );
    case 'delete':
      await runWithUndo(context, () => actions.delete(task));
    default:
      if (choice.startsWith('move:')) {
        await runWithUndo(
          context,
          () => actions.move(task, choice.substring(5)),
        );
      }
  }
}
