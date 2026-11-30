/// The single source of "now" for all app, server and core code.
///
/// Never call `DateTime.now()` directly outside [SystemClock]; inject a
/// [Clock] so tests can freeze time. Time-zone awareness (America/Toronto
/// local dates, DST) is added alongside the NL parser in Milestone 2.
abstract interface class Clock {
  /// Current instant in UTC.
  DateTime nowUtc();
}

/// Real wall-clock time.
final class SystemClock implements Clock {
  const new();

  @override
  DateTime nowUtc() => DateTime.now().toUtc();
}

/// A controllable clock for tests.
final class FixedClock implements Clock {
  new(DateTime now) : _now = now.toUtc();

  DateTime _now;

  @override
  DateTime nowUtc() => _now;

  void set(DateTime now) => _now = now.toUtc();

  void advance(Duration by) => _now = _now.add(by);
}
