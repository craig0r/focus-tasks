import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/compact_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/task_actions.dart';
import 'package:focus_tasks/providers/view_providers.dart';
import 'package:focus_tasks/ui/format.dart';
import 'package:focus_tasks/ui/list_style.dart';
import 'package:focus_tasks/ui/pomodoro_bar.dart';
import 'package:focus_tasks/ui/quick_add_field.dart';
import 'package:focus_tasks/ui/undo.dart';
import 'package:material_ui/material_ui.dart' hide Step;

/// The small always-on-top window: one list, quick-add and check-off.
class CompactView extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<CompactView> createState() => _CompactViewState();
}

class _CompactViewState extends ConsumerState<CompactView> {
  final _quickAddFocus = FocusNode(debugLabel: 'compact-quick-add');

  @override
  void dispose() {
    _quickAddFocus.dispose();
    super.dispose();
  }

  /// Leaves compact mode and opens [task] in the full window.
  Future<void> _openInFull(Task task) async {
    ref.read(selectionProvider.notifier).select(ListSelection(task.listId));
    ref.read(selectedTaskIdProvider.notifier).select(task.id);
    await ref.read(compactProvider.notifier).exit();
  }

  @override
  Widget build(BuildContext context) {
    final selection = ref.watch(compactSelectionProvider);
    final view = ref.watch(taskViewForProvider(selection));
    final tasks = [for (final s in view.sections) ...s.tasks];
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(view: view, selection: selection),
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 6, 8, 0),
            child: PomodoroBar(compact: true),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            child: QuickAddField(
              focusNode: _quickAddFocus,
              selection: selection,
              compact: true,
            ),
          ),
          Expanded(
            child: tasks.isEmpty
                ? Center(
                    child: Text(
                      'All done',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    itemCount: tasks.length,
                    itemBuilder: (context, i) => _CompactTaskRow(
                      key: ValueKey(tasks[i].id),
                      task: tasks[i],
                      onOpen: () => unawaited(_openInFull(tasks[i])),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _Header extends ConsumerWidget {
  const new({required this.view, required this.selection});

  final TaskViewData view;
  final Selection selection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final compact = ref.watch(compactProvider);
    final controller = ref.read(compactProvider.notifier);
    final lists = ref.watch(listsProvider).value ?? const <TaskList>[];
    final accent = listAccent(view.list, scheme);

    return Material(
      color: scheme.surfaceContainerHigh,
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            // Grip: drag here to move the frameless window.
            _DragArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Icon(
                  Icons.drag_indicator,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            Flexible(
              child: PopupMenuButton<Selection>(
                key: const Key('compact-list-picker'),
                tooltip: 'Choose list',
                onSelected: (s) => unawaited(controller.setList(s)),
                itemBuilder: (_) => [
                  for (final s in [
                    SmartList.myDay,
                    SmartList.important,
                    SmartList.planned,
                    SmartList.all,
                  ])
                    PopupMenuItem(
                      value: SmartSelection(s),
                      child: Text(smartListTitles[s]!),
                    ),
                  const PopupMenuDivider(),
                  for (final l in lists)
                    PopupMenuItem(
                      value: ListSelection(l.id),
                      child: Text('${l.emoji ?? ''} ${l.name}'.trim()),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          '${view.list?.emoji ?? ''} ${view.title}'.trim(),
                          key: const Key('compact-title'),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: accent,
                          ),
                        ),
                      ),
                      const Icon(Icons.arrow_drop_down, size: 18),
                    ],
                  ),
                ),
              ),
            ),
            // The empty space between the title and the buttons drags too.
            const Expanded(child: _DragArea(child: SizedBox.expand())),
            IconButton(
              key: const Key('compact-pin'),
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              tooltip: compact.pinned
                  ? 'Unpin (stop staying on top)'
                  : 'Pin on top',
              icon: Icon(
                compact.pinned ? Icons.push_pin : Icons.push_pin_outlined,
              ),
              onPressed: () =>
                  unawaited(controller.setPinned(pinned: !compact.pinned)),
            ),
            _OpacityButton(
              opacity: compact.opacity,
              onChanged: controller.setOpacity,
            ),
            IconButton(
              key: const Key('compact-exit'),
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              tooltip: 'Back to full window (${compact.hotkey})',
              icon: const Icon(Icons.open_in_full),
              onPressed: () => unawaited(controller.exit()),
            ),
          ],
        ),
      ),
    );
  }
}

class _OpacityButton extends StatelessWidget {
  const new({required this.opacity, required this.onChanged});

  final double opacity;
  final Future<void> Function(double) onChanged;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      SizedBox(
        width: 200,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: _OpacitySlider(initial: opacity, onChanged: onChanged),
        ),
      ),
    ],
    builder: (context, menu, _) => IconButton(
      key: const Key('compact-opacity'),
      visualDensity: VisualDensity.compact,
      iconSize: 18,
      tooltip: 'Opacity',
      icon: const Icon(Icons.opacity),
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
    ),
  );
}

class _OpacitySlider extends StatefulWidget {
  const new({required this.initial, required this.onChanged});

  final double initial;
  final Future<void> Function(double) onChanged;

  @override
  State<_OpacitySlider> createState() => _OpacitySliderState();
}

class _OpacitySliderState extends State<_OpacitySlider> {
  late double _value = widget.initial;

  @override
  Widget build(BuildContext context) => Slider(
    value: _value,
    min: 0.3,
    divisions: 14,
    label: '${(_value * 100).round()}%',
    onChanged: (v) {
      setState(() => _value = v);
      unawaited(widget.onChanged(v));
    },
  );
}

class _CompactTaskRow extends ConsumerWidget {
  const new({required this.task, required this.onOpen, super.key});

  final Task task;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final today = ref.watch(todayValueProvider);
    final actions = ref.read(taskActionsProvider);
    final due = task.dueDate;
    final added = task.myDayDate;
    final late = task.isLateForMyDay(today);
    // A due date, or for a task carried over from an earlier My Day, when it
    // was added. Red when left over from an earlier day.
    final label = due != null
        ? formatDue(due, today)
        : late && added != null
        ? formatCarriedOver(added, today)
        : null;

    return Material(
      type: MaterialType.transparency,
      child: Row(
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            iconSize: 20,
            tooltip: 'Mark as completed',
            icon: const Icon(Icons.radio_button_unchecked),
            onPressed: () => unawaited(
              runWithUndo(
                context,
                () => actions.setCompleted(task, completed: true),
              ),
            ),
          ),
          Expanded(
            // Double-click the title (not the checkbox, whose taps must
            // stay instant) to open the task in the full window.
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onDoubleTap: onOpen,
              child: Text(
                task.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          if (label != null)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  color: late ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            ),
          if (task.important)
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 8),
              child: Icon(Icons.star, size: 16, color: scheme.primary),
            )
          else
            const SizedBox(width: 8),
        ],
      ),
    );
  }
}

/// Starts a native window drag. Unlike window_manager's DragToMoveArea it
/// has no double-tap (which would maximise the window and delay taps on
/// nearby buttons).
class _DragArea extends ConsumerWidget {
  const new({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onPanStart: (_) => ref.read(windowControllerProvider).startDragging(),
    child: MouseRegion(cursor: SystemMouseCursors.move, child: child),
  );
}
