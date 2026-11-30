import 'package:core/src/hlc.dart';
import 'package:core/src/models/synced_record.dart';

/// Version string reported by `GET /health` and checked by clients.
const protocolVersion = '1';

/// Record-level last-write-wins (CLAUDE.md §4).
///
/// Apply [incoming] over [stored] iff its HLC is newer; on an exact tie a
/// tombstone wins.
bool shouldApply({
  required Hlc incoming,
  required bool incomingDeleted,
  required Hlc? stored,
  required bool storedDeleted,
}) {
  if (stored == null) return true;
  final cmp = incoming.compareTo(stored);
  if (cmp != 0) return cmp > 0;
  return incomingDeleted && !storedDeleted;
}

final class SyncChange {
  const new(this.table, this.row);

  factory fromRecord(SyncedRecord record) =>
      SyncChange(record.table, record.toJson());

  factory fromJson(Map<String, Object?> json) => SyncChange(
    SyncTable.fromWire(JsonReader(json).string('table')),
    (json['row']! as Map).cast<String, Object?>(),
  );

  final SyncTable table;
  final Map<String, Object?> row;

  Map<String, Object?> toJson() => {'table': table.wireName, 'row': row};
}

List<SyncChange> _changes(Object? list) => (list! as List)
    .map((e) => SyncChange.fromJson((e as Map).cast<String, Object?>()))
    .toList();

final class HealthResponse {
  const new({required this.version, this.ok = true});

  factory fromJson(Map<String, Object?> json) {
    final r = JsonReader(json);
    return HealthResponse(
      ok: r.boolOr('ok', defaultValue: false),
      version: r.string('version'),
    );
  }

  final bool ok;
  final String version;

  Map<String, Object?> toJson() => {'ok': ok, 'version': version};
}

/// Response to `GET /sync?since=&limit=`.
final class PullResponse {
  const new({
    required this.changes,
    required this.nextSince,
    required this.more,
  });

  factory fromJson(Map<String, Object?> json) {
    final r = JsonReader(json);
    return PullResponse(
      changes: _changes(json['changes']),
      nextSince: r.integer('next_since'),
      more: r.boolOr('more', defaultValue: false),
    );
  }

  final List<SyncChange> changes;
  final int nextSince;
  final bool more;

  Map<String, Object?> toJson() => {
    'changes': [for (final c in changes) c.toJson()],
    'next_since': nextSince,
    'more': more,
  };
}

/// Body of `POST /sync`.
final class PushRequest {
  const new(this.changes);

  factory fromJson(Map<String, Object?> json) =>
      PushRequest(_changes(json['changes']));

  final List<SyncChange> changes;

  Map<String, Object?> toJson() => {
    'changes': [for (final c in changes) c.toJson()],
  };
}

final class Accepted {
  const new(this.id, this.serverSeq);
  final String id;
  final int serverSeq;
  Map<String, Object?> toJson() => {'id': id, 'server_seq': serverSeq};
}

final class Rejected {
  const new(this.id, this.reason);
  final String id;
  final String reason;
  Map<String, Object?> toJson() => {'id': id, 'reason': reason};
}

/// Response to `POST /sync`.
final class PushResponse {
  const new({required this.accepted, required this.rejected});

  factory fromJson(Map<String, Object?> json) => PushResponse(
    accepted: [
      for (final e in json['accepted']! as List)
        Accepted(
          JsonReader((e as Map).cast()).string('id'),
          JsonReader(e.cast()).integer('server_seq'),
        ),
    ],
    rejected: [
      for (final e in json['rejected']! as List)
        Rejected(
          JsonReader((e as Map).cast()).string('id'),
          JsonReader(e.cast()).string('reason'),
        ),
    ],
  );

  final List<Accepted> accepted;
  final List<Rejected> rejected;

  Map<String, Object?> toJson() => {
    'accepted': [for (final a in accepted) a.toJson()],
    'rejected': [for (final r in rejected) r.toJson()],
  };
}
