import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/pomodoro_providers.dart';
import 'package:focus_tasks/ui/format.dart';
import 'package:material_ui/material_ui.dart' hide Step;

/// Work/break lengths, cycles and auto-start.
Future<void> showPomodoroSettings(BuildContext context, WidgetRef ref) =>
    showDialog<void>(
      context: context,
      builder: (_) =>
          _SettingsDialog(initial: ref.read(pomodoroSettingsProvider)),
    );

class _SettingsDialog extends ConsumerStatefulWidget {
  const new({required this.initial});
  final PomodoroSettings initial;

  @override
  ConsumerState<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends ConsumerState<_SettingsDialog> {
  late int _work = widget.initial.workMinutes;
  late int _short = widget.initial.shortBreakMinutes;
  late int _long = widget.initial.longBreakMinutes;
  late int _cycles = widget.initial.cyclesBeforeLongBreak;
  late bool _auto = widget.initial.autoStartNext;

  Widget _stepper(
    String label,
    int value,
    ValueChanged<int> onChanged, {
    int min = 1,
    int max = 120,
    String unit = 'min',
  }) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(
        icon: const Icon(Icons.remove),
        onPressed: value > min
            ? () => setState(() => onChanged(value - 1))
            : null,
      ),
      SizedBox(
        width: 64,
        child: Text('$value $unit', textAlign: TextAlign.center),
      ),
      IconButton(
        icon: const Icon(Icons.add),
        onPressed: value < max
            ? () => setState(() => onChanged(value + 1))
            : null,
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Pomodoro'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _stepper('Focus', _work, (v) => _work = v),
          _stepper('Short break', _short, (v) => _short = v, max: 60),
          _stepper('Long break', _long, (v) => _long = v, max: 90),
          _stepper(
            'Long break after',
            _cycles,
            (v) => _cycles = v,
            max: 12,
            unit: 'focus',
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Start the next session automatically'),
            value: _auto,
            onChanged: (v) => setState(() => _auto = v),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () async {
          await ref
              .read(pomodoroProvider.notifier)
              .saveSettings(
                PomodoroSettings(
                  workMinutes: _work,
                  shortBreakMinutes: _short,
                  longBreakMinutes: _long,
                  cyclesBeforeLongBreak: _cycles,
                  autoStartNext: _auto,
                ),
              );
          if (context.mounted) Navigator.of(context).pop();
        },
        child: const Text('Save'),
      ),
    ],
  );
}

String _duration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  return h == 0 ? '${m}m' : '${h}h ${m}m';
}

String pomodoroSummary(PomodoroStat? stat) => stat == null || stat.count == 0
    ? 'No pomodoros yet'
    : '${stat.count} pomodoro${stat.count == 1 ? '' : 's'} · '
          '${_duration(stat.focus)}';

/// Pomodoros per day (last 7 days), per task and per list.
Future<void> showPomodoroStats(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _StatsDialog());

class _StatsDialog extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(pomodoroSessionsProvider).value ?? const [];
    final clock = ref.watch(clockProvider);
    final today = clock.today();
    final tasks = {
      for (final t in ref.watch(tasksProvider).value ?? const <Task>[]) t.id: t,
    };
    final lists = ref.watch(listsByIdProvider);
    final days = pomodorosPerDay(sessions, clock);
    final maxCount = days.fold(1, (m, d) => d.$2.count > m ? d.$2.count : m);
    final byTask = pomodorosBy(sessions, (s) => s.taskId).take(10).toList();
    final byList = pomodorosBy(
      sessions,
      (s) => s.taskId == null ? null : tasks[s.taskId]?.listId,
    );
    final scheme = Theme.of(context).colorScheme;
    final heading = Theme.of(context).textTheme.titleSmall;

    Widget row(String label, PomodoroStat stat) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
          Text(pomodoroSummary(stat)),
        ],
      ),
    );

    return AlertDialog(
      title: const Text('Pomodoro stats'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Last 7 days', style: heading),
              const SizedBox(height: 8),
              SizedBox(
                height: 120,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final (day, stat) in days)
                      Expanded(
                        child: Tooltip(
                          message:
                              '${formatDate(day, today)}: '
                              '${pomodoroSummary(stat)}',
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Text(
                                '${stat.count}',
                                style: const TextStyle(fontSize: 11),
                              ),
                              const SizedBox(height: 2),
                              Container(
                                height: 80 * stat.count / maxCount,
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.error.withValues(alpha: 0.75),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                formatDate(day, today).split(' ').first,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text('By task', style: heading),
              if (byTask.isEmpty) const Text('No pomodoros yet'),
              for (final (id, stat) in byTask)
                row(
                  id == null ? 'No task' : tasks[id]?.title ?? 'Deleted task',
                  stat,
                ),
              const SizedBox(height: 16),
              Text('By list', style: heading),
              if (byList.isEmpty) const Text('No pomodoros yet'),
              for (final (id, stat) in byList)
                row(
                  id == null ? 'No task' : lists[id]?.name ?? 'Deleted list',
                  stat,
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
