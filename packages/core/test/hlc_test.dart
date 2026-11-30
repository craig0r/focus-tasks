import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  group('Hlc', () {
    test('serialises with fixed-width padding and round-trips', () {
      const h = Hlc(1700000000000, 10, 'abc123');
      expect(h.toString(), '001700000000000-000a-abc123');
      expect(Hlc.parse(h.toString()), h);
    });

    test('string order equals compareTo order', () {
      final values = [
        const Hlc(5, 0, 'b'),
        const Hlc(1000000, 0, 'a'),
        const Hlc(5, 255, 'a'),
        const Hlc(5, 0, 'a'),
        const Hlc(5, 16, 'a'),
      ];
      final byCompare = [...values]..sort();
      final byString = [...values]
        ..sort((a, b) => a.toString().compareTo(b.toString()));
      expect(byString, byCompare);
    });

    test('rejects malformed input', () {
      expect(() => Hlc.parse('nope'), throwsFormatException);
      expect(() => Hlc.parse('1-0-a'), throwsFormatException);
    });

    test('send advances to wall time and resets counter', () {
      const h = Hlc(100, 7, 'n');
      expect(h.send(200), const Hlc(200, 0, 'n'));
    });

    test('send increments counter when wall clock has not moved', () {
      const h = Hlc(100, 7, 'n');
      expect(h.send(100), const Hlc(100, 8, 'n'));
      expect(h.send(50), const Hlc(100, 8, 'n'), reason: 'clock went back');
    });

    test('send throws on counter overflow', () {
      const h = Hlc(100, Hlc.maxCounter, 'n');
      expect(() => h.send(100), throwsA(isA<HlcOverflowException>()));
    });

    test('receive takes max of local, remote and wall', () {
      const local = Hlc(100, 3, 'a');
      expect(
        local.receive(const Hlc(100, 9, 'b'), 50),
        const Hlc(100, 10, 'a'),
      );
      expect(
        local.receive(const Hlc(150, 2, 'b'), 120),
        const Hlc(150, 3, 'a'),
      );
      expect(local.receive(const Hlc(90, 2, 'b'), 100), const Hlc(100, 4, 'a'));
      expect(local.receive(const Hlc(90, 2, 'b'), 500), const Hlc(500, 0, 'a'));
    });

    test('receive rejects remote too far in the future', () {
      const local = Hlc(0, 0, 'a');
      final future = Hlc(Hlc.maxDrift.inMilliseconds + 1001, 0, 'b');
      expect(
        () => local.receive(future, 1000),
        throwsA(isA<ClockDriftException>()),
      );
    });
  });

  group('HlcGenerator', () {
    test('is strictly monotonic even when the clock stands still', () {
      final clock = FixedClock(DateTime.utc(2026, 11, 30));
      final gen = HlcGenerator('node', clock: clock);
      final a = gen.next();
      final b = gen.next();
      clock.advance(const Duration(milliseconds: 5));
      final c = gen.next();
      expect(a < b, isTrue);
      expect(b < c, isTrue);
      expect(c.counter, 0);
    });

    test('next after observe is greater than the observed timestamp', () {
      final clock = FixedClock(DateTime.utc(2026, 11, 30));
      final gen = HlcGenerator('a', clock: clock);
      final remote = Hlc(clock.nowUtc().millisecondsSinceEpoch + 10, 4, 'b');
      gen.observe(remote);
      expect(gen.next() > remote, isTrue);
    });
  });
}
