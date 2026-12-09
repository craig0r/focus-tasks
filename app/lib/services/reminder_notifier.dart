import 'dart:async';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// What a reminder toast shows. [actions] maps button labels to the
/// activation argument passed back when pressed.
final class ReminderToast {
  const new({
    required this.taskId,
    required this.title,
    required this.body,
    required this.openArgument,
    required this.actions,
  });

  final String taskId;
  final String title;
  final String body;
  final String openArgument;
  final Map<String, String> actions;
}

/// Shows and clears native reminder notifications. The fake in tests
/// records calls instead.
abstract interface class ReminderNotifier {
  /// [onActivate] receives the argument of a clicked toast or button,
  /// including one that launched the app.
  Future<void> init(void Function(String argument) onActivate);
  Future<void> show(ReminderToast toast);
  Future<void> cancel(String taskId);
}

/// Stable 31-bit notification id for a task id (FNV-1a).
int notificationId(String taskId) {
  var hash = 0x811c9dc5;
  for (final unit in taskId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash & 0x7fffffff;
}

/// `flutter_local_notifications`: Windows toasts and Linux (freedesktop)
/// notifications.
class LocalReminderNotifier implements ReminderNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();

  static const _windows = WindowsInitializationSettings(
    appName: 'Focus Tasks',
    appUserModelId: 'dev.focustasks.FocusTasks',
    guid: '6d1a3c52-8f0e-4b6e-9a57-2f4c1d8e7b30',
  );

  @override
  Future<void> init(void Function(String argument) onActivate) async {
    void handle(NotificationResponse r) {
      final arg = r.actionId?.isNotEmpty ?? false ? r.actionId : r.payload;
      if (arg != null && arg.isNotEmpty) onActivate(arg);
    }

    await _plugin.initialize(
      settings: const InitializationSettings(
        windows: _windows,
        linux: LinuxInitializationSettings(defaultActionName: 'Open'),
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
      onDidReceiveNotificationResponse: handle,
    );
    if (Platform.isAndroid) {
      // Android 13+ asks the user once; a refusal just means no toasts.
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
    }
    // Linux has no "launched by a notification" (and the plugin doesn't
    // implement the call there).
    if (Platform.isLinux) return;
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if ((launch?.didNotificationLaunchApp ?? false) &&
        launch?.notificationResponse != null) {
      handle(launch!.notificationResponse!);
    }
  }

  @override
  Future<void> show(ReminderToast toast) => _plugin.show(
    id: notificationId(toast.taskId),
    title: toast.title,
    body: toast.body,
    payload: toast.openArgument,
    notificationDetails: NotificationDetails(
      windows: WindowsNotificationDetails(
        scenario: WindowsNotificationScenario.reminder,
        actions: [
          for (final MapEntry(key: label, value: argument)
              in toast.actions.entries)
            WindowsAction(content: label, arguments: argument),
        ],
      ),
      linux: LinuxNotificationDetails(
        actions: [
          for (final MapEntry(key: label, value: argument)
              in toast.actions.entries)
            LinuxNotificationAction(key: argument, label: label),
        ],
      ),
      android: AndroidNotificationDetails(
        'reminders',
        'Reminders',
        channelDescription: 'Task reminders and Pomodoro session ends',
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.reminder,
        actions: [
          for (final MapEntry(key: label, value: argument)
              in toast.actions.entries)
            AndroidNotificationAction(
              argument,
              label,
              showsUserInterface: true,
            ),
        ],
      ),
    ),
  );

  @override
  Future<void> cancel(String taskId) =>
      _plugin.cancel(id: notificationId(taskId));
}
