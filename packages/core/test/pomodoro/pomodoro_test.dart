import 'package:core/core.dart';
import 'package:test/test.dart';

var _n = 0;
final t0 = DateTime.utc(2026, 12, 2, 14); // 09:00 Toronto

PomodoroSession session(
  PomodoroKind kind, {
  required DateTime start,
  int minutes = 25,
  bool completed = true,
  bool ended = true,
  String? taskId,
  bool deleted = false,
}) {
  _n++;
  final end = start.add(Duration(minutes: minutes));
  return PomodoroSession(
    SyncMeta(
      id: 's$_n',
      createdAt: start,
      updatedAt: const Hlc(0, 0, 'n'),
      deleted: deleted,
    ),
    kind: kind,
    startedAt: start,
    plannedSeconds: minutes * 60,
    endedAt: ended
        ? (completed ? end : start.add(const Duration(minutes: 3)))
        : null,
    completed: completed && ended,
    taskId: taskId,
  );
}

void main() {
  group('PomodoroSettings', () {
    test('defaults are 25/5/15/4, no auto-start', () {
      const s = PomodoroSettings();
      expect(s.secondsFor(PomodoroKind.work), 1500);
      expect(s.secondsFor(PomodoroKind.shortBreak), 300);
      expect(s.secondsFor(PomodoroKind.longBreak), 900);
      expect(s.cyclesBeforeLongBreak, 4);
      expect(s.autoStartNext, isFalse);
    });

    test('read from settings, invalid values fall back', () {
      final values = {
        PomodoroSettings.keys.work: '50',
        PomodoroSettings.keys.shortBreak: '0',
        PomodoroSettings.keys.longBreak: 'abc',
        PomodoroSettings.keys.cycles: '3',
        PomodoroSettings.keys.autoStart: 'true',
      };
      final s = PomodoroSettings.fromSettings((k) => values[k]);
      expect(s.workMinutes, 50);
      expect(s.shortBreakMinutes, 5);
      expect(s.longBreakMinutes, 15);
      expect(s.cyclesBeforeLongBreak, 3);
      expect(s.autoStartNext, isTrue);
    });
  });

  group('PomodoroStatus (timestamp-based)', () {
    final running = session(PomodoroKind.work, start: t0, ended: false);

    test('remaining and progress from timestamps', () {
      final st = PomodoroStatus(running, t0.add(const Duration(minutes: 10)));
      expect(st.remaining, const Duration(minutes: 15));
      expect(st.progress, closeTo(0.4, 1e-9));
      expect(st.isDue, isFalse);
    });

    test('after a sleep past the end: due, clamped at zero', () {
      final st = PomodoroStatus(running, t0.add(const Duration(hours: 3)));
      expect(st.remaining, Duration.zero);
      expect(st.progress, 1);
      expect(st.isDue, isTrue);
    });

    test('clock behind the start time shows the full duration', () {
      final st = PomodoroStatus(
        running,
        t0.subtract(const Duration(minutes: 1)),
      );
      expect(st.remaining, const Duration(minutes: 25));
    });
  });

  test('runningSession picks the latest unended, non-deleted one', () {
    final a = session(PomodoroKind.work, start: t0, ended: false);
    final b = session(
      PomodoroKind.work,
      start: t0.add(const Duration(minutes: 1)),
      ended: false,
    );
    final gone = session(
      PomodoroKind.work,
      start: t0.add(const Duration(minutes: 2)),
      ended: false,
      deleted: true,
    );
    final done = session(
      PomodoroKind.work,
      start: t0.add(const Duration(minutes: 3)),
    );
    expect(runningSession([a, b, gone, done]), b);
    expect(runningSession([done]), isNull);
  });

  group('kindAfter', () {
    const settings = PomodoroSettings();
    List<PomodoroSession> run(int works) {
      final out = <PomodoroSession>[];
      var t = t0;
      for (var i = 0; i < works; i++) {
        out.add(session(PomodoroKind.work, start: t));
        t = t.add(const Duration(minutes: 25));
        if (i < works - 1) {
          out.add(session(PomodoroKind.shortBreak, start: t, minutes: 5));
          t = t.add(const Duration(minutes: 5));
        }
      }
      return out;
    }

    test('a break is followed by focus', () {
      final b = session(PomodoroKind.shortBreak, start: t0, minutes: 5);
      expect(kindAfter(b, [b], settings), PomodoroKind.work);
    });

    test('short breaks, then a long break after the 4th focus session', () {
      for (var works = 1; works <= 4; works++) {
        final h = run(works);
        expect(
          kindAfter(h.last, h, settings),
          works == 4 ? PomodoroKind.longBreak : PomodoroKind.shortBreak,
          reason: 'after $works',
        );
      }
    });

    test('a long break starts a new run', () {
      final h = run(4);
      final long = session(
        PomodoroKind.longBreak,
        start: t0.add(const Duration(hours: 2, minutes: 15)),
        minutes: 15,
      );
      final next = session(
        PomodoroKind.work,
        start: t0.add(const Duration(hours: 2, minutes: 30)),
      );
      expect(
        kindAfter(next, [...h, long, next], settings),
        PomodoroKind.shortBreak,
      );
    });

    test('a long gap starts a new run', () {
      final h = run(3);
      final later = session(
        PomodoroKind.work,
        start: t0.add(const Duration(hours: 6)),
      );
      expect(
        kindAfter(later, [...h, later], settings),
        PomodoroKind.shortBreak,
      );
    });

    test('abandoned focus sessions do not count', () {
      final h = run(3);
      final abandoned = session(
        PomodoroKind.work,
        start: h.last.endedAt!.add(const Duration(minutes: 5)),
        completed: false,
      );
      expect(
        kindAfter(abandoned, [...h, abandoned], settings),
        PomodoroKind.shortBreak,
      );
    });

    test('custom cycle length', () {
      final h = run(2);
      expect(
        kindAfter(h.last, h, const PomodoroSettings(cyclesBeforeLongBreak: 2)),
        PomodoroKind.longBreak,
      );
    });
  });

  group('stats', () {
    final clock = FixedClock.local(2026, 12, 2, 18);
    final sessions = [
      session(PomodoroKind.work, start: t0, taskId: 'a'),
      session(
        PomodoroKind.work,
        start: t0.add(const Duration(hours: 1)),
        taskId: 'a',
      ),
      session(
        PomodoroKind.work,
        start: t0.add(const Duration(hours: 2)),
        taskId: 'b',
        minutes: 50,
      ),
      session(PomodoroKind.work, start: t0.subtract(const Duration(days: 1))),
      session(PomodoroKind.work, start: t0, completed: false, taskId: 'b'),
      session(PomodoroKind.shortBreak, start: t0, minutes: 5),
      session(PomodoroKind.work, start: t0.subtract(const Duration(days: 30))),
    ];

    test('per day covers the window, zeros included, local dates', () {
      final days = pomodorosPerDay(sessions, clock);
      expect(days, hasLength(7));
      expect(days.last.$1, LocalDate(2026, 12, 2));
      expect(days.last.$2.count, 3);
      expect(days.last.$2.focus, const Duration(minutes: 100));
      expect(days[5].$2.count, 1);
      expect(days.first.$2.count, 0);
    });

    test('late-evening sessions count on the Toronto date', () {
      final lateNight = session(
        PomodoroKind.work,
        start: DateTime.utc(2026, 12, 3, 3, 30),
      ); // 22:30 on 2 Dec
      final days = pomodorosPerDay([lateNight], clock);
      expect(days.last.$2.count, 1);
    });

    test('per task, most first; standalone keyed null', () {
      final byTask = pomodorosBy(sessions, (s) => s.taskId);
      expect(byTask.first, (
        'a',
        (count: 2, focus: const Duration(minutes: 50)),
      ));
      expect(byTask.map((e) => e.$1), containsAll(<String?>['a', 'b', null]));
    });
  });

  test('formatCountdown', () {
    expect(formatCountdown(const Duration(minutes: 25)), '25:00');
    expect(
      formatCountdown(const Duration(seconds: 59, milliseconds: 100)),
      '01:00',
    );
    expect(formatCountdown(const Duration(milliseconds: 200)), '00:01');
    expect(formatCountdown(Duration.zero), '00:00');
    expect(
      formatCountdown(const Duration(hours: 1, minutes: 5, seconds: 3)),
      '1:05:03',
    );
  });
}
