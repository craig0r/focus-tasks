import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/pomodoro_providers.dart';
import 'package:focus_tasks/providers/view_providers.dart';
import 'package:focus_tasks/services/reminder_notifier.dart';
import 'package:focus_tasks/services/reminder_service.dart';
import 'package:window_manager/window_manager.dart';

/// Native notifications; tests override with a fake.
final reminderNotifierProvider = Provider<ReminderNotifier>(
  (ref) => LocalReminderNotifier(),
);

/// Brings the app window to the front; tests override with a no-op.
final focusWindowProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    final window = WindowManager.instance.getCurrent();
    if (window == null) return;
    if (window.isMinimized) window.restore();
    window
      ..show()
      ..focus();
  },
);

/// Running reminder service. Watched by the app root so it lives as long
/// as the app.
final reminderServiceProvider = Provider<ReminderService>((ref) {
  final services = ref.watch(servicesProvider);
  final service = ReminderService(
    tasks: services.tasks,
    local: services.local,
    clock: services.clock,
    notifier: ref.watch(reminderNotifierProvider),
    onOpen: (taskId) async {
      await ref.read(focusWindowProvider)();
      final task = await services.tasks.byId(taskId);
      if (task == null) return;
      ref.read(selectionProvider.notifier).select(ListSelection(task.listId));
      ref.read(selectedTaskIdProvider.notifier).select(taskId);
    },
    onOtherActivation: (argument) =>
        ref.read(pomodoroProvider.notifier).handleActivation(argument),
  );
  unawaited(service.start());
  ref.onDispose(service.dispose);
  return service;
});
