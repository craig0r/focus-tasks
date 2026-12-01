import 'package:core/core.dart';
import 'package:test/test.dart';

// A 2560x1440 primary (taskbar 48 px) and a 1920x1080 secondary to its right.
const primary = Box(0, 0, 2560, 1392);
const secondary = Box(2560, 0, 1920, 1032);
const List<Box> both = [primary, secondary];

void main() {
  group('Box', () {
    test('round-trips through toString/tryParse', () {
      const b = Box(10, 20.5, 320, 480);
      expect(b.toString(), '10,20.5,320,480');
      expect(Box.tryParse(b.toString()), b);
    });

    test('rejects malformed text', () {
      expect(Box.tryParse(null), isNull);
      expect(Box.tryParse('1,2,3'), isNull);
      expect(Box.tryParse('a,b,c,d'), isNull);
    });
  });

  test('displayConfigKey is order-independent and distinguishes layouts', () {
    expect(displayConfigKey(both), displayConfigKey(both.reversed));
    expect(displayConfigKey(both), '2560x1392@0,0|1920x1032@2560,0');
    expect(displayConfigKey([primary]), isNot(displayConfigKey(both)));
  });

  test('default compact box sits in the bottom-right corner', () {
    expect(defaultCompactBox(primary), const Box(2224, 896, 320, 480));
  });

  group('workAreaFor', () {
    test('uses the display containing the centre', () {
      expect(workAreaFor(const Box(3000, 100, 320, 480), both), secondary);
    });
    test('falls back to most overlap, then primary', () {
      expect(workAreaFor(const Box(2500, 1300, 320, 480), both), primary);
      expect(workAreaFor(const Box(9000, 9000, 320, 480), both), primary);
    });
  });

  group('clampToDisplays', () {
    test('leaves an on-screen window alone', () {
      const b = Box(100, 100, 320, 480);
      expect(clampToDisplays(b, both), b);
    });

    test('pulls a window back inside its display', () {
      expect(
        clampToDisplays(const Box(2400, 1200, 320, 480), both),
        const Box(2240, 912, 320, 480),
      );
    });

    test('a window on a disconnected monitor moves to the primary', () {
      const onSecondary = Box(3800, 500, 320, 480);
      expect(
        clampToDisplays(onSecondary, [primary]),
        const Box(2240, 500, 320, 480),
      );
    });

    test('shrinks a window larger than the display', () {
      expect(
        clampToDisplays(const Box(0, 0, 4000, 3000), [secondary]),
        secondary,
      );
    });
  });

  group('snapToEdges', () {
    test('snaps to a corner within the threshold', () {
      expect(
        snapToEdges(const Box(2230, 900, 320, 480), primary),
        const Box(2240, 912, 320, 480),
      );
      expect(
        snapToEdges(const Box(12, 20, 320, 480), primary),
        const Box(0, 0, 320, 480),
      );
    });

    test('leaves a window away from edges where it is', () {
      const b = Box(500, 500, 320, 480);
      expect(snapToEdges(b, primary), b);
    });

    test('snaps each axis independently', () {
      expect(
        snapToEdges(const Box(10, 500, 320, 480), primary),
        const Box(0, 500, 320, 480),
      );
    });
  });

  group('placeCompactWindow', () {
    test('defaults to the primary corner', () {
      expect(placeCompactWindow(workAreas: both), defaultCompactBox(primary));
    });
    test('restores a saved box, kept on-screen', () {
      expect(
        placeCompactWindow(
          workAreas: both,
          saved: const Box(3000, 100, 320, 480),
        ),
        const Box(3000, 100, 320, 480),
      );
      expect(
        placeCompactWindow(
          workAreas: [primary],
          saved: const Box(3000, 100, 320, 480),
        ),
        const Box(2240, 100, 320, 480),
      );
    });
  });
}
