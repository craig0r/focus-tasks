import 'package:core/core.dart';
import 'package:drift/drift.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/data/db/mappers.dart';
import 'package:focus_tasks/data/repositories/stamper.dart';

/// Synced setting keys.
abstract final class SettingKeys {
  static const theme = 'theme'; // system | light | dark
  static const weekStart = 'week_start'; // ISO weekday, default 7 (Sunday)
  static const defaultListId = 'default_list_id';
}

/// Synced key/value settings (row id = key).
class SettingsRepository {
  new(this._db, this._stamper);

  final AppDatabase _db;
  final Stamper _stamper;

  Stream<String?> watch(String key) =>
      (_db.select(_db.settings)
            ..where((s) => s.id.equals(key) & s.deleted.equals(false)))
          .watchSingleOrNull()
          .map((row) => row?.value);

  Future<String?> get(String key) async =>
      (await (_db.select(_db.settings)
                ..where((s) => s.id.equals(key) & s.deleted.equals(false)))
              .getSingleOrNull())
          ?.value;

  Future<void> set(String key, String value) => _db.transaction(() async {
    final existing = await (_db.select(
      _db.settings,
    )..where((s) => s.id.equals(key))).getSingleOrNull();
    final setting = existing == null
        ? Setting(_stamper.create(id: key), value: value)
        : settingFromRow(existing).copyWith(
            meta: _stamper.touch(settingFromRow(existing).meta, deleted: false),
            value: value,
          );
    await _db.into(_db.settings).insertOnConflictUpdate(settingToRow(setting));
    await _stamper.persist();
  });
}
