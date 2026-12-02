import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:sqlite3/sqlite3.dart';

/// Server-side storage for sync (CLAUDE.md §4).
///
/// One generic table holds every synced row as validated JSON, keyed by
/// (table, id), with its HLC, tombstone flag and a global, monotonically
/// increasing `server_seq`. The server never queries individual fields, so
/// this needs no server migration when the client schema grows.
class SyncStore {
  new _(this._db) {
    _db
      ..execute('PRAGMA journal_mode = WAL')
      ..execute('PRAGMA busy_timeout = 5000')
      ..execute('''
        CREATE TABLE IF NOT EXISTS records (
          table_name TEXT NOT NULL,
          id TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          deleted INTEGER NOT NULL DEFAULT 0,
          server_seq INTEGER NOT NULL UNIQUE,
          row_json TEXT NOT NULL,
          PRIMARY KEY (table_name, id)
        )''')
      ..execute(
        'CREATE INDEX IF NOT EXISTS records_server_seq ON records(server_seq)',
      );
    _seq =
        _db
                .select('SELECT COALESCE(MAX(server_seq), 0) AS m FROM records')
                .first['m']
            as int;
  }

  factory open(String path) => SyncStore._(sqlite3.open(path));
  factory inMemory() => SyncStore._(sqlite3.openInMemory());

  static const maxPullLimit = 1000;

  final Database _db;
  late int _seq;

  int get lastSeq => _seq;

  /// Applies [changes] in one transaction. A row is accepted if its HLC is
  /// newer than the stored one (tombstones win ties); re-sending the exact
  /// stored version is accepted idempotently. Everything else is rejected:
  /// `stale`, `invalid` or `clock_drift`.
  PushResponse push(List<SyncChange> changes, {required DateTime now}) {
    final accepted = <Accepted>[];
    final rejected = <Rejected>[];
    _db.execute('BEGIN IMMEDIATE');
    try {
      for (final change in changes) {
        final rawId = change.row['id'];
        final id = rawId is String ? rawId : '?';
        final SyncedRecord record;
        try {
          record = recordFromJson(change.table, change.row);
        } on Object {
          rejected.add(Rejected(id, 'invalid'));
          continue;
        }
        final incoming = record.meta.updatedAt;
        if (incoming.wallMs - now.millisecondsSinceEpoch >
            Hlc.maxDrift.inMilliseconds) {
          rejected.add(Rejected(id, 'clock_drift'));
          continue;
        }

        final existing = _db.select(
          'SELECT updated_at, deleted, server_seq FROM records '
          'WHERE table_name = ? AND id = ?',
          [change.table.wireName, record.id],
        );
        if (existing.isNotEmpty) {
          final stored = Hlc.parse(existing.first['updated_at'] as String);
          final storedDeleted = existing.first['deleted'] == 1;
          if (stored == incoming && storedDeleted == record.meta.deleted) {
            accepted.add(
              Accepted(record.id, existing.first['server_seq'] as int),
            );
            continue;
          }
          if (!shouldApply(
            incoming: incoming,
            incomingDeleted: record.meta.deleted,
            stored: stored,
            storedDeleted: storedDeleted,
          )) {
            rejected.add(Rejected(record.id, 'stale'));
            continue;
          }
        }

        final seq = ++_seq;
        final row = record.toJson()..['server_seq'] = seq;
        _db.execute(
          'INSERT INTO records '
          '(table_name, id, updated_at, deleted, server_seq, row_json) '
          'VALUES (?, ?, ?, ?, ?, ?) '
          'ON CONFLICT(table_name, id) DO UPDATE SET '
          'updated_at = excluded.updated_at, deleted = excluded.deleted, '
          'server_seq = excluded.server_seq, row_json = excluded.row_json',
          [
            change.table.wireName,
            record.id,
            incoming.toString(),
            if (record.meta.deleted) 1 else 0,
            seq,
            jsonEncode(row),
          ],
        );
        accepted.add(Accepted(record.id, seq));
      }
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      _seq =
          _db
                  .select(
                    'SELECT COALESCE(MAX(server_seq), 0) AS m FROM records',
                  )
                  .first['m']
              as int;
      rethrow;
    }
    return PushResponse(accepted: accepted, rejected: rejected);
  }

  /// Rows changed after [since], oldest first, at most [limit].
  PullResponse pull({required int since, int limit = 500}) {
    final n = limit.clamp(1, maxPullLimit);
    final rows = _db.select(
      'SELECT table_name, row_json, server_seq FROM records '
      'WHERE server_seq > ? ORDER BY server_seq LIMIT ?',
      [since, n + 1],
    );
    final page = rows.take(n).toList();
    return PullResponse(
      changes: [
        for (final r in page)
          SyncChange(
            SyncTable.fromWire(r['table_name'] as String),
            (jsonDecode(r['row_json'] as String) as Map)
                .cast<String, Object?>(),
          ),
      ],
      nextSince: page.isEmpty ? since : page.last['server_seq'] as int,
      more: rows.length > n,
    );
  }

  /// Writes a consistent copy (`VACUUM INTO`) to [directory] named for
  /// [now]'s date, keeping the newest [keep] backups.
  File backup(Directory directory, {required DateTime now, int keep = 14}) {
    directory.createSync(recursive: true);
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}';
    final file = File('${directory.path}/focus-tasks-$stamp.db');
    if (file.existsSync()) file.deleteSync();
    _db.execute('VACUUM INTO ?', [file.path]);
    final backups =
        directory
            .listSync()
            .whereType<File>()
            .where((f) => RegExp(r'focus-tasks-\d{8}\.db$').hasMatch(f.path))
            .toList()
          ..sort((a, b) => b.path.compareTo(a.path));
    for (final old in backups.skip(keep)) {
      old.deleteSync();
    }
    return file;
  }

  void close() => _db.close();
}
