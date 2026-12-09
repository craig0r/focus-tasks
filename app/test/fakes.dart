import 'dart:async';

import 'package:core/core.dart';
import 'package:focus_tasks/services/desktop_shell.dart';
import 'package:focus_tasks/services/platform_services.dart';
import 'package:focus_tasks/services/reminder_notifier.dart';
import 'package:focus_tasks/services/secret_store.dart';
import 'package:focus_tasks/services/window_controller.dart';

/// Records what compact mode does to the window.
class FakeWindow implements WindowController {
  new({this.bounds = const Box(200, 150, 1400, 900), List<Box>? workAreas})
    : workAreas = workAreas ?? [const Box(0, 0, 2560, 1392)];

  @override
  Box bounds;

  @override
  List<Box> workAreas;

  bool compactStyle = false;
  bool alwaysOnTop = false;
  double opacity = 1;
  int focusCount = 0;
  final _changes = StreamController<Box>.broadcast();
  final _focus = StreamController<void>.broadcast();

  void gainFocus() => _focus.add(null);

  @override
  Stream<void> get focusGained => _focus.stream;

  /// Simulates the user dragging the window to [to].
  void userMoves(Box to) {
    bounds = to;
    _changes.add(to);
  }

  @override
  void applyStyle({required bool compact, required bool pinned}) {
    compactStyle = compact;
    alwaysOnTop = compact && pinned;
    if (!compact) opacity = 1;
  }

  @override
  void setAlwaysOnTop({required bool value}) => alwaysOnTop = value;

  @override
  void setOpacity(double value) => opacity = value;

  @override
  void focus() => focusCount++;

  int dragCount = 0;

  @override
  void startDragging() => dragCount++;

  @override
  Stream<Box> get boundsChanges => _changes.stream;

  @override
  void dispose() => unawaited(_changes.close());
}

/// Global shortcuts without the OS. [taken] simulates other apps' hotkeys.
class FakeHotkeys implements GlobalHotkeys {
  final registered = <String, void Function()>{};
  final taken = <String>{};

  @override
  bool isValid(String accelerator) => RegExp(
    r'^((Ctrl|Alt|Shift|Win)\+)+[A-Z0-9]$|^((Ctrl|Alt|Shift)\+)+Space$',
  ).hasMatch(accelerator);

  @override
  bool register(String accelerator, void Function() callback) {
    if (!isValid(accelerator) || taken.contains(accelerator)) return false;
    registered[accelerator] = callback;
    return true;
  }

  @override
  void unregister(String accelerator) => registered.remove(accelerator);

  void press(String accelerator) => registered[accelerator]?.call();
}

/// No native notifications in tests.
class SilentNotifier implements ReminderNotifier {
  @override
  Future<void> init(void Function(String argument) onActivate) async {}
  @override
  Future<void> show(ReminderToast toast) async {}
  @override
  Future<void> cancel(String taskId) async {}
  @override
  bool get schedulesAhead => false;
  @override
  Future<void> schedule(ReminderToast toast, DateTime atUtc) async {}
}

/// Records what would go to the tray/taskbar.
class FakeShell implements DesktopShell {
  ShellCallbacks? callbacks;
  final updates = <ShellState>[];
  bool quitCalled = false;

  ShellState? get last => updates.isEmpty ? null : updates.last;

  @override
  bool hasTray = true;

  @override
  Future<void> init(ShellCallbacks callbacks) async =>
      this.callbacks = callbacks;

  @override
  void update(ShellState state) => updates.add(state);

  @override
  void quit() => quitCalled = true;

  @override
  void dispose() {}
}

/// Records toasts (reminders and Pomodoro).
class RecordingNotifier implements ReminderNotifier {
  final shown = <ReminderToast>[];
  void Function(String)? activate;

  @override
  Future<void> init(void Function(String argument) onActivate) async =>
      activate = onActivate;
  @override
  Future<void> show(ReminderToast toast) async => shown.add(toast);
  @override
  Future<void> cancel(String taskId) async {}
  @override
  bool get schedulesAhead => false;
  @override
  Future<void> schedule(ReminderToast toast, DateTime atUtc) async {}
}

/// In-memory stand-in for Windows Credential Manager.
class FakeSecretStore implements SecretStore {
  final values = <String, String>{};

  /// Simulates Linux with no desktop keyring.
  bool unavailable = false;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String? value) async {
    if (unavailable && value != null && value.isNotEmpty) {
      throw const SecretStoreUnavailable('No desktop keyring');
    }
    if (value == null || value.isEmpty) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

/// Start-with-Windows without touching the registry.
class FakeLaunchAtLogin implements LaunchAtLoginService {
  @override
  bool isSupported = true;

  @override
  bool isEnabled = false;

  @override
  bool setEnabled({required bool enabled}) {
    isEnabled = enabled;
    return true;
  }
}

/// Records URLs instead of opening a browser.
class FakeUrlLauncher implements UrlLauncher {
  final opened = <String>[];

  @override
  bool open(String url) {
    opened.add(url);
    return true;
  }
}
