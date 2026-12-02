import 'package:core/core.dart';
import 'package:focus_tasks/data/db/database.dart';

/// Issues ids and HLC timestamps for local changes, and persists the HLC
/// state and this device's node id in the unsynced `local_settings` table.
class Stamper {
  new _(this._db, this.clock, this._hlc);

  static const _nodeKey = 'hlc_node_id';
  static const _lastKey = 'hlc_last';

  final AppDatabase _db;
  final Clock clock;
  final HlcGenerator _hlc;

  static Future<Stamper> load(AppDatabase db, Clock clock) async {
    Future<String?> read(String key) async => (await (db.select(
      db.localSettings,
    )..where((t) => t.key.equals(key))).getSingleOrNull())?.value;

    var node = await read(_nodeKey);
    if (node == null) {
      node = newNodeId();
      await db
          .into(db.localSettings)
          .insertOnConflictUpdate(
            LocalSettingsCompanion.insert(key: _nodeKey, value: node),
          );
    }
    final last = await read(_lastKey);
    return Stamper._(
      db,
      clock,
      HlcGenerator(
        node,
        clock: clock,
        last: last == null ? null : Hlc.parse(last),
      ),
    );
  }

  /// Metadata for a brand-new row.
  SyncMeta create({String? id}) => SyncMeta(
    id: id ?? newId(clock: clock),
    createdAt: clock.nowUtc(),
    updatedAt: _hlc.next(),
  );

  /// [meta] with a fresh HLC; optionally changing the tombstone flag.
  SyncMeta touch(SyncMeta meta, {bool? deleted}) =>
      meta.copyWith(updatedAt: _hlc.next(), deleted: deleted);

  /// Advances the local clock past a timestamp received from sync, so later
  /// local edits always sort after it. Throws [ClockDriftException] if
  /// [remote] is too far ahead of this device's clock.
  void observe(Hlc remote) => _hlc.observe(remote);

  /// Persists the latest HLC. Call inside the same transaction as the write.
  Future<void> persist() => _db
      .into(_db.localSettings)
      .insertOnConflictUpdate(
        LocalSettingsCompanion.insert(
          key: _lastKey,
          value: _hlc.last.toString(),
        ),
      );
}
