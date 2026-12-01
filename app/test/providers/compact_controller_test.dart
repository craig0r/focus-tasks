import 'package:core/core.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focus_tasks/data/app_services.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/providers/compact_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/view_providers.dart';

import '../fakes.dart';

const primary = Box(0, 0, 2560, 1392);
const secondary = Box(2560, 0, 2560, 1392);

Future<void> idle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Waits past the move-settle debounce.
Future<void> settle() => Future<void>.delayed(
  CompactController.settleDelay + const Duration(milliseconds: 150),
);

void main() {
  late AppDatabase db;
  late AppServices services;
  late FakeWindow window;
  late FakeHotkeys hotkeys;
  late ProviderContainer container;

  ProviderContainer newContainer() {
    final c = ProviderContainer(
      overrides: [
        servicesProvider.overrideWithValue(services),
        windowControllerProvider.overrideWithValue(window),
        globalHotkeysProvider.overrideWithValue(hotkeys),
      ],
    )..listen(compactProvider, (_, _) {});
    return c;
  }

  CompactController controller() => container.read(compactProvider.notifier);
  CompactState state() => container.read(compactProvider);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    services = await AppServices.open(db, FixedClock.local(2026, 12, 2, 10));
    window = FakeWindow(workAreas: [primary, secondary]);
    hotkeys = FakeHotkeys();
    container = newContainer();
    await idle();
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test(
    'enter: frameless, pinned, default bottom-right of the primary',
    () async {
      await controller().enter();
      expect(state().compact, isTrue);
      expect(window.compactStyle, isTrue);
      expect(window.alwaysOnTop, isTrue, reason: 'pinned by default');
      expect(window.bounds, defaultCompactBox(primary));
    },
  );

  test('exit restores the normal window where it was', () async {
    const normal = Box(200, 150, 1400, 900);
    await controller().enter();
    await controller().exit();
    expect(state().compact, isFalse);
    expect(window.compactStyle, isFalse);
    expect(window.alwaysOnTop, isFalse);
    expect(window.bounds, normal);
    expect(window.focusCount, 1);
  });

  test('moving snaps to a near corner and is remembered', () async {
    await controller().enter();
    window.userMoves(const Box(2900, 15, 320, 480)); // near top of secondary
    await settle();
    expect(window.bounds, const Box(2900, 0, 320, 480), reason: 'snapped');

    await controller().exit();
    await controller().enter();
    expect(window.bounds, const Box(2900, 0, 320, 480), reason: 'remembered');
  });

  test(
    'position is per monitor arrangement; a lost monitor falls back',
    () async {
      await controller().enter();
      window.userMoves(const Box(3000, 400, 320, 480));
      await settle();
      await controller().exit();

      // Undock: only the primary remains. No saved spot for this layout yet.
      window.workAreas = [primary];
      await controller().enter();
      expect(window.bounds, defaultCompactBox(primary));
      await controller().exit();

      // Re-dock: the dual-monitor spot comes back.
      window.workAreas = [primary, secondary];
      await controller().enter();
      expect(window.bounds, const Box(3000, 400, 320, 480));
    },
  );

  test('a window dragged off-screen is pulled back on', () async {
    await controller().enter();
    // Mostly past the secondary's bottom-right corner.
    window.userMoves(const Box(5000, 1300, 320, 480));
    await settle();
    expect(window.bounds, const Box(4800, 912, 320, 480));
  });

  test('pin and opacity apply live and persist', () async {
    await controller().enter();
    await controller().setPinned(pinned: false);
    expect(window.alwaysOnTop, isFalse);
    await controller().setOpacity(0.1);
    expect(window.opacity, 0.3, reason: 'clamped so it never vanishes');
    await controller().setOpacity(0.8);
    expect(window.opacity, 0.8);

    container.dispose();
    container = newContainer();
    await idle();
    expect(state().pinned, isFalse);
    expect(state().opacity, 0.8);
  });

  test('the global hotkey toggles compact mode', () async {
    expect(state().hotkeyRegistered, isTrue);
    expect(hotkeys.registered.keys, [defaultCompactHotkey]);
    hotkeys.press(defaultCompactHotkey);
    await idle();
    expect(state().compact, isTrue);
    hotkeys.press(defaultCompactHotkey);
    await idle();
    expect(state().compact, isFalse);
  });

  test('changing the hotkey validates, re-registers and persists', () async {
    expect(await controller().setHotkey('Nonsense'), isFalse);
    expect(state().hotkey, defaultCompactHotkey, reason: 'old one kept');
    hotkeys.taken.add('Ctrl+Alt+Q');
    expect(await controller().setHotkey('Ctrl+Alt+Q'), isFalse);
    expect(hotkeys.registered.keys, [defaultCompactHotkey]);

    expect(await controller().setHotkey('Ctrl+Shift+Space'), isTrue);
    expect(hotkeys.registered.keys, ['Ctrl+Shift+Space']);

    container.dispose();
    expect(hotkeys.registered, isEmpty, reason: 'unregistered on dispose');
    container = newContainer();
    await idle();
    expect(state().hotkey, 'Ctrl+Shift+Space');
  });

  test('compact list setting decodes, falling back to My Day', () async {
    container.listen(compactSelectionProvider, (_, _) {});
    expect(
      container.read(compactSelectionProvider),
      const SmartSelection(SmartList.myDay),
    );
    final list = await services.lists.createList('Work');
    await controller().setList(ListSelection(list.id));
    await idle();
    expect(container.read(compactSelectionProvider), ListSelection(list.id));

    await services.lists.deleteList(list);
    await idle();
    expect(
      container.read(compactSelectionProvider),
      const SmartSelection(SmartList.myDay),
    );

    await controller().setList(const SmartSelection(SmartList.important));
    await idle();
    expect(
      container.read(compactSelectionProvider),
      const SmartSelection(SmartList.important),
    );
  });
}
