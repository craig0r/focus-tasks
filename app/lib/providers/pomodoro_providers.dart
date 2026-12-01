import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/data/repositories/pomodoro_repository.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/reminder_providers.dart';
import 'package:focus_tasks/services/reminder_notifier.dart';

final pomodoroRepoProvider = Provider<PomodoroRepository>(
  (ref) => ref.watch(servicesProvider).pomodoro,
);

final pomodoroSessionsProvider = StreamProvider<List<PomodoroSession>>(
  (ref) => ref.watch(pomodoroRepoProvider).watchAll(),
);

final pomodoroSettingsProvider = Provider<PomodoroSettings>(
  (ref) => PomodoroSettings.fromSettings((key) => setting(ref, key)),
);

const Map<PomodoroKind, String> pomodoroKindLabels = {
  PomodoroKind.work: 'Focus',
  PomodoroKind.shortBreak: 'Short break',
  PomodoroKind.longBreak: 'Long break',
};

@immutable
final class PomodoroState {
  const new({this.status, this.nextKind = PomodoroKind.work, this.nextTaskId});

  /// The running session, or null when idle.
  final PomodoroStatus? status;

  /// What "start" begins next (after the running session, if any).
  final PomodoroKind nextKind;

  /// The task the next focus session is for (carried across breaks).
  final String? nextTaskId;

  bool get running => status != null;
}

/// Runs the Pomodoro timer (CLAUDE.md §6). State is derived from the synced
/// sessions and the clock, never from a counter; a 1 s ticker only drives
/// the display and notices when time is up.
class PomodoroController extends Notifier<PomodoroState> {
  /// Sessions that ran out longer ago than this (app closed, PC asleep) are
  /// closed quietly: no notification, no auto-start.
  static const staleAfter = Duration(minutes: 5);

  Timer? _ticker;
  bool _closing = false;

  Clock get _clock => ref.read(clockProvider);
  PomodoroRepository get _repo => ref.read(pomodoroRepoProvider);

