import 'package:core/core.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focus_tasks/data/app_services.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/providers/compact_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/pomodoro_providers.dart';
import 'package:focus_tasks/providers/reminder_providers.dart';
import 'package:focus_tasks/providers/shell_providers.dart';
import 'package:focus_tasks/services/desktop_shell.dart';

import '../fakes.dart';

Future<void> idle() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late AppDatabase db;
  late FixedClock clock;
  late AppServices services;
  late RecordingNotifier notifier;
  late FakeShell shell;
  late ProviderContainer container;
  late int focusCalls;

  ProviderContainer newContainer() =>
      ProviderContainer(
          overrides: [
            servicesProvider.overrideWithValue(services),
            reminderNotifierProvider.overrideWithValue(notifier),
            focusWindowProvider.overrideWithValue(() async => focusCalls++),
            desktopShellProvider.overrideWithValue(shell),
            windowControllerProvider.overrideWithValue(FakeWindow()),
            globalHotkeysProvider.overrideWithValue(FakeHotkeys()),
          ],
        )
        ..listen(pomodoroProvider, (_, _) {})
        ..listen(tasksProvider, (_, _) {});

  PomodoroController controller() => container.read(pomodoroProvider.notifier);
  PomodoroState state() => container.read(pomodoroProvider);

  Future<void> advance(Duration d) async {
    clock.advance(d);
    await controller().tick();
    await idle();
  }

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    clock = FixedClock.local(2026, 12, 2, 9);
    services = await AppServices.open(db, clock);
    notifier = RecordingNotifier();
    shell = FakeShell();
    focusCalls = 0;
    container = newContainer();
    await idle();
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<Task> task(String title) async => await services.tasks.create(
    listId: await services.ensureDefaultList(),
    title: title,
  );

  test('a focus session counts down from timestamps and completes', () async {
    final t = await task('Write report');
    await controller().startFocus(taskId: t.id);
    await idle();
    expect(state().running, isTrue);
    expect(state().status!.session.taskId, t.id);
    expect(state().status!.remaining, const Duration(minutes: 25));

    await advance(const Duration(minutes: 10));
    expect(state().status!.remaining, const Duration(minutes: 15));

    await advance(const Duration(minutes: 16));
    expect(state().running, isFalse);
    final s = (await services.pomodoro.all()).single;
    expect(s.completed, isTrue);
    expect(s.endedAt, s.plannedEnd, reason: 'ends at the planned time');
    expect(state().nextKind, PomodoroKind.shortBreak);
    expect(state().nextTaskId, t.id);

    final toast = notifier.shown.single;
    expect(toast.title, 'Focus session done: Write report');
    expect(toast.body, 'Next: short break (5 min).');
    expect(toast.actions, {'Start short break': 'pomodoro:next'});
  });

  test('auto-start begins the break, then focus on the same task', () async {
    await controller().saveSettings(
      const PomodoroSettings(autoStartNext: true),
    );
    await idle();
    final t = await task('Deep work');
    await controller().startFocus(taskId: t.id);
    await idle();

    await advance(const Duration(minutes: 25));
    expect(state().status!.session.kind, PomodoroKind.shortBreak);
    expect(notifier.shown.last.body, 'Short break started (5 min).');
    expect(notifier.shown.last.actions, {'Stop': 'pomodoro:stop'});

    await advance(const Duration(minutes: 5));
    expect(state().status!.session.kind, PomodoroKind.work);
    expect(state().status!.session.taskId, t.id, reason: 'carried across');
  });

  test('every 4th focus session is followed by a long break', () async {
    await controller().saveSettings(
      const PomodoroSettings(autoStartNext: true),
    );
    await idle();
    await controller().startFocus();
    await idle();
    final kinds = <PomodoroKind>[];
    for (var i = 0; i < 8; i++) {
      final s = state().status!.session;
      await advance(Duration(seconds: s.plannedSeconds));
      kinds.add(state().status!.session.kind);
    }
    expect(kinds, [
      PomodoroKind.shortBreak,
      PomodoroKind.work,
      PomodoroKind.shortBreak,
      PomodoroKind.work,
      PomodoroKind.shortBreak,
      PomodoroKind.work,
      PomodoroKind.longBreak,
      PomodoroKind.work,
    ]);
  });

  test('stop abandons; skip moves to the next kind', () async {
    final t = await task('Email');
    await controller().startFocus(taskId: t.id);
    await idle();
    await advance(const Duration(minutes: 3));
    await controller().skip();
    await idle();
    expect(state().status!.session.kind, PomodoroKind.shortBreak);
    final abandoned = (await services.pomodoro.all()).firstWhere(
      (s) => s.kind == PomodoroKind.work,
    );
    expect(abandoned.completed, isFalse);
    expect(abandoned.endedAt, clock.nowUtc());

    await controller().skip();
    await idle();
    expect(state().status!.session.kind, PomodoroKind.work);
    expect(state().status!.session.taskId, t.id);

    await controller().stop();
    await idle();
    expect(state().running, isFalse);
    expect(notifier.shown, isEmpty, reason: 'no toast for stop/skip');
  });

  test('starting another session replaces the running one', () async {
    final a = await task('A');
    final b = await task('B');
    await controller().startFocus(taskId: a.id);
    await idle();
    await controller().startFocus(taskId: b.id);
    await idle();
    final all = await services.pomodoro.all();
    expect(all.where((s) => s.endedAt == null).single.taskId, b.id);
    expect(all.firstWhere((s) => s.taskId == a.id).completed, isFalse);
  });

  test(
    'a session that ran out while closed completes quietly on start',
    () async {
      await services.pomodoro.start(PomodoroKind.work, plannedSeconds: 1500);
      container.dispose();
      clock.advance(const Duration(hours: 2));
      container = newContainer();
      await idle();
      await idle();
      expect(state().running, isFalse);
      expect((await services.pomodoro.all()).single.completed, isTrue);
      expect(notifier.shown, isEmpty, reason: 'stale: no toast, no auto-start');
    },
  );

  test('a running session resumes after a restart', () async {
    await controller().startFocus();
    await idle();
    container.dispose();
    clock.advance(const Duration(minutes: 7));
    container = newContainer();
    await idle();
    expect(state().status!.remaining, const Duration(minutes: 18));
  });

  test('toast buttons start, stop and open', () async {
    await controller().handleActivation('pomodoro:next');
    await idle();
    expect(state().running, isTrue);
    await controller().handleActivation('pomodoro:stop');
    await idle();
    expect(state().running, isFalse);
    await controller().handleActivation('pomodoro:open');
    expect(focusCalls, 1);
  });

  test('settings persist and set durations', () async {
    await controller().saveSettings(
      const PomodoroSettings(workMinutes: 50, shortBreakMinutes: 10),
    );
    await idle();
    expect(container.read(pomodoroSettingsProvider).workMinutes, 50);
    await controller().startFocus();
    await idle();
    expect(state().status!.remaining, const Duration(minutes: 50));
  });

  group('tray and taskbar', () {
    setUp(() async {
      container.listen(shellControllerProvider, (_, _) {});
      await idle();
    });

    test(
      'idle tray, then countdown tooltip, focus colour and progress',
      () async {
        expect(shell.callbacks, isNotNull);
        expect(shell.last, const ShellState());

        final t = await task('Report');
        await controller().startFocus(taskId: t.id);
        await idle();
        await advance(const Duration(minutes: 5));
        final s = shell.last!;
        expect(s.tooltip, 'Focus Tasks — Focus 20:00\nReport');
        expect(s.mood, TrayMood.focus);
        expect(s.progress, closeTo(0.2, 1e-9));
        expect(s.timerRunning, isTrue);

        await controller().stop();
        await idle();
        expect(shell.last!.progress, isNull, reason: 'taskbar bar cleared');
        expect(shell.last!.mood, TrayMood.idle);
      },
    );

    test('tray menu starts/stops the timer and toggles compact', () async {
      shell.callbacks!.onStartStop();
      await idle();
      expect(state().running, isTrue);
      shell.callbacks!.onStartStop();
      await idle();
      expect(state().running, isFalse);

      shell.callbacks!.onToggleCompact();
      await idle();
      expect(container.read(compactProvider).compact, isTrue);
      expect(shell.last!.compact, isTrue);
    });

    test('closing to the tray explains itself once', () async {
      shell.callbacks!.onHiddenToTray();
      await idle();
      shell.callbacks!.onHiddenToTray();
      await idle();
      expect(notifier.shown.map((t) => t.title), [
        'Focus Tasks is still running',
      ]);
    });
  });
}
