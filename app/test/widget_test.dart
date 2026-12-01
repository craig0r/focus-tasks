import 'dart:async';

import 'package:core/core.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focus_tasks/app.dart';
import 'package:focus_tasks/data/app_services.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/data/db/mappers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/reminder_providers.dart';
import 'package:focus_tasks/services/reminder_notifier.dart';
import 'package:material_ui/material_ui.dart' hide Step;

/// No native notifications in widget tests.
class _SilentNotifier implements ReminderNotifier {
  @override
  Future<void> init(void Function(String argument) onActivate) async {}
  @override
  Future<void> show(ReminderToast toast) async {}
  @override
  Future<void> cancel(String taskId) async {}
}

late AppDatabase db;
late AppServices services;

/// Wed 2 Dec 2026, 10:00 in Toronto.
final clock = FixedClock.local(2026, 12, 2, 10);

Future<void> boot(WidgetTester tester) async {
  tester.view
    ..physicalSize = const Size(1600, 1000)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  db = AppDatabase(NativeDatabase.memory());
  services = await AppServices.open(db, clock);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    // Drift keeps cancelled query streams alive briefly on a timer; let
    // those fire before closing. Everything stays in the fake-async zone
    // (closing from runAsync would wait on timers that never fire).
    await tester.pump(const Duration(seconds: 1));
    final closing = db.close();
    await tester.pump(const Duration(seconds: 1));
    await closing;
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        servicesProvider.overrideWithValue(services),
        reminderNotifierProvider.overrideWithValue(_SilentNotifier()),
        focusWindowProvider.overrideWithValue(() async {}),
      ],
      child: const FocusTasksApp(),
    ),
  );
  await tester.pumpAndSettle();
}

/// Awaits [future] while pumping, so database work that needs fake time to
/// advance can finish. A plain `await` in a widget test would never return.
Future<T> settle<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  late T value;
  Object? error;
  StackTrace? stack;
  unawaited(
    future.then(
      (v) {
        value = v;
        done = true;
      },
      onError: (Object e, StackTrace st) {
        error = e;
        stack = st;
        done = true;
      },
    ),
  );
  for (var i = 0; i < 200 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  if (!done) throw StateError('Future did not complete');
  if (error != null) Error.throwWithStackTrace(error!, stack!);
  return value;
}

/// Live (not deleted) tasks via a one-off query. (`watchAll().first` would
/// join the stream the UI already watches and wait for its next change.)
Future<List<Task>> allTasks(WidgetTester tester) => settle(
  tester,
  (db.select(db.tasks)..where((t) => t.deleted.equals(false))).get().then(
    (rows) => rows.map(taskFromRow).toList(),
  ),
);

Future<void> typeQuickAdd(WidgetTester tester, String text) async {
  await tester.tap(find.byKey(const Key('quick-add')));
  await tester.enterText(find.byKey(const Key('quick-add')), text);
  await tester.pump();
}

void main() {
  testWidgets('boots into My Day with smart lists and the default list', (
    tester,
  ) async {
    await boot(tester);
    expect(find.byKey(const Key('view-title')), findsOneWidget);
    expect(find.text('My Day'), findsWidgets);
    for (final name in ['Important', 'Planned', 'All', 'Completed', 'Tasks']) {
      expect(find.text(name), findsWidgets, reason: name);
    }
    expect(find.text('Wed 2 Dec'), findsOneWidget);
  });

  testWidgets('quick-add parses, previews and creates the task', (
    tester,
  ) async {
    await boot(tester);
    await typeQuickAdd(tester, 'Call mom tomorrow at 3pm!');

    expect(
      find.descendant(
        of: find.byKey(const Key('quick-add-preview')),
        matching: find.text('Due Thu 3 Dec · Reminder 3:00 PM · Important'),
      ),
      findsOneWidget,
    );

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final task = (await allTasks(tester)).single;
    expect(task.title, 'Call mom');
    expect(task.dueDate, LocalDate(2026, 12, 3));
    expect(task.reminderAt, clock.atLocal(LocalDate(2026, 12, 3), 15));
    expect(task.important, isTrue);
    expect(
      task.isInMyDay(LocalDate(2026, 12, 2)),
      isTrue,
      reason: 'added from My Day',
    );
    expect(find.text('Call mom'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('quick-add')))
          .controller!
          .text,
      isEmpty,
    );
  });

  testWidgets('Backspace right after a match keeps it as text', (tester) async {
    await boot(tester);
    await typeQuickAdd(tester, 'Read Friday');
    expect(find.byKey(const Key('quick-add-preview')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();

    expect(find.byKey(const Key('quick-add-preview')), findsNothing);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('quick-add')))
          .controller!
          .text,
      'Read Friday',
      reason: 'Backspace dismissed the match instead of deleting',
    );

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final task = (await allTasks(tester)).single;
    expect(task.title, 'Read Friday');
    expect(task.dueDate, isNull);
  });

  testWidgets('complete moves to Completed and Undo restores', (tester) async {
    await boot(tester);
    await typeQuickAdd(tester, 'Water plants');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Mark as completed'));
    await tester.pumpAndSettle();
    expect((await allTasks(tester)).single.isCompleted, isTrue);
    expect(find.text('Completed  1'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect((await allTasks(tester)).single.isCompleted, isFalse);
  });

  testWidgets('completing a recurring task creates the next; Undo removes it', (
    tester,
  ) async {
    await boot(tester);
    await typeQuickAdd(tester, 'Standup every weekday');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Mark as completed'));
    await tester.pumpAndSettle();
    var tasks = await allTasks(tester);
    expect(tasks, hasLength(2));
    final next = tasks.firstWhere((t) => !t.isCompleted);
    expect(next.dueDate, LocalDate(2026, 12, 3), reason: 'Thu after Wed');
    expect(next.recurrence, 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR');

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    tasks = await allTasks(tester);
    expect(tasks, hasLength(1));
    expect(tasks.single.isCompleted, isFalse);
    expect(tasks.single.recurrence, isNotNull);
  });

  testWidgets('delete from the detail pane, then Undo', (tester) async {
    await boot(tester);
    await typeQuickAdd(tester, 'Old task');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Old task'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('detail-title')), findsOneWidget);

    await tester.tap(find.byKey(const Key('detail-delete')));
    await tester.pumpAndSettle();
    expect(await allTasks(tester), isEmpty);
    expect(find.byKey(const Key('detail-title')), findsNothing);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect((await allTasks(tester)).single.title, 'Old task');
  });

  testWidgets('search matches step text across lists', (tester) async {
    await boot(tester);
    final listId = await settle(tester, services.ensureDefaultList());
    final t = await settle(
      tester,
      services.tasks.create(listId: listId, title: 'Groceries'),
    );
    await settle(tester, services.tasks.addStep(t.id, 'oat milk'));
    await settle(
      tester,
      services.tasks.create(listId: listId, title: 'Unrelated'),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('search')), 'oat');
    await tester.pumpAndSettle();
    expect(find.text('Searching for "oat"'), findsOneWidget);
    expect(find.text('Groceries'), findsOneWidget);
    expect(find.text('Unrelated'), findsNothing);
  });

  testWidgets('Ctrl+N focuses quick-add', (tester) async {
    await boot(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byKey(const Key('quick-add')));
    expect(field.focusNode!.hasFocus, isTrue);
  });
}
