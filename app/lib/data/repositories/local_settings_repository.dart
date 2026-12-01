import 'package:focus_tasks/data/db/database.dart';

/// Device-local key/value store (never synced): window geometry, which
/// reminders already fired on this device, etc.
class LocalSettingsRepository {
  new(this._db);

  final AppDatabase _db;

  Future<String?> get(String key) async => (await (_db.select(
    _db.localSettings,
  )..where((t) => t.key.equals(key))).getSingleOrNull())?.value;

  Future<void> set(String key, String value) => _db
      .into(_db.localSettings)
      .insertOnConflictUpdate(
        LocalSettingsCompanion.insert(key: key, value: value),
      );
}
