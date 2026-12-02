import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/app_providers.dart';
import 'package:focus_tasks/providers/compact_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/reminder_providers.dart';
import 'package:focus_tasks/providers/shell_providers.dart';
import 'package:focus_tasks/providers/sync_providers.dart';
import 'package:focus_tasks/ui/compact_view.dart';
import 'package:focus_tasks/ui/home_page.dart';
import 'package:material_ui/material_ui.dart';

class FocusTasksApp extends ConsumerWidget {
  const new({super.key});

  static const _seed = Color(0xFF2564CF);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keep the reminder service alive for the app's lifetime.
    ref
      ..watch(reminderServiceProvider)
      // Tray icon, taskbar progress and close-to-tray.
      ..watch(shellControllerProvider)
      // Background sync (does nothing while sync is off).
      ..watch(syncProvider)
      // Daily update check (only with a GitHub token; see About & updates).
      ..watch(updateProvider);
    // Watching compact mode also registers its global hotkey at startup.
    final compact = ref.watch(compactProvider.select((s) => s.compact));
    return MaterialApp(
      title: 'Focus Tasks',
      debugShowCheckedModeBanner: false,
      themeMode: ref.watch(themeModeProvider),
      theme: ThemeData(colorSchemeSeed: _seed),
      darkTheme: ThemeData(colorSchemeSeed: _seed, brightness: Brightness.dark),
      home: compact ? const CompactView() : const HomePage(),
    );
  }
}
