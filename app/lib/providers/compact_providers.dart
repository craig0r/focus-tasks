import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/data/repositories/local_settings_repository.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/view_providers.dart';
import 'package:focus_tasks/services/mobile_services.dart';
import 'package:focus_tasks/services/window_controller.dart';

/// The native window; tests override with a fake.
final windowControllerProvider = Provider<WindowController>((ref) {
  final controller = isDesktop
      ? NativeWindowController()
      : MobileWindowController();
  ref.onDispose(controller.dispose);
  return controller;
});

/// System-wide shortcuts; tests override with a fake.
final globalHotkeysProvider = Provider<GlobalHotkeys>(
  (ref) => isDesktop ? NativeGlobalHotkeys() : NoGlobalHotkeys(),
);

/// Device-local keys used by compact mode.
abstract final class CompactKeys {
  static const pinned = 'compact.pinned';
  static const opacity = 'compact.opacity';
  static const hotkey = 'hotkey.compact';
  static const normalBounds = 'window.normal_bounds';
  static String boundsFor(String displayConfig) =>
      'compact.bounds.$displayConfig';

  /// Synced: which list compact mode shows (`smart:<name>` / `list:<id>`).
  static const list = 'compact_list';
}

const defaultCompactHotkey = 'Ctrl+Alt+T';

@immutable
final class CompactState {
  const new({
    this.compact = false,
    this.pinned = true,
    this.opacity = 1,
    this.hotkey = defaultCompactHotkey,
    this.hotkeyRegistered = false,
  });

  final bool compact;
  final bool pinned;
  final double opacity;
  final String hotkey;

  /// False if the shortcut is invalid or taken by another app.
  final bool hotkeyRegistered;

  CompactState copyWith({
    bool? compact,
    bool? pinned,
    double? opacity,
    String? hotkey,
    bool? hotkeyRegistered,
  }) => CompactState(
    compact: compact ?? this.compact,
    pinned: pinned ?? this.pinned,
    opacity: opacity ?? this.opacity,
    hotkey: hotkey ?? this.hotkey,
    hotkeyRegistered: hotkeyRegistered ?? this.hotkeyRegistered,
  );
}

/// Compact always-on-top mode (CLAUDE.md §6): switches the one app window
/// between its normal frame and a small frameless, pinned window, and
/// remembers where the compact window goes for each monitor arrangement.
class CompactController extends Notifier<CompactState> {
  static const settleDelay = Duration(milliseconds: 400);

  StreamSubscription<Box>? _moves;
  Timer? _settle;
  String? _registered;

  WindowController get _window => ref.read(windowControllerProvider);
  LocalSettingsRepository get _local => ref.read(servicesProvider).local;

  @override
  CompactState build() {
    // Captured now: `ref.read` isn't allowed inside onDispose.
    final hotkeys = ref.read(globalHotkeysProvider);
    ref.onDispose(() {
      _settle?.cancel();
      unawaited(_moves?.cancel());
      if (_registered case final h?) hotkeys.unregister(h);
    });
    unawaited(_load());
    return const CompactState();
  }

  Future<void> _load() async {
    final pinned = await _local.get(CompactKeys.pinned);
    final opacity = double.tryParse(
      await _local.get(CompactKeys.opacity) ?? '',
    );
    final hotkey = await _local.get(CompactKeys.hotkey) ?? defaultCompactHotkey;
    state = state.copyWith(
      pinned: pinned != 'false',
      opacity: (opacity ?? 1).clamp(0.3, 1),
    );
    _registerHotkey(hotkey);
  }

  bool _registerHotkey(String accelerator) {
    final hotkeys = ref.read(globalHotkeysProvider);
    if (_registered case final old?) hotkeys.unregister(old);
    _registered = null;
    final ok = hotkeys.register(accelerator, () {
      unawaited(toggle());
      _window.focus();
    });
    if (ok) _registered = accelerator;
    state = state.copyWith(hotkey: accelerator, hotkeyRegistered: ok);
    return ok;
  }

