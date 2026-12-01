import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/app.dart';
import 'package:focus_tasks/data/app_services.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:material_ui/material_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final services = await AppServices.open(
    AppDatabase.open(),
    const SystemClock(),
  );
  runApp(
    ProviderScope(
      overrides: [servicesProvider.overrideWithValue(services)],
      child: const FocusTasksApp(),
    ),
  );
}
