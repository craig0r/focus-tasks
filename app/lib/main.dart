import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/app.dart';
import 'package:focus_tasks/data/app_services.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/providers/app_providers.dart';
import 'package:focus_tasks/providers/compact_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/reminder_providers.dart';
import 'package:focus_tasks/services/mobile_services.dart';
import 'package:focus_tasks/services/platform_services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nativeapi/nativeapi.dart' as na;

/// Command-line flags:
/// - `--compact`: start in compact always-on-top mode.
/// - `--background`: start hidden in the tray (used for start with Windows;
///   the Windows runner also skips showing the window).
/// - `--enable-autostart` / `--disable-autostart`: installer hooks that
///   turn "start when I sign in" on or off and exit immediately.
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  // Installer hooks: set or clear the startup entry, then exit without
  // showing anything (the window stays hidden until the first frame).
  final desktop = isDesktop;
  for (final (flag, enabled) in [
    ('--enable-autostart', true),
    ('--disable-autostart', false),
  ]) {
    if (desktop && args.contains(flag)) {
      NativeLaunchAtLogin().setEnabled(enabled: enabled);
      exit(0);
    }
  }

  // One running copy: a second launch (Start menu, autostart, shortcut)
  // hands its arguments to the running one and exits. Debug builds use
  // their own lock so `flutter run` works next to an installed copy.
  const lock = kDebugMode ? '$appId.debug' : appId;
  if (desktop &&
      !na.Application.instance.requestSingleInstanceLock(lock, args)) {
    exit(0);
  }

  final options = LaunchOptions.fromArgs(args);
  final services = await AppServices.open(
    AppDatabase.open(),
    const SystemClock(),
  );
  final container = ProviderContainer(
    overrides: [
      servicesProvider.overrideWithValue(services),
      launchOptionsProvider.overrideWithValue(options),
    ],
  );

  if (desktop) _listenForSecondInstance(container);

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const FocusTasksApp(),
    ),
  );
  if (desktop && options.compact) {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(container.read(compactProvider.notifier).enter()),
    );
  }
}

/// A second launch forwards its arguments here: focus, and enter compact
/// mode if asked.
void _listenForSecondInstance(ProviderContainer container) {
  na.Application.instance.addListener((event) {
    if (event is! na.ApplicationSecondInstanceEvent) return;
    unawaited(() async {
      if (event.arguments.contains('--compact')) {
        await container.read(compactProvider.notifier).enter();
      }
      await container.read(focusWindowProvider)();
    }());
  });
}
