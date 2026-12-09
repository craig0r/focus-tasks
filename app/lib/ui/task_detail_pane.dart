import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/pomodoro_providers.dart';
import 'package:focus_tasks/providers/task_actions.dart';
import 'package:focus_tasks/providers/view_providers.dart';
import 'package:focus_tasks/ui/format.dart';
import 'package:focus_tasks/ui/pomodoro_dialogs.dart';
import 'package:focus_tasks/ui/undo.dart';
import 'package:material_ui/material_ui.dart';

const _repeatOptions = <(String, String?)>[
  ('Daily', 'FREQ=DAILY'),
  ('Weekdays', 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR'),
  ('Weekly', 'FREQ=WEEKLY'),
  ('Monthly', 'FREQ=MONTHLY'),
  ('Yearly', 'FREQ=YEARLY'),
  ("Don't repeat", null),
];

class TaskDetailPane extends ConsumerWidget {
  const new({this.fill = false, super.key});

  /// Covers the task list (narrow layouts) instead of a 360 px column.
  final bool fill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final task = ref.watch(selectedTaskProvider);
    if (task == null) return const SizedBox.shrink();
    return _TaskDetail(key: ValueKey(task.id), task: task, fill: fill);
  }
}

class _TaskDetail extends ConsumerWidget {
  const new({required this.task, required this.fill, super.key});

  final Task task;
  final bool fill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final actions = ref.read(taskActionsProvider);
    final today = ref.watch(todayValueProvider);
    final clock = ref.watch(clockProvider);
    final steps = ref.watch(stepsByTaskProvider).value?[task.id] ?? const [];
    final lists = ref.watch(listsProvider).value ?? const <TaskList>[];
    final repo = ref.read(tasksRepoProvider);
    // Due today or overdue: in My Day until done or rescheduled.
    final pinnedToMyDay = task.isDueOn(today) || task.isOverdue(today);
    final added = task.myDayDate;
    final myDayLabel = task.isDueOn(today)
        ? 'In My Day (due today)'
        : task.isOverdue(today)
        ? 'In My Day (overdue)'
        : task.isCarriedOver(today) && added != null
        ? 'In My Day (${formatCarriedOver(added, today).toLowerCase()})'
        : task.isInMyDay(today)
        ? 'Added to My Day'
        : 'Add to My Day';

    Future<void> pickDue() async {
      final picked = await showDatePicker(
        context: context,
        initialDate: _toDate(task.dueDate ?? today),
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
      );
      if (picked != null) {
        await actions.save(
          task.copyWith(dueDate: LocalDate.fromDateTime(picked)),
        );
      }
    }

    Future<void> pickReminder() async {
      final initial = task.reminderAt == null
          ? null
          : clock.localTime(task.reminderAt!);
      final date = await showDatePicker(
        context: context,
        initialDate: initial ?? _toDate(task.dueDate ?? today),
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
      );
      if (date == null || !context.mounted) return;
      final time = await showTimePicker(
        context: context,
        initialTime: initial == null
            ? const TimeOfDay(hour: 9, minute: 0)
            : TimeOfDay.fromDateTime(initial),
      );
      if (time == null) return;
      await actions.save(
        task.copyWith(
          reminderAt: clock.atLocal(
            LocalDate.fromDateTime(date),
            time.hour,
            time.minute,
          ),
        ),
      );
    }

    String reminderText(Task t) => formatReminder(t.reminderAt!, clock);

    Future<void> setRepeat(String? rrule) async {
      final due =
          task.dueDate ??
          (rrule == null ? null : Rrule.parse(rrule).firstOnOrAfter(today));
      await actions.save(task.copyWith(recurrence: rrule, dueDate: due));
    }

