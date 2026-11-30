import 'package:core/src/hlc.dart';
import 'package:core/src/local_date.dart';

/// Every synced table. [wireName] is the table name used in SQL and sync JSON.
enum SyncTable {
  listGroups('list_groups'),
  lists('lists'),
  tasks('tasks'),
  steps('steps'),
  attachments('attachments'),
  pomodoroSessions('pomodoro_sessions'),
  settings('settings');

  new(this.wireName);
  final String wireName;

  static SyncTable fromWire(String name) => values.firstWhere(
    (t) => t.wireName == name,
    orElse: () => throw FormatException('Unknown table', name),
  );
}

/// Sync columns shared by every synced row.
///
/// The client-only `dirty` flag is deliberately absent: it lives in the app's
/// drift tables and never crosses the wire.
final class SyncMeta {
  const new({
    required this.id,
    required this.createdAt,
    required this.updatedAt,
    this.deleted = false,
    this.serverSeq,
  });

  factory fromJson(Map<String, Object?> json) {
    final r = JsonReader(json);
    return SyncMeta(
      id: r.string('id'),
      createdAt: r.utc('created_at'),
      updatedAt: Hlc.parse(r.string('updated_at')),
      deleted: r.boolOr('deleted', defaultValue: false),
      serverSeq: r.intOrNull('server_seq'),
    );
  }

  final String id;
  final DateTime createdAt;
  final Hlc updatedAt;
  final bool deleted;
  final int? serverSeq;

  SyncMeta copyWith({Hlc? updatedAt, bool? deleted, int? serverSeq}) =>
      SyncMeta(
        id: id,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deleted: deleted ?? this.deleted,
        serverSeq: serverSeq ?? this.serverSeq,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'created_at': utcString(createdAt),
    'updated_at': updatedAt.toString(),
    'deleted': deleted,
    'server_seq': serverSeq,
  };
}

/// Base for every synced model.
abstract base class SyncedRecord {
  const new(this.meta);

  final SyncMeta meta;

  String get id => meta.id;
  SyncTable get table;

  /// Table-specific fields, snake_case keys matching DB columns.
  Map<String, Object?> fieldsToJson();

  Map<String, Object?> toJson() => {...meta.toJson(), ...fieldsToJson()};
}

String utcString(DateTime t) => t.toUtc().toIso8601String();

/// Small typed accessor for decoding JSON maps with clear errors.
final class JsonReader {
  const new(this.json);
  final Map<String, Object?> json;

  T _get<T>(String key) {
    final value = json[key];
    if (value is T) return value;
    throw FormatException('Field "$key" expected $T, got ${value.runtimeType}');
  }

  String string(String key) => _get<String>(key);
  String? stringOrNull(String key) => _get<String?>(key);
  int integer(String key) => _get<num>(key).toInt();
  int? intOrNull(String key) => _get<num?>(key)?.toInt();
  double real(String key) => _get<num>(key).toDouble();

  bool boolOr(String key, {required bool defaultValue}) {
    final value = json[key];
    return switch (value) {
      null => defaultValue,
      final bool b => b,
      final num n => n != 0,
      _ => throw FormatException('Field "$key" expected bool, got $value'),
    };
  }

  DateTime utc(String key) => DateTime.parse(string(key)).toUtc();
  DateTime? utcOrNull(String key) {
    final s = stringOrNull(key);
    return s == null ? null : DateTime.parse(s).toUtc();
  }

  LocalDate? dateOrNull(String key) {
    final s = stringOrNull(key);
    return s == null ? null : LocalDate.parse(s);
  }

  T enumValue<T extends Enum>(String key, List<T> values) {
    final s = string(key);
    return values.firstWhere(
      (v) => v.name == s,
      orElse: () => throw FormatException('Field "$key" unknown value', s),
    );
  }
}
