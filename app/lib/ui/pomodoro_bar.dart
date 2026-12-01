import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/pomodoro_providers.dart';
import 'package:focus_tasks/ui/pomodoro_dialogs.dart';
import 'package:material_ui/material_ui.dart' hide Step;

/// The running timer with controls, or a start button when idle. [compact]
/// is the one-line version for the compact window.
class PomodoroBar extends ConsumerWidget {
  const new({this.compact = false, super.key});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(pomodoroProvider);
    final controller = ref.read(pomodoroProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final status = state.status;

    String? taskTitle(String? id) {
      if (id == null) return null;
      for (final t in ref.watch(tasksProvider).value ?? const <Task>[]) {
        if (t.id == id) return t.title;
      }
      return null;
    }

    if (status == null) {
      final label = pomodoroKindLabels[state.nextKind]!;
      final forTask = state.nextKind == PomodoroKind.work
          ? taskTitle(state.nextTaskId)
          : null;
      return Row(
        children: [
          Flexible(
            child: FilledButton.tonalIcon(
              key: const Key('pomodoro-start'),
              onPressed: () => unawaited(controller.startNext()),
              icon: Icon(
                state.nextKind == PomodoroKind.work
                    ? Icons.timer_outlined
                    : Icons.free_breakfast_outlined,
                size: 18,
              ),
              label: Text(
                forTask == null
                    ? 'Start ${label.toLowerCase()}'
                    : 'Focus: $forTask',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          if (!compact) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Pomodoro stats',
              icon: const Icon(Icons.insights_outlined),
              onPressed: () => unawaited(showPomodoroStats(context)),
            ),
            IconButton(
              tooltip: 'Pomodoro settings',
              icon: const Icon(Icons.tune),
              onPressed: () => unawaited(showPomodoroSettings(context, ref)),
            ),
          ],
        ],
      );
    }

    final kind = status.session.kind;
    final color = kind == PomodoroKind.work ? scheme.error : scheme.tertiary;
    final task = taskTitle(status.session.taskId);
    final countdown = Text(
      formatCountdown(status.remaining),
      key: const Key('pomodoro-countdown'),
      style:
          (compact
                  ? Theme.of(context).textTheme.titleMedium
                  : Theme.of(context).textTheme.headlineSmall)
              ?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
                fontWeight: FontWeight.w600,
                color: color,
              ),
    );
    final controls = [
      IconButton(
        key: const Key('pomodoro-skip'),
        visualDensity: compact ? VisualDensity.compact : null,
        tooltip: kind == PomodoroKind.work ? 'Skip to break' : 'Skip break',
        icon: const Icon(Icons.skip_next),
        onPressed: () => unawaited(controller.skip()),
      ),
      IconButton(
        key: const Key('pomodoro-stop'),
        visualDensity: compact ? VisualDensity.compact : null,
        tooltip: 'Stop timer',
        icon: const Icon(Icons.stop),
        onPressed: () => unawaited(controller.stop()),
      ),
    ];
    final label = [pomodoroKindLabels[kind]!, ?task].join(' · ');

    return Material(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 10,
          vertical: compact ? 2 : 6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  kind == PomodoroKind.work
                      ? Icons.timer
                      : Icons.free_breakfast,
                  size: 18,
                  color: color,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
                countdown,
                ...controls,
              ],
            ),
            LinearProgressIndicator(
              value: status.progress,
              color: color,
              backgroundColor: color.withValues(alpha: 0.15),
              minHeight: compact ? 2 : 4,
              borderRadius: BorderRadius.circular(2),
            ),
          ],
        ),
      ),
    );
  }
}
