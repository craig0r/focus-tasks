import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/reminder_providers.dart';
import 'package:focus_tasks/ui/home_page.dart';
import 'package:material_ui/material_ui.dart';

class FocusTasksApp extends ConsumerWidget {
  const new({super.key});

  static const _seed = Color(0xFF2564CF);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keep the reminder service alive for the app's lifetime.
    ref.watch(reminderServiceProvider);
    return MaterialApp(
      title: 'Focus Tasks',
      debugShowCheckedModeBanner: false,
      themeMode: ref.watch(themeModeProvider),
      theme: ThemeData(colorSchemeSeed: _seed),
      darkTheme: ThemeData(colorSchemeSeed: _seed, brightness: Brightness.dark),
      home: const HomePage(),
    );
  }
}
