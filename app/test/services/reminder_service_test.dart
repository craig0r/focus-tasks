import 'package:core/core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focus_tasks/data/app_services.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/services/reminder_notifier.dart';
import 'package:focus_tasks/services/reminder_service.dart';

/// Records what would have been shown.
class FakeNotifier implements ReminderNotifier {
  final shown = <ReminderToast>[];
  final cancelled = <String>[];
  void Function(String)? activate;

  @override
  Future<void> init(void Function(String argument) onActivate) async =>
      activate = onActivate;

  @override
  Future<void> show(ReminderToast toast) async => shown.add(toast);

  @override
  Future<void> cancel(String taskId) async => cancelled.add(taskId);

  /// Android-style: reminders go to the OS ahead of time.
  @override
  bool schedulesAhead = false;
  final scheduled = <String, DateTime>{};

  @override
  Future<void> schedule(ReminderToast toast, DateTime atUtc) async =>
      scheduled[toast.taskId] = atUtc;
}

/// Lets drift stream updates and the service's async handlers run.
Future<void> idle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late AppDatabase db;
  late FixedClock clock;
  late AppServices s;
  late FakeNotifier notifier;
  late ReminderService service;
  late List<String> opened;
  late String listId;

  ReminderService newService() => ReminderService(
    tasks: s.tasks,
    local: s.local,
    clock: clock,
    notifier: notifier,
    onOpen: (id) async => opened.add(id),
  );

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    clock = FixedClock.local(2026, 12, 2, 14, 59); // Wed 14:59
    s = await AppServices.open(db, clock);
    listId = await s.ensureDefaultList();
    notifier = FakeNotifier();
    opened = [];
    service = newService();
  });

  tearDown(() async {
    service.dispose();
    await db.close();
  });

  Future<Task> taskWithReminder(
    String title,
    DateTime at, {
    String? rrule,
    LocalDate? due,
  }) => s.tasks.create(
    listId: listId,
    title: title,
    reminderAt: at,
    recurrence: rrule,
    dueDate: due,
  );

  DateTime today(int h, [int m = 0]) => clock.atLocal(clock.today(), h, m);

  test('shows a reminder when it comes due, once', () async {
    final t = await taskWithReminder('Call mom', today(15), due: clock.today());
    await service.start();
    await idle();
    expect(notifier.shown, isEmpty, reason: 'not yet 15:00');

    clock.advance(const Duration(minutes: 1));
    await service.check();
    expect(notifier.shown, hasLength(1));
    final toast = notifier.shown.single;
    expect(toast.taskId, t.id);
    expect(toast.title, 'Call mom');
    expect(toast.body, 'Reminder · 3:00 PM\nDue Today');
    expect(toast.openArgument, 'open:${t.id}');
    expect(toast.actions, {
      'Complete': 'complete:${t.id}',
      'Snooze 10 min': 'snooze10:${t.id}',
      'Snooze 1 h': 'snooze60:${t.id}',
    });

    clock.advance(const Duration(minutes: 5));
    await service.check();
    expect(notifier.shown, hasLength(1), reason: 'does not repeat');
  });

  test('missed reminders show on start; stale ones are skipped', () async {
    await taskWithReminder('Missed', today(12));
    await taskWithReminder(
      'Stale',
      today(12).subtract(const Duration(days: 2)),
    );
    await service.start();
    await idle();
    expect(notifier.shown.map((t) => t.title), ['Missed']);
    expect(
      notifier.shown.single.body,
      startsWith('Missed reminder · 12:00 PM'),
    );

    // A restart does not show either again (fired state is persisted).
    service.dispose();
    notifier = FakeNotifier();
    service = newService();
    await service.start();
    await idle();
    expect(notifier.shown, isEmpty);
  });

  test(
    'Complete from the toast completes (and advances a recurring task)',
    () async {
      final t = await taskWithReminder(
        'Standup',
        today(9, 30),
        rrule: 'FREQ=DAILY',
        due: clock.today(),
      );
      await service.start();
      await idle();
      expect(notifier.shown, hasLength(1));

      notifier.activate!('complete:${t.id}');
      await idle();
      final all = await s.tasks.watchAll().first;
      expect(all.firstWhere((x) => x.id == t.id).isCompleted, isTrue);
      final next = all.firstWhere((x) => x.id != t.id);
      expect(next.dueDate, clock.today().addDays(1));
      expect(next.reminderAt, clock.atLocal(clock.today().addDays(1), 9, 30));
      expect(notifier.cancelled, contains(t.id), reason: 'toast cleared');
    },
  );

  test('Snooze moves the reminder and it fires again', () async {
    final t = await taskWithReminder('Stretch', today(14, 50));
    await service.start();
    await idle();
    expect(notifier.shown, hasLength(1));

    notifier.activate!('snooze10:${t.id}');
    await idle();
    final snoozed = (await s.tasks.byId(t.id))!;
    expect(snoozed.reminderAt, clock.nowUtc().add(const Duration(minutes: 10)));

    clock.advance(const Duration(minutes: 9));
    await service.check();
    expect(notifier.shown, hasLength(1));
    clock.advance(const Duration(minutes: 1));
    await service.check();
    expect(notifier.shown, hasLength(2));
  });

  test('clicking the toast opens the task', () async {
    final t = await taskWithReminder('Read', today(14));
    await service.start();
    await idle();
    notifier.activate!('open:${t.id}');
    await idle();
    expect(opened, [t.id]);
  });

  test(
    'completing in the app clears the toast; deleted tasks are ignored',
    () async {
      final t = await taskWithReminder('Laundry', today(14));
      await service.start();
      await idle();
      expect(notifier.shown, hasLength(1));

      await s.tasks.setCompleted((await s.tasks.byId(t.id))!, completed: true);
      await idle();
      expect(notifier.cancelled, [t.id]);

      // Deleted before it comes due: never shown; its buttons do nothing.
      final gone = await taskWithReminder('Gone', today(16));
      await s.tasks.delete(gone);
      await idle();
      clock.advance(const Duration(hours: 2));
      await service.check();
      expect(notifier.shown.map((x) => x.title), ['Laundry']);
      notifier.activate!('complete:${gone.id}');
      await idle();
      final after = (await s.tasks.byId(gone.id))!;
      expect(after.meta.deleted, isTrue);
      expect(
        after.isCompleted,
        isFalse,
        reason: 'buttons ignore deleted tasks',
      );
    },
  );

  group('Android: scheduled with the OS', () {
    setUp(() => notifier.schedulesAhead = true);

    test('upcoming reminders are scheduled, and not shown twice', () async {
      final t = await taskWithReminder('Call mom', today(15));
      await service.start();
      await idle();
      expect(notifier.scheduled, {t.id: today(15)});
      expect(notifier.scheduled.length, 1);

      // The OS shows it at 15:00; the running app only records it.
      clock.advance(const Duration(minutes: 1));
      await service.check();
      expect(notifier.shown, isEmpty);

      // And a restart doesn't show it as missed.
      service.dispose();
      notifier = FakeNotifier()..schedulesAhead = true;
      service = newService();
      await service.start();
      await idle();
      expect(notifier.shown, isEmpty);
    });

    test('past reminders still show in-process', () async {
      await taskWithReminder('Missed', today(12));
      await service.start();
      await idle();
      expect(notifier.scheduled, isEmpty);
      expect(notifier.shown.map((t) => t.title), ['Missed']);
    });

    test('re-timing reschedules; completing withdraws', () async {
      final t = await taskWithReminder('Dentist', today(16));
      await service.start();
      await idle();
      expect(notifier.scheduled[t.id], today(16));

      await s.tasks.save(
        (await s.tasks.byId(t.id))!.copyWith(reminderAt: today(17)),
      );
      await idle();
      expect(notifier.scheduled[t.id], today(17));

      await s.tasks.setCompleted((await s.tasks.byId(t.id))!, completed: true);
      await idle();
      expect(notifier.cancelled, contains(t.id));
      expect(await s.local.get(ReminderService.scheduledKey), '{}');
    });

    test('only the nearest reminders are handed over', () async {
      for (var i = 0; i < ReminderService.scheduleLimit + 3; i++) {
        await taskWithReminder('Task $i', today(15).add(Duration(minutes: i)));
      }
      await service.start();
      await idle();
      expect(notifier.scheduled, hasLength(ReminderService.scheduleLimit));
    });

    test('Snooze pressed while the app is closed reschedules it', () async {
      final t = await taskWithReminder('Stretch', today(15));
      await service.start();
      await idle();
      service.dispose();
      clock.advance(const Duration(minutes: 1)); // 15:00, the OS showed it

      // A fresh service, as in Android's background isolate.
      final bgNotifier = FakeNotifier()..schedulesAhead = true;
      await ReminderService(
        tasks: s.tasks,
        local: s.local,
        clock: clock,
        notifier: bgNotifier,
        onOpen: (_) async {},
      ).handleInBackground('snooze10:${t.id}');

      final snoozed = (await s.tasks.byId(t.id))!;
      expect(snoozed.reminderAt, today(15, 10));
      expect(bgNotifier.scheduled, {t.id: today(15, 10)});
      service = newService(); // for tearDown
    });
  });

  test('notification ids are stable 31-bit numbers', () {
    expect(notificationId('abc'), notificationId('abc'));
    expect(notificationId('abc'), isNot(notificationId('abd')));
    expect(
      notificationId('0193f0a1-7c2e-7000-8000-000000000000'),
      lessThan(1 << 31),
    );
  });
}
