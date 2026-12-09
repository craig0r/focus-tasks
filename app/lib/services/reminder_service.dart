import 'dart:async';
import 'dart:convert';

import 'package:core/core.dart';
import 'package:focus_tasks/data/repositories/local_settings_repository.dart';
import 'package:focus_tasks/data/repositories/tasks_repository.dart';
import 'package:focus_tasks/services/reminder_notifier.dart';
import 'package:focus_tasks/ui/format.dart';

/// Fires reminder notifications (CLAUDE.md §6).
///
/// On desktop, reminders are scheduled in-process: a timer wakes at the
/// next reminder (at most a minute later, so sleep/resume and clock changes
/// self-correct), shows due ones and records them per device in
/// `local_settings`. Reminders that fell due while the app was closed are
/// shown as missed on the next start if under 24 h old.
///
/// Where the notifier [ReminderNotifier.schedulesAhead] (Android, which
/// doesn't keep the app running), the nearest [scheduleLimit] upcoming
/// reminders are also handed to the OS, recorded under [scheduledKey]. When
/// one of those comes due while the app runs, it is marked fired without
/// showing it again.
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
  static const scheduledKey = 'reminders_scheduled';

  /// How many upcoming reminders are handed to the OS at once. Later ones
  /// are scheduled as these pass, whenever the app next runs.
  static const scheduleLimit = 64;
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
  Map<String, DateTime> _scheduled = {};
  bool _checking = false;
  bool _disposed = false;

  Future<void> start() async {
    await notifier.init((arg) => unawaited(handleActivation(arg)));
    _fired = await _load(firedKey);
    _scheduled = await _load(scheduledKey);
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
    await syncSchedule();
  }

  /// Hands the nearest upcoming reminders to the OS and withdraws ones
  /// that changed, were completed or deleted. Public for tests.
  Future<void> syncSchedule() async {
    if (!notifier.schedulesAhead || _disposed) return;
    final now = clock.nowUtc();
    final upcoming = [
      for (final t in _latest)
        if (!t.isCompleted &&
            t.reminderAt != null &&
            t.reminderAt!.isAfter(now))
          t,
    ]..sort((a, b) => a.reminderAt!.compareTo(b.reminderAt!));
    final wanted = {for (final t in upcoming.take(scheduleLimit)) t.id: t};
    final live = {for (final t in _latest) t.id: t};
    var changed = false;

    for (final MapEntry(key: id, value: at) in _scheduled.entries.toList()) {
      if (wanted[id]?.reminderAt == at) continue;
      final task = live[id];
      // Gone off already, task still open: check() marks it fired.
      if (!at.isAfter(now) && task != null && !task.isCompleted) continue;
      // Withdrawn: a pending alarm, or a shown one whose task is done.
      await notifier.cancel(id);
      _scheduled.remove(id);
      changed = true;
    }
    for (final task in wanted.values) {
      if (_scheduled[task.id] == task.reminderAt) continue;
      await notifier.schedule(toastFor(task), task.reminderAt!);
      _scheduled[task.id] = task.reminderAt!;
      changed = true;
    }
    if (changed) await _save(scheduledKey, _scheduled);
  }

  /// Runs a notification button pressed while the app was closed (Android
  /// starts a background isolate for it), then reschedules, e.g. a snooze.
  Future<void> handleInBackground(String argument) async {
    _fired = await _load(firedKey);
    _scheduled = await _load(scheduledKey);
    await handleActivation(argument);
    _latest = await tasks.allLive();
    await syncSchedule();
  }

  /// Shows any due reminders and reschedules the timer. Public for tests.
  Future<void> check() async {
    if (_checking || _disposed) return;
    _checking = true;
    try {
      final now = clock.nowUtc();
      var changed = false;
      var scheduledChanged = false;
      for (final t in staleReminders(_latest, now: now, fired: _fired)) {
        _fired[t.id] = t.reminderAt!;
        scheduledChanged |= _scheduled.remove(t.id) != null;
        changed = true;
      }
      for (final (:task, :missed) in dueReminders(
        _latest,
        now: now,
        fired: _fired,
      )) {
        // The OS already showed the ones it was given.
        if (_scheduled[task.id] == task.reminderAt) {
          _scheduled.remove(task.id);
          scheduledChanged = true;
        } else {
          await notifier.show(toastFor(task, missed: missed));
        }
        _fired[task.id] = task.reminderAt!;
        changed = true;
      }
      if (changed) await _save(firedKey, _fired);
      if (scheduledChanged) await _save(scheduledKey, _scheduled);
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

  Future<Map<String, DateTime>> _load(String key) async {
    final raw = await local.get(key);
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

  Future<void> _save(String key, Map<String, DateTime> map) => local.set(
    key,
    jsonEncode({for (final e in map.entries) e.key: utcString(e.value)}),
  );
}
