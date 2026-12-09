import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/app_providers.dart';
import 'package:focus_tasks/providers/compact_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/pomodoro_providers.dart';
import 'package:focus_tasks/providers/reminder_providers.dart';
import 'package:focus_tasks/services/desktop_shell.dart';
import 'package:focus_tasks/services/mobile_services.dart';
import 'package:focus_tasks/services/reminder_notifier.dart';

/// Tray + taskbar; tests override with a fake.
final desktopShellProvider = Provider<DesktopShell>((ref) {
  final shell = isDesktop ? NativeDesktopShell() : MobileShell();
  ref.onDispose(shell.dispose);
  return shell;
});

/// What the tray/taskbar show, derived from the timer and compact mode.
final shellStateProvider = Provider<ShellState>((ref) {
  final pomodoro = ref.watch(pomodoroProvider);
  final compact = ref.watch(compactProvider.select((s) => s.compact));
  final status = pomodoro.status;
  if (status == null) return ShellState(compact: compact);

  final kind = status.session.kind;
  String? task;
  if (status.session.taskId case final id?) {
    for (final t in ref.watch(tasksProvider).value ?? const <Task>[]) {
      if (t.id == id) task = t.title;
    }
  }
  final countdown = formatCountdown(status.remaining);
  return ShellState(
    tooltip: [
      'Focus Tasks — ${pomodoroKindLabels[kind]} $countdown',
      ?task,
    ].join('\n'),
    mood: kind == PomodoroKind.work ? TrayMood.focus : TrayMood.rest,
    progress: status.progress,
    timerRunning: true,
    compact: compact,
  );
});

/// Starts the tray and keeps it in step with [shellStateProvider]. Watched
/// by the app root.
final shellControllerProvider = Provider<void>((ref) {
  final shell = ref.watch(desktopShellProvider);
  var ready = false;
  unawaited(
    shell
        .init(
          ShellCallbacks(
            onShow: () => unawaited(ref.read(focusWindowProvider)()),
            onToggleCompact: () async {
              await ref.read(compactProvider.notifier).toggle();
              await ref.read(focusWindowProvider)();
            },
            onStartStop: () {
              final pomodoro = ref.read(pomodoroProvider.notifier);
              unawaited(
                ref.read(pomodoroProvider).running
                    ? pomodoro.stop()
                    : pomodoro.startNext(),
              );
            },
            onQuit: shell.quit,
            onHiddenToTray: () => unawaited(_hintOnce(ref)),
          ),
        )
        .then((_) {
          ready = true;
          shell.update(ref.read(shellStateProvider));
          // Started in the background but no tray to live in: show the
          // window rather than run invisibly.
          if (ref.read(launchOptionsProvider).background && !shell.hasTray) {
            unawaited(ref.read(focusWindowProvider)());
          }
        }),
  );
  ref.listen(shellStateProvider, (_, next) {
    if (ready) shell.update(next);
  });
});

/// The first time the window is closed, explain that the app is still
/// running in the tray.
Future<void> _hintOnce(Ref ref) async {
  const key = 'tray.hint_shown';
  final local = ref.read(servicesProvider).local;
  if (await local.get(key) == 'true') return;
  await local.set(key, 'true');
  await ref
      .read(reminderNotifierProvider)
      .show(
        const ReminderToast(
          taskId: 'tray-hint',
          title: 'Focus Tasks is still running',
          body:
              'It keeps reminders and the timer going from the tray. '
              'Use Quit in the tray menu to exit.',
          openArgument: 'pomodoro:open',
          actions: {},
        ),
      );
}
