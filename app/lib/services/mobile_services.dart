import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:focus_tasks/services/desktop_shell.dart';
import 'package:focus_tasks/services/platform_services.dart';
import 'package:focus_tasks/services/window_controller.dart';

/// Windows, Linux and macOS: a resizable window, tray and global hotkeys.
/// Android (and later iOS) get the stand-ins below instead.
bool get isDesktop =>
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;

/// Phones have no movable window. The only part that matters is
/// [focusGained], which fires when the app comes back to the foreground
/// (a sync trigger, like window focus on desktop).
class MobileWindowController implements WindowController {
  new() {
    _lifecycle = AppLifecycleListener(onResume: () => _focus.add(null));
  }

  late final AppLifecycleListener _lifecycle;
  final _focus = StreamController<void>.broadcast();

  @override
  Box bounds = const Box(0, 0, 0, 0);

  @override
  List<Box> get workAreas => const [];

  @override
  void applyStyle({required bool compact, required bool pinned}) {}

  @override
  void setAlwaysOnTop({required bool value}) {}

  @override
  void setOpacity(double value) {}

  @override
  void focus() {}

  @override
  void startDragging() {}

  @override
  Stream<Box> get boundsChanges => const Stream.empty();

  @override
  Stream<void> get focusGained => _focus.stream;

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_focus.close());
  }
}

/// No system-wide shortcuts on phones.
class NoGlobalHotkeys implements GlobalHotkeys {
  @override
  bool isValid(String accelerator) => false;

  @override
  bool register(String accelerator, void Function() callback) => false;

  @override
  void unregister(String accelerator) {}
}

/// No tray or taskbar on phones. [quit] closes the activity.
class MobileShell implements DesktopShell {
  @override
  Future<void> init(ShellCallbacks callbacks) async {}

  @override
  void update(ShellState state) {}

  @override
  bool get hasTray => false;

  @override
  void quit() => unawaited(SystemNavigator.pop());

  @override
  void dispose() {}
}

/// Android has no "start when I sign in" for ordinary apps.
class NoLaunchAtLogin implements LaunchAtLoginService {
  @override
  bool get isSupported => false;

  @override
  bool get isEnabled => false;

  @override
  bool setEnabled({required bool enabled}) => false;
}
