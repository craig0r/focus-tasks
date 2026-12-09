import 'dart:ui' show DartPluginRegistrant;

import 'package:core/core.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:focus_tasks/data/app_services.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/services/reminder_notifier.dart';
import 'package:focus_tasks/services/reminder_service.dart';

/// Android runs this in a separate isolate when Complete or Snooze is
/// pressed on a reminder, whether or not the app is open. It opens the
/// database (shared with the UI's isolate if that is running), applies the
/// action and reschedules, so a snoozed reminder goes off again.
@pragma('vm:entry-point')
Future<void> reminderActionInBackground(NotificationResponse response) async {
  final argument = response.actionId;
  if (argument == null || argument.isEmpty) return;
  DartPluginRegistrant.ensureInitialized();
  final services = await AppServices.open(
    AppDatabase.open(),
    const SystemClock(),
  );
  try {
    final notifier = LocalReminderNotifier(background: true);
    await notifier.init((_) {});
    await ReminderService(
      tasks: services.tasks,
      local: services.local,
      clock: services.clock,
      notifier: notifier,
      onOpen: (_) async {},
    ).handleInBackground(argument);
  } finally {
    await services.db.close();
  }
}