  @override
  PomodoroState build() {
    ref.onDispose(() => _ticker?.cancel());
    final sessions = ref.watch(pomodoroSessionsProvider).value ?? const [];
    final settings = ref.watch(pomodoroSettingsProvider);
    final next = _compute(sessions, settings, ref.read(clockProvider).nowUtc());
    _ticker?.cancel();
    if (next.running) {
      _ticker = Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(tick()),
      );
      if (next.status!.isDue) scheduleMicrotask(() => unawaited(tick()));
    }
    return next;
  }

  static PomodoroState _compute(
    List<PomodoroSession> sessions,
    PomodoroSettings settings,
    DateTime now,
  ) {
    final running = runningSession(sessions);
    final lastWorkTask = _lastWorkTaskId(sessions);
    if (running != null) {
      final after = kindAfter(
        running.copyWith(completed: true, endedAt: running.plannedEnd),
        sessions,
        settings,
      );
      return PomodoroState(
        status: PomodoroStatus(running, now),
        nextKind: after,
        nextTaskId: lastWorkTask,
      );
    }
    PomodoroSession? last;
    for (final s in sessions) {
      if (s.endedAt == null) continue;
      if (last == null || s.endedAt!.isAfter(last.endedAt!)) last = s;
    }
    final recent =
        last != null &&
        now.difference(last.endedAt!) < const Duration(hours: 2);
    // A stopped (abandoned) focus session suggests focus again, not a break.
    final abandonedFocus =
        last != null && last.kind == PomodoroKind.work && !last.completed;
    return PomodoroState(
      nextKind: recent && !abandonedFocus
          ? kindAfter(last, sessions, settings)
          : PomodoroKind.work,
      nextTaskId: recent ? lastWorkTask : null,
    );
  }

  static String? _lastWorkTaskId(List<PomodoroSession> sessions) {
    PomodoroSession? latest;
    for (final s in sessions) {
      if (s.kind != PomodoroKind.work) continue;
      if (latest == null || s.startedAt.isAfter(latest.startedAt)) latest = s;
    }
    return latest?.taskId;
  }

  /// Refreshes the countdown and closes the session when time is up.
  /// Public so tests can drive it with a fixed clock.
  Future<void> tick() async {
    final status = state.status;
    if (status == null || _closing) return;
    final now = _clock.nowUtc();
    final current = PomodoroStatus(status.session, now);
    if (!current.isDue) {
      // Only publish when the displayed second changes.
      if (formatCountdown(current.remaining) ==
          formatCountdown(status.remaining)) {
        return;
      }
      state = PomodoroState(
        status: current,
        nextKind: state.nextKind,
        nextTaskId: state.nextTaskId,
      );
      return;
    }
    _closing = true;
    try {
      final finished = await _repo.finish(status.session, completed: true);
      final settings = ref.read(pomodoroSettingsProvider);
      final history = await _repo.all();
      final next = kindAfter(finished, history, settings);
      final fresh = now.difference(finished.plannedEnd) <= staleAfter;
      final carryTask = finished.kind == PomodoroKind.work
          ? finished.taskId
          : _lastWorkTaskId(history);
      if (fresh && settings.autoStartNext) {
        await _start(next, next == PomodoroKind.work ? carryTask : null);
      }
      if (fresh) {
        await _notifyFinished(
          finished,
          next,
          autoStarted: settings.autoStartNext,
        );
      }
    } finally {
      _closing = false;
    }
  }

  Future<void> _start(PomodoroKind kind, String? taskId) async {
    // Ask the database, not `state`: right after a session completes the
    // in-memory state can still show it running, and "replacing" it would
    // rewrite a completed session as abandoned.
    final running = runningSession(await _repo.all());
    if (running != null) await _repo.finish(running, completed: false);
    await _repo.start(
      kind,
      plannedSeconds: ref.read(pomodoroSettingsProvider).secondsFor(kind),
      taskId: kind == PomodoroKind.work ? taskId : null,
    );
  }

  /// Starts a focus session, optionally for [taskId]. Replaces any running
  /// session (which is recorded as not completed).
  Future<void> startFocus({String? taskId}) =>
      _start(PomodoroKind.work, taskId);

  /// Starts whatever comes next (focus or the right kind of break).
  Future<void> startNext() => _start(
    state.nextKind,
    state.nextKind == PomodoroKind.work ? state.nextTaskId : null,
  );

  /// Stops the running session without completing it.
  Future<void> stop() async {
    final running = runningSession(await _repo.all());
    if (running != null) await _repo.finish(running, completed: false);
  }

  /// Ends the running session early (not completed) and starts what
  /// follows it: a break after focus, focus after a break.
  Future<void> skip() async {
    final running = runningSession(await _repo.all());
    if (running == null) return await startNext();
    final history = await _repo.all();
    final ended = await _repo.finish(running, completed: false);
    final next = ended.kind == PomodoroKind.work
        ? kindAfter(ended, history, ref.read(pomodoroSettingsProvider))
        : PomodoroKind.work;
    await _repo.start(
      next,
      plannedSeconds: ref.read(pomodoroSettingsProvider).secondsFor(next),
      taskId: next == PomodoroKind.work ? _lastWorkTaskId(history) : null,
    );
  }

  Future<void> _notifyFinished(
    PomodoroSession finished,
    PomodoroKind next, {
    required bool autoStarted,
  }) async {
    final tasks = ref.read(tasksProvider).value ?? const <Task>[];
    String? title;
    for (final t in tasks) {
      if (t.id == finished.taskId) title = t.title;
    }
    final nextLabel = pomodoroKindLabels[next]!.toLowerCase();
    final settings = ref.read(pomodoroSettingsProvider);
    final nextMinutes = settings.secondsFor(next) ~/ 60;
    await ref
        .read(reminderNotifierProvider)
        .show(
          ReminderToast(
            taskId: 'pomodoro',
            title: finished.kind == PomodoroKind.work
                ? 'Focus session done${title == null ? '' : ': $title'}'
                : 'Break over',
            body: autoStarted
                ? '${pomodoroKindLabels[next]} started ($nextMinutes min).'
                : 'Next: $nextLabel ($nextMinutes min).',
            openArgument: 'pomodoro:open',
            actions: autoStarted
                ? {'Stop': 'pomodoro:stop'}
                : {'Start $nextLabel': 'pomodoro:next'},
          ),
        );
  }

  /// Handles `pomodoro:*` toast clicks (routed from the reminder service).
  Future<void> handleActivation(String argument) async {
    switch (argument) {
      case 'pomodoro:next':
        await startNext();
      case 'pomodoro:stop':
        await stop();
      case 'pomodoro:open':
        await ref.read(focusWindowProvider)();
    }
  }

  Future<void> saveSettings(PomodoroSettings s) async {
    final repo = ref.read(settingsRepoProvider);
    const k = PomodoroSettings.keys;
    await repo.set(k.work, '${s.workMinutes}');
    await repo.set(k.shortBreak, '${s.shortBreakMinutes}');
    await repo.set(k.longBreak, '${s.longBreakMinutes}');
    await repo.set(k.cycles, '${s.cyclesBeforeLongBreak}');
    await repo.set(k.autoStart, '${s.autoStartNext}');
  }
}

final pomodoroProvider = NotifierProvider<PomodoroController, PomodoroState>(
  PomodoroController.new,
);

/// Completed focus sessions per task id (for the detail pane).
final pomodoroCountsByTaskProvider = Provider<Map<String?, PomodoroStat>>(
  (ref) => {
    for (final (task, stat) in pomodorosBy(
      ref.watch(pomodoroSessionsProvider).value ?? const [],
      (s) => s.taskId,
    ))
      task: stat,
  },
);
