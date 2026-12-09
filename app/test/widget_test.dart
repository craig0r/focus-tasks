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
import 'package:focus_tasks/data/repositories/settings_repository.dart';
import 'package:focus_tasks/providers/app_providers.dart';
import 'package:focus_tasks/providers/compact_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/reminder_providers.dart';
import 'package:focus_tasks/providers/shell_providers.dart';
import 'package:focus_tasks/providers/sync_providers.dart';
import 'package:focus_tasks/services/sync_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' hide Step;

import 'fakes.dart';
import 'sync/sync_harness.dart';

late AppDatabase db;
late FakeWindow window;
late FakeHotkeys hotkeys;
late FakeServer syncServer;
late FakeLaunchAtLogin startup;
late FakeUrlLauncher urls;
late AppServices services;

/// Wed 2 Dec 2026, 10:00 in Toronto.
final clock = FixedClock.local(2026, 12, 2, 10);

Future<void> boot(
  WidgetTester tester, {
  Size size = const Size(1600, 1000),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  window = FakeWindow();
  hotkeys = FakeHotkeys();
  syncServer = FakeServer(clock: clock);
  startup = FakeLaunchAtLogin();
  urls = FakeUrlLauncher();
  addTearDown(syncServer.close);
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
        reminderNotifierProvider.overrideWithValue(SilentNotifier()),
        focusWindowProvider.overrideWithValue(() async {}),
        windowControllerProvider.overrideWithValue(window),
        globalHotkeysProvider.overrideWithValue(hotkeys),
        desktopShellProvider.overrideWithValue(FakeShell()),
        secretStoreProvider.overrideWithValue(FakeSecretStore()),
        launchAtLoginProvider.overrideWithValue(startup),
        urlLauncherProvider.overrideWithValue(urls),
        appVersionProvider.overrideWith(
          (ref) async => const AppVersion(0, 9, 0),
        ),
        updateHttpClientProvider.overrideWithValue(
          MockClient((_) async => http.Response('{}', 404)),
        ),
        syncApiFactoryProvider.overrideWithValue(
          (url, token) => SyncApi(url, token, client: syncServer.client()),
        ),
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

/// Pumps for a while so multi-step async work (several database round
/// trips, e.g. leaving compact mode) can finish; `pumpAndSettle` stops as
/// soon as no frame is scheduled.
Future<void> flush(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pumpAndSettle();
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

  group('phone and foldable layouts', () {
    // The razr fold's cover screen and its unfolded inner screen, in
    // logical pixels.
    const phone = Size(412, 915);
    const unfolded = Size(860, 950);

    testWidgets('phone: lists slide out, details cover the list', (
      tester,
    ) async {
      await boot(tester, size: phone);
      // No sidebar column: the lists are in a closed drawer.
      expect(find.byKey(const Key('search')), findsNothing);
      expect(find.text('Important'), findsNothing);

      await tester.tap(find.byKey(const Key('open-lists')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search')), findsOneWidget);

      // Picking a list closes the drawer.
      await tester.tap(find.text('Important'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search')), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('view-title'))).data,
        'Important',
      );

      await typeQuickAdd(tester, 'Pay rent');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      // Tapping a task opens its details over the list...
      await tester.tap(find.text('Pay rent'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detail-title')), findsOneWidget);
      expect(find.byKey(const Key('quick-add')), findsNothing);

      // ...and Back returns to the list.
      await tester.tap(find.byKey(const Key('detail-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detail-title')), findsNothing);
      expect(find.byKey(const Key('quick-add')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone: system Back closes the details first', (tester) async {
      await boot(tester, size: phone);
      await typeQuickAdd(tester, 'Water plants');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Water plants'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detail-title')), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detail-title')), findsNothing);
      expect(find.text('Water plants'), findsOneWidget);
    });

    testWidgets('unfolded: lists in a drawer, tasks and details side by side', (
      tester,
    ) async {
      await boot(tester, size: unfolded);
      expect(find.byKey(const Key('search')), findsNothing);
      expect(find.byKey(const Key('open-lists')), findsOneWidget);

      await typeQuickAdd(tester, 'Book dentist');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Book dentist'));
      await tester.pumpAndSettle();
      // Both visible at once.
      expect(find.byKey(const Key('detail-title')), findsOneWidget);
      expect(find.byKey(const Key('quick-add')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('desktop width keeps the sidebar column', (tester) async {
      await boot(tester);
      expect(find.byKey(const Key('search')), findsOneWidget);
      expect(find.byKey(const Key('open-lists')), findsNothing);
    });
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

  testWidgets('tasks due today show in My Day without being added', (
    tester,
  ) async {
    await boot(tester);
    await tester.tap(find.byKey(const ValueKey('smart-planned')));
    await tester.pumpAndSettle();
    for (final text in ['Pay rent today', 'Water plants tomorrow']) {
      await typeQuickAdd(tester, text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byKey(const ValueKey('smart-myDay')));
    await tester.pumpAndSettle();
    expect(find.text('Pay rent'), findsOneWidget);
    expect(find.text('Water plants'), findsNothing);
    final rent = (await allTasks(tester))
        .singleWhere((t) => t.title == 'Pay rent');
    expect(rent.myDayDate, isNull, reason: 'in My Day because it is due');
  });

  testWidgets('left-over tasks stay in My Day, red and on top', (tester) async {
    await boot(tester);
    final listId = (await settle(
      tester,
      services.settings.get(SettingKeys.defaultListId),
    ))!;
    final yesterday = LocalDate(2026, 12, 1);
    for (final (title, due, myDay) in [
      ('Today thing', null, LocalDate(2026, 12, 2)),
      ('Missed bill', yesterday, null),
      ('Unfinished', null, yesterday),
      ('Done yesterday', null, yesterday),
    ]) {
      final t = await settle(
        tester,
        services.tasks.create(
          listId: listId,
          title: title,
          dueDate: due,
          myDayDate: myDay,
        ),
      );
      if (title == 'Done yesterday') {
        await settle(tester, services.tasks.setCompleted(t, completed: true));
      }
    }
    await flush(tester);

    expect(find.text('Overdue  2'), findsOneWidget);
    expect(find.text('Done yesterday'), findsNothing);
    final overdueTop = tester.getTopLeft(find.text('Overdue  2')).dy;
    final todayTop = tester.getTopLeft(find.text('Today thing')).dy;
    for (final title in ['Missed bill', 'Unfinished']) {
      final y = tester.getTopLeft(find.text(title)).dy;
      expect(y, greaterThan(overdueTop), reason: title);
      expect(y, lessThan(todayTop), reason: '$title floats to the top');
    }
    final error = Theme.of(tester.element(find.text('Unfinished')))
        .colorScheme
        .error;
    expect(
      tester.widget<Text>(find.text('From yesterday')).style?.color,
      error,
    );
    expect(tester.widget<Text>(find.text('Yesterday')).style?.color, error);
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

  testWidgets('the undo banner stays until Dismiss is pressed', (tester) async {
    await boot(tester);
    await typeQuickAdd(tester, 'Water plants');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mark as completed'));
    await tester.pumpAndSettle();

    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.text('Completed "Water plants"'), findsOneWidget);

    await tester.tap(find.byKey(const Key('undo-dismiss')));
    await tester.pumpAndSettle();
    expect(find.text('Completed "Water plants"'), findsNothing);
    expect(
      (await allTasks(tester)).single.isCompleted,
      isTrue,
      reason: 'Dismiss keeps the change',
    );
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

  testWidgets('compact mode: shows My Day, quick-adds and checks off', (
    tester,
  ) async {
    await boot(tester);
    await tester.tap(find.byKey(const Key('enter-compact')));
    await flush(tester);

    expect(window.compactStyle, isTrue);
    expect(find.byKey(const Key('compact-title')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('compact-title'))).data,
      'My Day',
    );

    await tester.enterText(
      find.byKey(const Key('quick-add')),
      'Stretch at 4pm',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final added = (await allTasks(tester)).single;
    expect(added.title, 'Stretch');
    expect(added.isInMyDay(LocalDate(2026, 12, 2)), isTrue);
    expect(added.reminderAt, clock.atLocal(LocalDate(2026, 12, 2), 16));
    expect(find.text('Stretch'), findsOneWidget);

    await tester.tap(find.byTooltip('Mark as completed'));
    await tester.pumpAndSettle();
    expect((await allTasks(tester)).single.isCompleted, isTrue);
    expect(find.text('All done'), findsOneWidget);

    await tester.tap(find.byKey(const Key('compact-exit')));
    await flush(tester);
    expect(window.compactStyle, isFalse);
    expect(find.byKey(const Key('view-title')), findsOneWidget);
  });

  testWidgets('compact mode: pin toggle and the global hotkey', (tester) async {
    await boot(tester);
    hotkeys.press(defaultCompactHotkey);
    await flush(tester);
    expect(find.byKey(const Key('compact-title')), findsOneWidget);
    expect(window.alwaysOnTop, isTrue);

    await tester.tap(find.byKey(const Key('compact-pin')));
    await tester.pumpAndSettle();
    expect(window.alwaysOnTop, isFalse);

    await tester.drag(find.byIcon(Icons.drag_indicator), const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(window.dragCount, 1, reason: 'grip starts a native drag');

    hotkeys.press(defaultCompactHotkey);
    await flush(tester);
    expect(find.byKey(const Key('view-title')), findsOneWidget);
  });

  testWidgets('compact mode: double-click opens the task in the full window', (
    tester,
  ) async {
    await boot(tester);
    final listId = await settle(tester, services.ensureDefaultList());
    final t = await settle(
      tester,
      services.tasks.create(
        listId: listId,
        title: 'Write report',
        myDayDate: LocalDate(2026, 12, 2),
      ),
    );
    await tester.tap(find.byKey(const Key('enter-compact')));
    await flush(tester);

    await tester.tap(find.text('Write report'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Write report'));
    await flush(tester);

    expect(window.compactStyle, isFalse);
    expect(find.byKey(const Key('detail-title')), findsOneWidget);
    expect(t.title, 'Write report');
  });

  testWidgets('Pomodoro: start, count down display, stop', (tester) async {
    await boot(tester);
    expect(find.text('Start focus'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pomodoro-start')));
    await flush(tester);
    expect(find.byKey(const Key('pomodoro-countdown')), findsOneWidget);
    expect(find.text('25:00'), findsOneWidget);
    expect(find.text('Focus'), findsOneWidget);

    await tester.tap(find.byKey(const Key('pomodoro-stop')));
    await flush(tester);
    expect(find.byKey(const Key('pomodoro-countdown')), findsNothing);
    expect(find.text('Start focus'), findsOneWidget);
  });

  testWidgets('Pomodoro: start from a task row and see it in compact mode', (
    tester,
  ) async {
    await boot(tester);
    await typeQuickAdd(tester, 'Write report');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Start a Pomodoro for this task'));
    await flush(tester);
    expect(find.text('Focus · Write report'), findsOneWidget);

    await tester.tap(find.byKey(const Key('enter-compact')));
    await flush(tester);
    expect(find.byKey(const Key('compact-title')), findsOneWidget);
    expect(find.text('Focus · Write report'), findsOneWidget);
    expect(find.text('25:00'), findsOneWidget);

    await tester.tap(find.byKey(const Key('pomodoro-skip')));
    await flush(tester);
    expect(find.text('Short break'), findsOneWidget);
    expect(find.text('05:00'), findsOneWidget);
  });

  testWidgets('Sync dialog: turn on, test, save, see it synced', (
    tester,
  ) async {
    await boot(tester);
    await typeQuickAdd(tester, 'Sync me');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('sync-status')));
    await tester.pumpAndSettle();
    expect(find.text('Local only (sync is off)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('sync-enabled')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('sync-url')))
          .controller!
          .text,
      isEmpty,
      reason: 'no built-in server',
    );
    expect(
      tester
          .widget<ButtonStyleButton>(find.byKey(const Key('sync-test')))
          .enabled,
      isFalse,
      reason: 'needs a URL first',
    );
    await tester.enterText(
      find.byKey(const Key('sync-url')),
      'https://tasks.example.com',
    );
    await tester.enterText(find.byKey(const Key('sync-token')), syncToken);
    await tester.tap(find.byKey(const Key('sync-test')));
    await flush(tester);
    expect(
      find.text('Connected. The server accepted the token.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('sync-save')));
    // A sync pass is many database round trips; pump until it lands.
    for (var i = 0; i < 50 && syncServer.store.lastSeq == 0; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await flush(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );
    expect(
      container.read(syncProvider).phase,
      SyncPhase.idle,
      reason: '${container.read(syncProvider).error}',
    );
    expect(find.byKey(const Key('sync-save')), findsNothing, reason: 'closed');
    expect(
      syncServer.store.pull(since: 0).changes.map((c) => c.row['title']),
      contains('Sync me'),
    );
    await tester.tap(find.byKey(const Key('sync-status')));
    await flush(tester);
    expect(find.text('Synced just now'), findsOneWidget);
  });

  testWidgets('About & updates: version, start with Windows, releases page', (
    tester,
  ) async {
    await boot(tester);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('About & updates…'));
    await flush(tester);

    expect(find.text('Version 0.9.0'), findsOneWidget);
    await tester.tap(find.byKey(const Key('startup-switch')));
    await flush(tester);
    expect(startup.isEnabled, isTrue);

    // No token needed (public repo); the mock GitHub has no releases.
    await tester.tap(find.byKey(const Key('update-check')));
    await flush(tester);
    expect(
      tester.widget<Text>(find.byKey(const Key('update-status'))).data,
      startsWith('No releases published yet'),
    );
    await tester.tap(find.text('Releases page'));
    await flush(tester);
    expect(urls.opened, [releasesPageUrl]);
  });
}
