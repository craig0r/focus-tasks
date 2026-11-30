import 'dart:math' as math;

import 'package:core/src/clock.dart';
import 'package:meta/meta.dart';

/// Thrown when a remote timestamp is too far ahead of local wall time.
final class ClockDriftException implements Exception {
  const new(this.driftMs);
  final int driftMs;

  @override
  String toString() => 'ClockDriftException: remote is ${driftMs}ms ahead';
}

/// Thrown when the logical counter would overflow.
final class HlcOverflowException implements Exception {
  const new();

  @override
  String toString() => 'HlcOverflowException: counter exceeded';
}

/// Hybrid Logical Clock timestamp.
///
/// Serialised as `<wall-ms>-<counter>-<node-id>`, with wall-ms zero-padded to
/// 15 decimal digits and counter to 4 hex digits, so string order equals
/// [compareTo] order. That lets SQL compare `updated_at` strings directly.
@immutable
final class Hlc implements Comparable<Hlc> {
  const new(this.wallMs, this.counter, this.nodeId)
    : assert(wallMs >= 0, 'wallMs must be non-negative'),
      assert(counter >= 0 && counter <= maxCounter, 'counter out of range');

  /// The smallest timestamp for [nodeId].
  const new zero(String nodeId) : this(0, 0, nodeId);

  factory parse(String value) {
    final match = _pattern.firstMatch(value);
    if (match == null) {
      throw FormatException('Invalid HLC', value);
    }
    return Hlc(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!, radix: 16),
      match.group(3)!,
    );
  }

  static const maxCounter = 0xFFFF;

  /// Maximum tolerated amount a remote clock may be ahead of ours.
  static const maxDrift = Duration(minutes: 1);

  static final _pattern = RegExp(r'^(\d{15})-([0-9a-f]{4})-([0-9A-Za-z]+)$');

  final int wallMs;
  final int counter;
  final String nodeId;

  /// Timestamp for a local event (send), given current wall time [nowMs].
  Hlc send(int nowMs) {
    final wall = math.max(wallMs, nowMs);
    final next = wall == wallMs ? counter + 1 : 0;
    if (next > maxCounter) throw const HlcOverflowException();
    return Hlc(wall, next, nodeId);
  }

  /// Timestamp after observing [remote], given current wall time [nowMs].
  /// The result keeps this clock's [nodeId].
  Hlc receive(Hlc remote, int nowMs) {
    final drift = remote.wallMs - nowMs;
    if (drift > maxDrift.inMilliseconds) throw ClockDriftException(drift);

    final wall = math.max(math.max(wallMs, remote.wallMs), nowMs);
    final int next;
    if (wall == wallMs && wall == remote.wallMs) {
      next = math.max(counter, remote.counter) + 1;
    } else if (wall == wallMs) {
      next = counter + 1;
    } else if (wall == remote.wallMs) {
      next = remote.counter + 1;
    } else {
      next = 0;
    }
    if (next > maxCounter) throw const HlcOverflowException();
    return Hlc(wall, next, nodeId);
  }

  @override
  int compareTo(Hlc other) {
    final byWall = wallMs.compareTo(other.wallMs);
    if (byWall != 0) return byWall;
    final byCounter = counter.compareTo(other.counter);
    if (byCounter != 0) return byCounter;
    return nodeId.compareTo(other.nodeId);
  }

  bool operator >(Hlc other) => compareTo(other) > 0;
  bool operator <(Hlc other) => compareTo(other) < 0;

  @override
  bool operator ==(Object other) =>
      other is Hlc &&
      other.wallMs == wallMs &&
      other.counter == counter &&
      other.nodeId == nodeId;

  @override
  int get hashCode => Object.hash(wallMs, counter, nodeId);

  @override
  String toString() =>
      '${wallMs.toString().padLeft(15, '0')}-'
      '${counter.toRadixString(16).padLeft(4, '0')}-$nodeId';
}

/// Stateful HLC source for one device. Persist [last] across restarts.
final class HlcGenerator {
  new(String nodeId, {this._clock = const SystemClock(), Hlc? last})
    : _last = last ?? Hlc.zero(nodeId);

  final Clock _clock;
  Hlc _last;

  Hlc get last => _last;

  /// Timestamp for a local change.
  Hlc next() => _last = _last.send(_clock.nowUtc().millisecondsSinceEpoch);

  /// Advance past a timestamp received from sync.
  void observe(Hlc remote) =>
      _last = _last.receive(remote, _clock.nowUtc().millisecondsSinceEpoch);
}
