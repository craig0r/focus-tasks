import 'dart:math';

import 'package:core/src/clock.dart';
import 'package:uuid/data.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// A new UUIDv7 (time-ordered) string, using [clock] for the timestamp part.
String newId({Clock clock = const SystemClock()}) =>
    _uuid.v7(config: V7Options(clock.nowUtc().millisecondsSinceEpoch, null));

final _uuidV7Pattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

/// Whether [id] is a lowercase canonical UUIDv7.
bool isUuidV7(String id) => _uuidV7Pattern.hasMatch(id);

/// The millisecond timestamp embedded in a UUIDv7.
int uuidV7Millis(String id) =>
    int.parse(id.replaceAll('-', '').substring(0, 12), radix: 16);

/// A random 16-hex-character node id for the hybrid logical clock.
/// Generate once per install and persist it in device-local settings.
String newNodeId([Random? random]) {
  final r = random ?? Random.secure();
  return List.generate(
    8,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