    return Material(
      color: scheme.surfaceContainer,
      child: SizedBox(
        width: fill ? null : 360,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    margin: EdgeInsets.zero,
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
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
                              child: _CommitField(
                                key: const Key('detail-title'),
                                initial: task.title,
                                style: Theme.of(context).textTheme.titleMedium,
                                onCommit: (v) async {
                                  if (v.trim().isNotEmpty) {
                                    await actions.save(
                                      task.copyWith(title: v.trim()),
                                    );
                                  }
                                },
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                task.important ? Icons.star : Icons.star_border,
                                color: task.important ? scheme.primary : null,
                              ),
                              onPressed: () =>
                                  unawaited(actions.toggleImportant(task)),
                            ),
                          ],
                        ),
                        for (final s in steps)
                          Row(
                            key: ValueKey(s.id),
                            children: [
                              const SizedBox(width: 8),
                              Checkbox(
                                value: s.completed,
                                shape: const CircleBorder(),
                                onChanged: (v) => unawaited(
                                  repo.saveStep(
                                    s.copyWith(completed: v ?? false),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: _CommitField(
                                  initial: s.title,
                                  style: TextStyle(
                                    decoration: s.completed
                                        ? TextDecoration.lineThrough
                                        : null,
                                  ),
                                  onCommit: (v) async {
                                    if (v.trim().isEmpty) {
                                      await repo.deleteStep(s);
                                    } else {
                                      await repo.saveStep(
                                        s.copyWith(title: v.trim()),
                                      );
                                    }
                                  },
                                ),
                              ),
                              IconButton(
                                tooltip: 'Delete step',
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () => unawaited(repo.deleteStep(s)),
                              ),
                            ],
                          ),
                        _AddStepField(
                          onAdd: (title) => repo.addStep(task.id, title),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      leading: Icon(
                        Icons.wb_sunny_outlined,
                        color: task.isInMyDay(today) ? scheme.primary : null,
                      ),
                      title: Text(myDayLabel),
                      trailing: task.isInMyDay(today) && !pinnedToMyDay
                          ? const Icon(Icons.close, size: 18)
                          : null,
                      onTap: pinnedToMyDay
                          ? null
                          : () => unawaited(actions.toggleMyDay(task)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      key: const Key('detail-pomodoro'),
                      leading: const Icon(Icons.timer_outlined),
                      title: const Text('Start a Pomodoro'),
                      subtitle: Text(
                        pomodoroSummary(
                          ref.watch(pomodoroCountsByTaskProvider)[task.id],
                        ),
                      ),
                      onTap: () => unawaited(
                        ref
                            .read(pomodoroProvider.notifier)
                            .startFocus(taskId: task.id),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Column(
                      children: [
                        _OptionTile(
                          icon: Icons.notifications_none,
                          label: task.reminderAt == null
                              ? 'Remind me'
                              : 'Remind me at ${reminderText(task)}',
                          active: task.reminderAt != null,
                          onTap: () => unawaited(pickReminder()),
                          onClear: task.reminderAt == null
                              ? null
                              : () => unawaited(
                                  actions.save(task.copyWith(reminderAt: null)),
                                ),
                        ),
                        _OptionTile(
                          icon: Icons.calendar_today_outlined,
                          label: task.dueDate == null
                              ? 'Add due date'
                              : 'Due ${formatDue(task.dueDate!, today)}',
                          active: task.dueDate != null,
                          danger:
                              !task.isCompleted &&
                              (task.dueDate?.isBefore(today) ?? false),
                          onTap: () => unawaited(pickDue()),
                          onClear: task.dueDate == null
                              ? null
                              : () => unawaited(
                                  actions.save(task.copyWith(dueDate: null)),
                                ),
                        ),
                        PopupMenuButton<String?>(
                          tooltip: 'Repeat',
                          onSelected: (v) => unawaited(setRepeat(v)),
                          itemBuilder: (_) => [
                            for (final (label, rule) in _repeatOptions)
                              PopupMenuItem(value: rule, child: Text(label)),
                          ],
                          child: _OptionTile(
                            icon: Icons.repeat,
                            label: task.recurrence == null
                                ? 'Repeat'
                                : describeRecurrence(task.recurrence!),
                            active: task.recurrence != null,
                            onClear: task.recurrence == null
                                ? null
                                : () => unawaited(setRepeat(null)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: DropdownButtonFormField<String>(
                        initialValue: lists.any((l) => l.id == task.listId)
                            ? task.listId
                            : null,
                        decoration: const InputDecoration(
                          labelText: 'List',
                          border: InputBorder.none,
                        ),
                        items: [
                          for (final l in lists)
                            DropdownMenuItem(
                              value: l.id,
                              child: Text('${l.emoji ?? ''} ${l.name}'.trim()),
                            ),
                        ],
                        onChanged: (id) {
                          if (id != null) {
                            unawaited(
                              runWithUndo(
                                context,
                                () => actions.move(task, id),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: _CommitField(
                        key: const Key('detail-notes'),
                        initial: task.notes,
                        hint: 'Add note',
                        maxLines: null,
                        minLines: 4,
                        debounce: const Duration(milliseconds: 800),
                        onCommit: (v) async {
                          if (v != task.notes) {
                            await actions.save(task.copyWith(notes: v));
                          }
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Row(
              children: [
                IconButton(
                  key: const Key('detail-close'),
                  tooltip: fill ? 'Back' : 'Hide detail view',
                  icon: Icon(
                    fill ? Icons.arrow_back : Icons.keyboard_double_arrow_right,
                  ),
                  onPressed: () =>
                      ref.read(selectedTaskIdProvider.notifier).select(null),
                ),
                Expanded(
                  child: Text(
                    task.isCompleted
                        ? 'Completed ${_day(task.completedAt!, clock, today)}'
                        : 'Created ${_day(task.meta.createdAt, clock, today)}',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                IconButton(
                  key: const Key('detail-delete'),
                  tooltip: 'Delete task',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => unawaited(
                    runWithUndo(context, () => actions.delete(task)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

DateTime _toDate(LocalDate d) => DateTime(d.year, d.month, d.day);

String _day(DateTime instant, Clock clock, LocalDate today) =>
    formatDue(LocalDate.fromDateTime(clock.localTime(instant)), today);

class _OptionTile extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    this.active = false,
    this.danger = false,
    this.onTap,
    this.onClear,
  });

  final IconData icon;
  final String label;
  final bool active;
  final bool danger;
  final VoidCallback? onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = danger ? scheme.error : (active ? scheme.primary : null);
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      trailing: onClear == null
          ? null
          : IconButton(
              icon: const Icon(Icons.close, size: 18),
              onPressed: onClear,
            ),
      onTap: onTap,
    );
  }
}

/// A text field that saves on Enter, on losing focus, and optionally after a
/// pause in typing. External updates replace the text only when unfocused.
class _CommitField extends StatefulWidget {
  const new({
    required this.initial,
    required this.onCommit,
    this.style,
    this.hint,
    this.maxLines = 1,
    this.minLines,
    this.debounce,
    super.key,
  });

  final String initial;
  final Future<void> Function(String value) onCommit;
  final TextStyle? style;
  final String? hint;
  final int? maxLines;
  final int? minLines;
  final Duration? debounce;

  @override
  State<_CommitField> createState() => _CommitFieldState();
}

class _CommitFieldState extends State<_CommitField> {
  late final _controller = TextEditingController(text: widget.initial);
  final _focus = FocusNode();
  Timer? _timer;
  String _committed = '';

  @override
  void initState() {
    super.initState();
    _committed = widget.initial;
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(_CommitField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && widget.initial != _controller.text) {
      _controller.text = widget.initial;
      _committed = widget.initial;
    }
  }

  void _commit() {
    _timer?.cancel();
    if (_controller.text == _committed) return;
    _committed = _controller.text;
    unawaited(widget.onCommit(_controller.text));
  }

  @override
  void dispose() {
    _commit();
    _timer?.cancel();
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    focusNode: _focus,
    style: widget.style,
    maxLines: widget.maxLines,
    minLines: widget.minLines,
    decoration: InputDecoration(
      hintText: widget.hint,
      border: InputBorder.none,
      isDense: true,
    ),
    onSubmitted: (_) => _commit(),
    onChanged: widget.debounce == null
        ? null
        : (_) {
            _timer?.cancel();
            _timer = Timer(widget.debounce!, _commit);
          },
  );
}

class _AddStepField extends StatefulWidget {
  const new({required this.onAdd});

  final Future<void> Function(String title) onAdd;

  @override
  State<_AddStepField> createState() => _AddStepFieldState();
}

class _AddStepFieldState extends State<_AddStepField> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 12, right: 12, bottom: 4),
    child: TextField(
      key: const Key('add-step'),
      controller: _controller,
      focusNode: _focus,
      decoration: const InputDecoration(
        hintText: 'Next step',
        prefixIcon: Icon(Icons.add, size: 18),
        border: InputBorder.none,
      ),
      onSubmitted: (v) async {
        if (v.trim().isEmpty) return;
        await widget.onAdd(v.trim());
        _controller.clear();
        _focus.requestFocus();
      },
    ),
  );
}
