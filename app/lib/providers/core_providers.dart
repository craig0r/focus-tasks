import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:focus_tasks/data/app_services.dart';
import 'package:focus_tasks/data/repositories/lists_repository.dart';
import 'package:focus_tasks/data/repositories/settings_repository.dart';
import 'package:focus_tasks/data/repositories/tasks_repository.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

/// Opened in `main` (or a test) and injected with an override.
final servicesProvider = Provider<AppServices>(
  (ref) => throw UnimplementedError('servicesProvider must be overridden'),
);

/// The one clock the app reads.
final clockProvider = Provider<Clock>(
  (ref) => ref.watch(servicesProvider).clock,
);

final tasksRepoProvider = Provider<TasksRepository>(
  (ref) => ref.watch(servicesProvider).tasks,
);
final listsRepoProvider = Provider<ListsRepository>(
  (ref) => ref.watch(servicesProvider).lists,
);
final settingsRepoProvider = Provider<SettingsRepository>(
  (ref) => ref.watch(servicesProvider).settings,
);

/// Today's local date; ticks over at midnight (checked every 30 s).
final todayProvider = StreamProvider<LocalDate>((ref) {
  final clock = ref.watch(clockProvider);
  final controller = StreamController<LocalDate>();
  var last = clock.today();
  controller.add(last);
  final timer = Timer.periodic(const Duration(seconds: 30), (_) {
    final now = clock.today();
    if (now != last) controller.add(last = now);
  });
  ref.onDispose(() {
    timer.cancel();
    unawaited(controller.close());
  });
  return controller.stream;
});

/// [todayProvider] with a synchronous fallback for the first frame.
final todayValueProvider = Provider<LocalDate>(
  (ref) => ref.watch(todayProvider).value ?? ref.watch(clockProvider).today(),
);

final StreamProviderFamily<String?, String> _settingProvider =
    StreamProvider.family<String?, String>(
      (ref, key) => ref.watch(settingsRepoProvider).watch(key),
    );

String? setting(Ref ref, String key) => ref.watch(_settingProvider(key)).value;

final weekStartProvider = Provider<int>(
  (ref) =>
      int.tryParse(setting(ref, SettingKeys.weekStart) ?? '') ??
      DateTime.sunday,
);

final themeModeProvider = Provider<ThemeMode>(
  (ref) => switch (setting(ref, SettingKeys.theme)) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  },
);

final defaultListIdProvider = Provider<String?>(
  (ref) => setting(ref, SettingKeys.defaultListId),
);

/// Per-view display options for smart lists (synced settings).
final ProviderFamily<SortMode, SmartList> smartSortModeProvider =
    Provider.family<SortMode, SmartList>(
      (ref, list) =>
          SortMode.values.asNameMap()[setting(ref, 'sort_mode.${list.name}')] ??
          SortMode.manual,
    );

final ProviderFamily<bool, SmartList> smartShowCompletedProvider =
    Provider.family<bool, SmartList>(
      (ref, list) => setting(ref, 'show_completed.${list.name}') != 'false',
    );

final groupsProvider = StreamProvider<List<ListGroup>>(
  (ref) => ref.watch(listsRepoProvider).watchGroups(),
);

final listsProvider = StreamProvider<List<TaskList>>(
  (ref) => ref.watch(listsRepoProvider).watchLists(),
);

final listsByIdProvider = Provider<Map<String, TaskList>>(
  (ref) => {
    for (final l in ref.watch(listsProvider).value ?? const <TaskList>[])
      l.id: l,
  },
);

final tasksProvider = StreamProvider<List<Task>>(
  (ref) => ref.watch(tasksRepoProvider).watchAll(),
);

final stepsByTaskProvider = StreamProvider<Map<String, List<Step>>>(
  (ref) => ref.watch(tasksRepoProvider).watchAllSteps(),
);
