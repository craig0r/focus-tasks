import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/app.dart';
import 'package:focus_tasks/data/app_services.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/providers/compact_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:material_ui/material_ui.dart';

/// Command-line flags:
/// - `--compact`: start in compact always-on-top mode (e.g. from a desktop
///   shortcut).
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final services = await AppServices.open(
    AppDatabase.open(),
    const SystemClock(),
  );
  final container = ProviderContainer(
    overrides: [servicesProvider.overrideWithValue(services)],
  );
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const FocusTasksApp(),
    ),
  );
  if (args.contains('--compact')) {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(container.read(compactProvider.notifier).enter()),
    );
  }
}
