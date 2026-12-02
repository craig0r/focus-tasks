import 'package:core/core.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/data/repositories/lists_repository.dart';
import 'package:focus_tasks/data/repositories/local_settings_repository.dart';
import 'package:focus_tasks/data/repositories/pomodoro_repository.dart';
import 'package:focus_tasks/data/repositories/settings_repository.dart';
import 'package:focus_tasks/data/repositories/stamper.dart';
import 'package:focus_tasks/data/repositories/sync_repository.dart';
import 'package:focus_tasks/data/repositories/tasks_repository.dart';

/// Everything that needs async setup before the UI starts.
class AppServices {
  new _(
    this.db,
    this.clock,
    this.tasks,
    this.lists,
    this.settings,
    this.local,
    this.pomodoro,
    this.sync,
  );

  final AppDatabase db;
  final Clock clock;
  final TasksRepository tasks;
  final ListsRepository lists;
  final SettingsRepository settings;
  final LocalSettingsRepository local;
  final PomodoroRepository pomodoro;
  final SyncRepository sync;

  static Future<AppServices> open(AppDatabase db, Clock clock) async {
    final stamper = await Stamper.load(db, clock);
    final services = AppServices._(
      db,
      clock,
      TasksRepository(db, stamper),
      ListsRepository(db, stamper),
      SettingsRepository(db, stamper),
      LocalSettingsRepository(db),
      PomodoroRepository(db, stamper),
      SyncRepository(db, stamper, LocalSettingsRepository(db)),
    );
    await services.ensureDefaultList();
    return services;
  }

  /// To Do always has a "Tasks" list; quick-adds from smart lists land there.
  Future<String> ensureDefaultList() async {
    final lists = await this.lists.allLists();
    final current = await settings.get(SettingKeys.defaultListId);
    if (current != null && lists.any((l) => l.id == current)) return current;
    final target = lists.isNotEmpty
        ? lists.first
        : await this.lists.createList('Tasks');
    await settings.set(SettingKeys.defaultListId, target.id);
    return target.id;
  }
}
