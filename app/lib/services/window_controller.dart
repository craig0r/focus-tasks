import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:nativeapi/nativeapi.dart' as na;
import 'package:window_manager/window_manager.dart' as wm;

/// Window titles; window-manager rules match the compact one.
const normalWindowTitle = 'Focus Tasks';
const compactWindowTitle = 'Focus Tasks (compact)';

/// The app window, as compact mode needs it. A fake stands in for tests.
abstract interface class WindowController {
  Box get bounds;
  set bounds(Box value);

  /// Work areas of all displays, primary first.
  List<Box> get workAreas;

  /// Frameless, small minimum size and always-on-top (if [pinned]) when
  /// [compact]; the normal framed window otherwise.
  void applyStyle({required bool compact, required bool pinned});

  void setAlwaysOnTop({required bool value});
  void setOpacity(double value);

  /// Restores if minimised, shows and focuses.
  void focus();

  /// Starts a native window drag (call from a pointer-down/pan-start).
  void startDragging();

  /// Bounds after each user move/resize.
  Stream<Box> get boundsChanges;

  /// Fires when the window gains focus (a sync trigger).
  Stream<void> get focusGained;

  void dispose();
}

/// window_manager 0.7 native API + nativeapi displays.
class NativeWindowController implements WindowController {
  new() {
    final window = _window;
    if (window == null) return;
    _listener = window.addListener((event) {
      if (event is wm.WindowFocusedEvent) _focus.add(null);
      if ((event is wm.WindowMovedEvent || event is wm.WindowResizedEvent) &&
          !_isOwnMove) {
        _changes.add(bounds);
      }
    });
  }

  static const compactMinimum = na.Size(width: 240, height: 280);
  static const normalMinimum = na.Size(width: 720, height: 480);

  final _changes = StreamController<Box>.broadcast();
  final _focus = StreamController<void>.broadcast();
  wm.ListenerId? _listener;

  wm.Window? get _window => wm.WindowManager.instance.getCurrent();

  @override
  Box get bounds {
    final r = _window?.bounds;
    return r == null
        ? const Box(0, 0, 1280, 800)
        : Box(r.x, r.y, r.width, r.height);
  }

  /// Resizes first, then moves: setting the rectangle in one go moved the
  /// full-size window before shrinking it, and Windows then nudged it away
  /// from the screen edge it briefly overhung. Re-applies once if the result
  /// still differs.
  @override
  set bounds(Box value) {
    final window = _window;
    if (window == null) return;
    _sincePlaced
      ..reset()
      ..start();
    for (var attempt = 0; attempt < 2; attempt++) {
      window
        ..setSize(na.Size(width: value.width, height: value.height), false)
        ..position = na.Point(x: value.left, y: value.top);
      if (bounds == value) break;
    }
  }

  /// Move/resize events within this long of our own [bounds] call are ours,
  /// not the user's.
  static const _ownMoveWindow = Duration(milliseconds: 600);
  final _sincePlaced = Stopwatch();

  bool get _isOwnMove =>
      _sincePlaced.isRunning && _sincePlaced.elapsed < _ownMoveWindow;

  @override
  List<Box> get workAreas {
    final displays = na.DisplayManager.instance.getAll()
      ..sort((a, b) => (b.isPrimary ? 1 : 0) - (a.isPrimary ? 1 : 0));
    final areas = [
      for (final d in displays)
        Box(d.workArea.x, d.workArea.y, d.workArea.width, d.workArea.height),
    ];
    return areas.isEmpty ? [const Box(0, 0, 1920, 1040)] : areas;
  }

  @override
  void applyStyle({required bool compact, required bool pinned}) {
    final window = _window;
    if (window == null) return;
    window
      // Linux keeps its title bar: dragging a frameless window from Flutter
      // isn't reliable there (Wayland wants the original mouse-press event),
      // and the title bar always lets the user move it.
      ..setFrameless(compact && !Platform.isLinux)
      ..minimumSize = compact ? compactMinimum : normalMinimum
      ..isAlwaysOnTop = compact && pinned
      // A distinct title lets compositor rules (KWin, Hyprland) target the
      // compact window, e.g. to keep it above on Wayland (docs/linux.md).
      ..title = compact ? compactWindowTitle : normalWindowTitle;
    if (!compact) window.opacity = 1;
  }

  @override
  void setAlwaysOnTop({required bool value}) => _window?.isAlwaysOnTop = value;

  @override
  void setOpacity(double value) => _window?.opacity = value;

  @override
  void focus() {
    final window = _window;
    if (window == null) return;
    if (window.isMinimized) window.restore();
    window
      ..show()
      ..focus();
  }

  @override
  void startDragging() => _window?.startDragging();

  @override
  Stream<Box> get boundsChanges => _changes.stream;

  @override
  Stream<void> get focusGained => _focus.stream;

  @override
  void dispose() {
    if (_listener case final id?) _window?.removeListener(id);
    unawaited(_changes.close());
    unawaited(_focus.close());
  }
}

/// System-wide keyboard shortcuts. A fake stands in for tests.
abstract interface class GlobalHotkeys {
  bool isValid(String accelerator);

  /// Registers [accelerator]; returns false if it is invalid or taken.
  bool register(String accelerator, void Function() callback);
  void unregister(String accelerator);
}

class NativeGlobalHotkeys implements GlobalHotkeys {
  na.ShortcutManager get _m => na.ShortcutManager.instance;

  @override
  bool isValid(String accelerator) =>
      _m.isSupported() && _m.isValidAccelerator(accelerator);

  @override
  bool register(String accelerator, void Function() callback) {
    if (!isValid(accelerator) || !_m.isAvailable(accelerator)) return false;
    return _m.registerWithAcceleratorAndCallback(accelerator, callback) != null;
  }

  @override
  void unregister(String accelerator) =>
      _m.unregisterWithAccelerator(accelerator);
}
