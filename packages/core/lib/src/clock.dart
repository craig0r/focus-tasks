import 'package:core/src/local_date.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Default zone for the owner (CLAUDE.md: America/Toronto).
const defaultZone = 'America/Toronto';

var _tzLoaded = false;

/// Looks up an IANA zone, loading the embedded tz database on first use.
tz.Location timeZone(String name) {
  if (!_tzLoaded) {
    tzdata.initializeTimeZones();
    _tzLoaded = true;
  }
  return tz.getLocation(name);
}

/// The single source of "now" for all app, server and core code.
///
/// Never call `DateTime.now()` directly outside [SystemClock]; inject a
/// [Clock] so tests can freeze both the instant and the time zone.
abstract interface class Clock {
  /// Current instant in UTC.
  DateTime nowUtc();

  /// The user's time zone. "Today", due dates and reminder wall times are
  /// all interpreted in this zone.
  tz.Location get location;
}

extension ClockLocal on Clock {
  /// Current wall time in [Clock.location].
  tz.TZDateTime nowLocal() => tz.TZDateTime.from(nowUtc(), location);

  /// Today's calendar date in [Clock.location].
  LocalDate today() => LocalDate.fromDateTime(nowLocal());

  /// [instant] as wall time in [Clock.location] (for display).
  DateTime localTime(DateTime instant) => tz.TZDateTime.from(instant, location);

  /// The UTC instant of wall time [hour]:[minute] on [date] in
  /// [Clock.location]. Nonexistent times (spring-forward gap) resolve as the
  /// tz database does: shifted forward by the gap.
  ///
  /// Returns a plain UTC [DateTime] (not a `TZDateTime`), so it compares
  /// equal to the same instant read back from storage.
  DateTime atLocal(LocalDate date, int hour, [int minute = 0]) =>
      DateTime.fromMillisecondsSinceEpoch(
        tz.TZDateTime(
          location,
          date.year,
          date.month,
          date.day,
          hour,
          minute,
        ).millisecondsSinceEpoch,
        isUtc: true,
      );
}

/// Real wall-clock time in a fixed zone (the app passes the user's setting).
final class SystemClock implements Clock {
  const new([this.zoneName = defaultZone]);

  final String zoneName;

  @override
  DateTime nowUtc() => DateTime.now().toUtc();

  @override
  tz.Location get location => timeZone(zoneName);
}

/// A controllable clock for tests.
final class FixedClock implements Clock {
  new(DateTime now, {String zone = defaultZone})
    : _now = _plainUtc(now),
      location = timeZone(zone);

  /// Frozen at wall time [year]-[month]-[day] [hour]:[minute] in [zone].
  factory local(
    int year,
    int month,
    int day, [
    int hour = 0,
    int minute = 0,
    String zone = defaultZone,
  ]) => FixedClock(
    tz.TZDateTime(timeZone(zone), year, month, day, hour, minute),
    zone: zone,
  );

  DateTime _now;

  @override
  final tz.Location location;

  @override
  DateTime nowUtc() => _now;

  void set(DateTime now) => _now = _plainUtc(now);

  void advance(Duration by) => _now = _now.add(by);

  /// A plain UTC [DateTime], even when given a `TZDateTime` (whose `==`
  /// only matches other `TZDateTime`s), so "now" compares equal to the same
  /// instant read back from storage.
  static DateTime _plainUtc(DateTime t) => DateTime.fromMicrosecondsSinceEpoch(
    t.microsecondsSinceEpoch,
    isUtc: true,
  );
}