  /// Changes the global shortcut; false (and the old one kept) if invalid
  /// or taken.
  Future<bool> setHotkey(String accelerator) async {
    final previous = state.hotkey;
    if (!_registerHotkey(accelerator.trim())) {
      _registerHotkey(previous);
      return false;
    }
    await _local.set(CompactKeys.hotkey, accelerator.trim());
    return true;
  }

  Future<void> toggle() => state.compact ? exit() : enter();

  Future<void> enter() async {
    if (state.compact) return;
    final window = _window;
    await _local.set(CompactKeys.normalBounds, window.bounds.toString());
    final areas = window.workAreas;
    final saved = Box.tryParse(
      await _local.get(CompactKeys.boundsFor(displayConfigKey(areas))),
    );
    window
      ..applyStyle(compact: true, pinned: state.pinned)
      ..setOpacity(state.opacity)
      ..bounds = placeCompactWindow(workAreas: areas, saved: saved);
    state = state.copyWith(compact: true);
    _moves = window.boundsChanges.listen((b) {
      _settle?.cancel();
      _settle = Timer(settleDelay, () => unawaited(_settled(b)));
    });
  }

  Future<void> exit() async {
    if (!state.compact) return;
    _settle?.cancel();
    // Not awaited: nothing depends on the cancel completing, and awaiting
    // it can stall (seen in widget tests).
    unawaited(_moves?.cancel());
    _moves = null;
    final window = _window;
    final areas = window.workAreas;
    await _saveCompactBounds(window.bounds, areas);
    final normal =
        Box.tryParse(await _local.get(CompactKeys.normalBounds)) ??
        const Box(100, 100, 1280, 800);
    window
      ..applyStyle(compact: false, pinned: false)
      ..bounds = clampToDisplays(normal, areas)
      ..focus();
    state = state.copyWith(compact: false);
  }

  /// After the user stops moving/resizing: snap to nearby edges, keep it
  /// on-screen, and remember it for this monitor arrangement.
  Future<void> _settled(Box moved) async {
    if (!state.compact) return;
    final areas = _window.workAreas;
    final placed = clampToDisplays(
      snapToEdges(moved, workAreaFor(moved, areas)),
      areas,
    );
    if (placed != moved) _window.bounds = placed;
    await _saveCompactBounds(placed, areas);
  }

  Future<void> _saveCompactBounds(Box box, List<Box> areas) => _local.set(
    CompactKeys.boundsFor(displayConfigKey(areas)),
    box.toString(),
  );

  Future<void> setPinned({required bool pinned}) async {
    state = state.copyWith(pinned: pinned);
    if (state.compact) _window.setAlwaysOnTop(value: pinned);
    await _local.set(CompactKeys.pinned, '$pinned');
  }

  Future<void> setOpacity(double opacity) async {
    final value = opacity.clamp(0.3, 1).toDouble();
    state = state.copyWith(opacity: value);
    if (state.compact) _window.setOpacity(value);
    await _local.set(CompactKeys.opacity, value.toStringAsFixed(2));
  }

  /// Chooses the list compact mode shows (synced).
  Future<void> setList(Selection selection) => ref
      .read(settingsRepoProvider)
      .set(CompactKeys.list, encodeCompactSelection(selection));
}

final compactProvider = NotifierProvider<CompactController, CompactState>(
  CompactController.new,
);

String encodeCompactSelection(Selection s) => switch (s) {
  ListSelection(:final listId) => 'list:$listId',
  SmartSelection(:final list) => 'smart:${list.name}',
  SearchSelection() => 'smart:${SmartList.myDay.name}',
};

/// The list shown in compact mode; My Day by default or if the chosen list
/// was deleted.
final compactSelectionProvider = Provider<Selection>((ref) {
  final raw = setting(ref, CompactKeys.list) ?? '';
  if (raw.startsWith('list:')) {
    final id = raw.substring(5);
    if (ref.watch(listsByIdProvider).containsKey(id)) return ListSelection(id);
  } else if (raw.startsWith('smart:')) {
    final smart = SmartList.values.asNameMap()[raw.substring(6)];
    if (smart != null && smart != SmartList.completed) {
      return SmartSelection(smart);
    }
  }
  return const SmartSelection(SmartList.myDay);
});
