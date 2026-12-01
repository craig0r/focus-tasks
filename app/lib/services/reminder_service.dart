import 'dart:async';
import 'dart:convert';

import 'package:core/core.dart';
import 'package:focus_tasks/data/repositories/local_settings_repository.dart';
import 'package:focus_tasks/data/repositories/tasks_repository.dart';
import 'package:focus_tasks/services/reminder_notifier.dart';
import 'package:focus_tasks/ui/format.dart';

/// Fires reminder notifications while the app runs (CLAUDE.md §6).
///
/// Reminders are scheduled in-process rather than handed to the OS: a timer
/// wakes at the next reminder (at most a minute later, so sleep/resume and
/// clock changes self-correct), shows due ones and records them per device
/// in `local_settings`. Reminders that fell due while the app was closed are
/// shown as missed on the next start if under 24 h old.
class ReminderService {
  new({
    required this.tasks,
    required this.local,
    required this.clock,
    required this.notifier,
    required this.onOpen,
    this.onOtherActivation,
  });

  static const firedKey = 'reminders_fired';
  static const _heartbeat = Duration(minutes: 1);

  final TasksRepository tasks;
  final LocalSettingsRepository local;
  final Clock clock;
  final ReminderNotifier notifier;
  final Future<void> Function(String taskId) onOpen;

  /// Receives toast arguments this service doesn't own (e.g. `pomodoro:*`):
  /// the notification plugin has a single click handler.
  final Future<void> Function(String argument)? onOtherActivation;

  StreamSubscription<List<Task>>? _sub;
  Timer? _timer;
  List<Task> _latest = const [];
  Map<String, DateTime> _fired = {};
  bool _checking = false;
  bool _disposed = false;

  Future<void> start() async {
    await notifier.init((arg) => unawaited(handleActivation(arg)));
    _fired = await _loadFired();
    _sub = tasks.watchAll().listen((latest) {
      _latest = latest;
      unawaited(_onTasksChanged());
    });
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_sub?.cancel());
  }

  Future<void> _onTasksChanged() async {
    // Clear toasts for tasks completed, deleted or re-timed elsewhere.
    final live = {for (final t in _latest) t.id: t};
    for (final id in _fired.keys.toList()) {
      final t = live[id];
      if (t == null || t.isCompleted || t.reminderAt != _fired[id]) {
        await notifier.cancel(id);
        if (t == null || t.isCompleted) _fired.remove(id);
      }
    }
    await check();
  }

  /// Shows any due reminders and reschedules the timer. Public for tests.
  Future<void> check() async {
    if (_checking || _disposed) return;
    _checking = true;
    try {
      final now = clock.nowUtc();
      var changed = false;
      for (final t in staleReminders(_latest, now: now, fired: _fired)) {
        _fired[t.id] = t.reminderAt!;
        changed = true;
      }
      for (final (:task, :missed) in dueReminders(
        _latest,
        now: now,
        fired: _fired,
      )) {
        await notifier.show(toastFor(task, missed: missed));
        _fired[task.id] = task.reminderAt!;
        changed = true;
      }
      if (changed) await _saveFired();
      _schedule(now);
    } finally {
      _checking = false;
    }
  }

  void _schedule(DateTime now) {
    _timer?.cancel();
    if (_disposed) return;
    final next = nextReminderAfter(_latest, now: now, fired: _fired);
    var wait = next == null ? _heartbeat : next.difference(now);
    if (wait > _heartbeat) wait = _heartbeat;
    if (wait.isNegative) wait = Duration.zero;
    _timer = Timer(wait, () => unawaited(check()));
  }

  ReminderToast toastFor(Task task, {bool missed = false}) {
    final today = clock.today();
    final time = formatTime(task.reminderAt!, clock);
    return ReminderToast(
      taskId: task.id,
      title: task.title,
      body: [
        if (missed) 'Missed reminder · $time' else 'Reminder · $time',
        if (task.dueDate case final d?) 'Due ${formatDue(d, today)}',
      ].join('\n'),
      openArgument: 'open:${task.id}',
      actions: {
        'Complete': 'complete:${task.id}',
        for (final d in snoozeDurations)
          'Snooze ${_label(d)}': 'snooze${d.inMinutes}:${task.id}',
      },
    );
  }

  static String _label(Duration d) =>
      d.inMinutes < 60 ? '${d.inMinutes} min' : '${d.inHours} h';

  /// Handles a toast click or button. Public for tests.
  Future<void> handleActivation(String argument) async {
    if (argument.startsWith('pomodoro:')) {
      await onOtherActivation?.call(argument);
      return;
    }
    final colon = argument.indexOf(':');
    if (colon < 0) return;
    final verb = argument.substring(0, colon);
    final task = await tasks.byId(argument.substring(colon + 1));
    if (task == null || task.meta.deleted) return;

    if (verb == 'open') {
      await onOpen(task.id);
    } else if (verb == 'complete') {
      if (!task.isCompleted) await tasks.setCompleted(task, completed: true);
    } else if (verb.startsWith('snooze')) {
      final minutes = int.tryParse(verb.substring('snooze'.length));
      if (minutes == null) return;
      // Snoozing moves the reminder (a synced edit), so it fires again
      // here and the new time shows on other devices.
      await tasks.save(
        task.copyWith(
          reminderAt: clock.nowUtc().add(Duration(minutes: minutes)),
        ),
      );
    }
  }

  Future<Map<String, DateTime>> _loadFired() async {
    final raw = await local.get(firedKey);
    if (raw == null) return {};
    try {
      final map = (jsonDecode(raw) as Map).cast<String, String>();
      return {
        for (final e in map.entries) e.key: DateTime.parse(e.value).toUtc(),
      };
    } on FormatException {
      return {};
    }
  }

  Future<void> _saveFired() => local.set(
    firedKey,
    jsonEncode({for (final e in _fired.entries) e.key: utcString(e.value)}),
  );
}
