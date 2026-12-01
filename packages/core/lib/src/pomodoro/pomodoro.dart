import 'package:core/src/clock.dart';
import 'package:core/src/local_date.dart';
import 'package:core/src/models/models.dart';
import 'package:meta/meta.dart';

/// Synced setting keys for [PomodoroSettings].
final class PomodoroKeys {
  const new _();
  String get work => 'pomodoro.work_minutes';
  String get shortBreak => 'pomodoro.short_break_minutes';
  String get longBreak => 'pomodoro.long_break_minutes';
  String get cycles => 'pomodoro.cycles_before_long_break';
  String get autoStart => 'pomodoro.auto_start';
}

/// Synced Pomodoro preferences (CLAUDE.md §6); defaults 25/5/15/4.
@immutable
final class PomodoroSettings {
  const new({
    this.workMinutes = 25,
    this.shortBreakMinutes = 5,
    this.longBreakMinutes = 15,
    this.cyclesBeforeLongBreak = 4,
    this.autoStartNext = false,
  });

  /// From the synced settings table; invalid values fall back to defaults.
  factory fromSettings(String? Function(String key) read) {
    int minutes(String key, int fallback, {int max = 240}) {
      final v = int.tryParse(read(key) ?? '');
      return v == null || v < 1 || v > max ? fallback : v;
    }

    return PomodoroSettings(
      workMinutes: minutes(keys.work, 25),
      shortBreakMinutes: minutes(keys.shortBreak, 5),
      longBreakMinutes: minutes(keys.longBreak, 15),
      cyclesBeforeLongBreak: minutes(keys.cycles, 4, max: 12),
      autoStartNext: read(keys.autoStart) == 'true',
    );
  }

  static const keys = PomodoroKeys._();

  final int workMinutes;
  final int shortBreakMinutes;
  final int longBreakMinutes;
  final int cyclesBeforeLongBreak;
  final bool autoStartNext;

  int secondsFor(PomodoroKind kind) =>
      60 *
      switch (kind) {
        PomodoroKind.work => workMinutes,
        PomodoroKind.shortBreak => shortBreakMinutes,
        PomodoroKind.longBreak => longBreakMinutes,
      };
}

/// The running session at an instant. Derived purely from timestamps
/// (`started_at` + `planned_seconds`), never from a ticking counter, so it
/// survives sleep, restarts and switching devices.
@immutable
final class PomodoroStatus {
  const new(this.session, this.now);

  final PomodoroSession session;
  final DateTime now;

  Duration get planned => Duration(seconds: session.plannedSeconds);
  Duration get elapsed {
    final e = now.difference(session.startedAt);
    if (e.isNegative) return Duration.zero;
    return e > planned ? planned : e;
  }

  Duration get remaining => planned - elapsed;

  /// 0 at the start, 1 when done.
  double get progress => planned.inMilliseconds == 0
      ? 1
      : elapsed.inMilliseconds / planned.inMilliseconds;

  /// Time is up but the session hasn't been closed yet.
  bool get isDue => !now.isBefore(session.plannedEnd);
}

/// The session currently running (not ended, not deleted), if any. With
/// several (e.g. started on two devices before syncing), the latest wins.
PomodoroSession? runningSession(Iterable<PomodoroSession> sessions) {
  PomodoroSession? latest;
  for (final s in sessions) {
    if (s.meta.deleted || s.endedAt != null) continue;
    if (latest == null || s.startedAt.isAfter(latest.startedAt)) latest = s;
  }
  return latest;
}

/// What follows [finished]: a break after focus (long after every
/// `cyclesBeforeLongBreak`-th completed focus session in a row), focus after
/// a break. A run resets after a long break or a gap of more than
/// [resetAfter] between sessions.
PomodoroKind kindAfter(
  PomodoroSession finished,
  Iterable<PomodoroSession> history,
  PomodoroSettings settings, {
  Duration resetAfter = const Duration(hours: 2),
}) {
  if (finished.kind != PomodoroKind.work) return PomodoroKind.work;
  final earlier =
      history
          .where(
            (s) =>
                !s.meta.deleted &&
                s.id != finished.id &&
                s.endedAt != null &&
                !s.startedAt.isAfter(finished.startedAt),
          )
          .toList()
        ..sort((a, b) => b.startedAt.compareTo(a.startedAt));

  var completedWork = finished.completed ? 1 : 0;
  var boundary = finished.startedAt;
  for (final s in earlier) {
    if (boundary.difference(s.endedAt!) > resetAfter) break;
    if (s.kind == PomodoroKind.longBreak) break;
    if (s.kind == PomodoroKind.work && s.completed) completedWork++;
    boundary = s.startedAt;
  }
  final cycles = settings.cyclesBeforeLongBreak;
  return completedWork > 0 && completedWork % cycles == 0
      ? PomodoroKind.longBreak
      : PomodoroKind.shortBreak;
}

/// One row of Pomodoro statistics.
typedef PomodoroStat = ({int count, Duration focus});

PomodoroStat _add(PomodoroStat? s, PomodoroSession session) => (
  count: (s?.count ?? 0) + 1,
  focus:
      (s?.focus ?? Duration.zero) + Duration(seconds: session.plannedSeconds),
);

Iterable<PomodoroSession> _completedFocus(Iterable<PomodoroSession> sessions) =>
    sessions.where(
      (s) => !s.meta.deleted && s.completed && s.kind == PomodoroKind.work,
    );

/// Completed focus sessions per local day for the [days] days ending
/// today (oldest first; days without any are included as zero).
List<(LocalDate, PomodoroStat)> pomodorosPerDay(
  Iterable<PomodoroSession> sessions,
  Clock clock, {
  int days = 7,
}) {
  final today = clock.today();
  final first = today.addDays(-(days - 1));
  final byDay = <LocalDate, PomodoroStat>{};
  for (final s in _completedFocus(sessions)) {
    final day = LocalDate.fromDateTime(clock.localTime(s.startedAt));
    if (day.isBefore(first) || day.isAfter(today)) continue;
    byDay[day] = _add(byDay[day], s);
  }
  return [
    for (var d = first; !d.isAfter(today); d = d.addDays(1))
      (d, byDay[d] ?? (count: 0, focus: Duration.zero)),
  ];
}

/// Completed focus sessions grouped by [keyOf] (e.g. task id or list id;
/// null for standalone sessions), most first.
List<(K?, PomodoroStat)> pomodorosBy<K>(
  Iterable<PomodoroSession> sessions,
  K? Function(PomodoroSession session) keyOf,
) {
  final map = <K?, PomodoroStat>{};
  for (final s in _completedFocus(sessions)) {
    final k = keyOf(s);
    map[k] = _add(map[k], s);
  }
  return map.entries.map((e) => (e.key, e.value)).toList()
    ..sort((a, b) => b.$2.count.compareTo(a.$2.count));
}

/// `mm:ss` (or `h:mm:ss` for an hour or more), rounding up so it never
/// shows 00:00 while time remains.
String formatCountdown(Duration d) {
  final total = (d.inMilliseconds / 1000).ceil().clamp(0, 1 << 31);
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}
