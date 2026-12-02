import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show immutable;
import 'package:nativeapi/nativeapi.dart' as na;
import 'package:window_manager/window_manager.dart' as wm;

enum TrayMood { idle, focus, rest }

/// What the tray and taskbar should show.
@immutable
final class ShellState {
  const new({
    this.tooltip = 'Focus Tasks',
    this.mood = TrayMood.idle,
    this.progress,
    this.timerRunning = false,
    this.compact = false,
  });

  final String tooltip;
  final TrayMood mood;

  /// 0–1 while a session runs; null clears the taskbar progress bar.
  final double? progress;
  final bool timerRunning;
  final bool compact;

  @override
  bool operator ==(Object other) =>
      other is ShellState &&
      other.tooltip == tooltip &&
      other.mood == mood &&
      other.progress == progress &&
      other.timerRunning == timerRunning &&
      other.compact == compact;

  @override
  int get hashCode =>
      Object.hash(tooltip, mood, progress, timerRunning, compact);
}

/// Callbacks from the tray menu and window frame.
final class ShellCallbacks {
  const new({
    required this.onShow,
    required this.onToggleCompact,
    required this.onStartStop,
    required this.onQuit,
    required this.onHiddenToTray,
  });

  final void Function() onShow;
  final void Function() onToggleCompact;
  final void Function() onStartStop;
  final void Function() onQuit;

  /// The window was closed and is now hidden in the tray.
  final void Function() onHiddenToTray;
}

/// Tray icon, taskbar progress and close-to-tray. A fake stands in for
/// tests.
abstract interface class DesktopShell {
  Future<void> init(ShellCallbacks callbacks);
  void update(ShellState state);

  /// Whether a tray icon exists (after [init]).
  bool get hasTray;

  /// Removes the tray icon and exits the process.
  void quit();
  void dispose();
}

/// nativeapi implementation (Windows; Linux tray later).
class NativeDesktopShell implements DesktopShell {
  na.TrayIcon? _tray;
  na.MenuItem? _startStopItem;
  na.MenuItem? _compactItem;
  final _icons = <TrayMood, na.Image>{};
  ShellState? _last;
  bool _quitting = false;
  wm.ListenerId? _closeListener;

  wm.Window? get _window => wm.WindowManager.instance.getCurrent();

  @override
  bool get hasTray => _tray != null;

  @override
  Future<void> init(ShellCallbacks callbacks) async {
    for (final mood in TrayMood.values) {
      final image = await _renderIcon(mood);
      if (image != null) _icons[mood] = image;
    }

    if (na.TrayManager.instance.isSupported()) {
      final tray = na.TrayIcon.create();
      if (tray != null) {
        _tray = tray;
        if (_icons[TrayMood.idle] case final icon?) tray.icon = icon;
        tray
          ..setTooltip('Focus Tasks')
          ..setContextMenu(_buildMenu(callbacks))
          ..setContextMenuTrigger(na.ContextMenuTrigger.rightClicked)
          ..addListener((event) {
            if (event is na.TrayIconClickedEvent ||
                event is na.TrayIconDoubleClickedEvent) {
              callbacks.onShow();
            }
          })
          ..setVisible(true);
      }
    }

    // Closing the window hides it to the tray so reminders and the timer
    // keep running; "Quit" in the tray menu really exits.
    final window = _window;
    if (window != null && _tray != null) {
      _closeListener = window.addListener((event) {
        if (event is wm.WindowCloseRequestedEvent && !_quitting) {
          event.request.cancel();
          window.hide();
          callbacks.onHiddenToTray();
        }
      });
    }
  }

  na.Menu? _buildMenu(ShellCallbacks callbacks) {
    final menu = na.Menu.create();
    if (menu == null) return null;
    na.MenuItem? item(String label, void Function() onClick) {
      final i = na.MenuItem.createWithLabelAndType(
        label,
        na.MenuItemType.normal,
      );
      i?.addListener((event) {
        if (event is na.MenuItemClickedEvent) onClick();
      });
      menu.addItem(i);
      return i;
    }

    item('Show Focus Tasks', callbacks.onShow);
    _compactItem = item('Compact mode', callbacks.onToggleCompact);
    menu.addSeparator();
    _startStopItem = item('Start focus', callbacks.onStartStop);
    menu.addSeparator();
    item('Quit', callbacks.onQuit);
    return menu;
  }

  @override
  void update(ShellState state) {
    final last = _last;
    _last = state;
    final tray = _tray;
    if (tray != null) {
      if (last?.mood != state.mood) {
        if (_icons[state.mood] case final icon?) tray.icon = icon;
      }
      if (last?.tooltip != state.tooltip) tray.setTooltip(state.tooltip);
    }
    if (last?.timerRunning != state.timerRunning) {
      _startStopItem?.label = state.timerRunning ? 'Stop timer' : 'Start focus';
    }
    if (last?.compact != state.compact) {
      _compactItem?.label = state.compact ? 'Full window' : 'Compact mode';
    }
    if (last?.progress != state.progress) {
      // A negative value removes the taskbar progress bar.
      na.Application.instance.setProgressBar(state.progress ?? -1);
    }
  }

  @override
  void quit() {
    _quitting = true;
    na.Application.instance.setProgressBar(-1);
    _tray?.setVisible(false);
    dispose();
    na.Application.instance.quit(0);
  }

  @override
  void dispose() {
    if (_closeListener case final id?) _window?.removeListener(id);
    _closeListener = null;
    _tray?.dispose();
    _tray = null;
  }

  /// Draws the tray icon (no image files to ship): a coloured disc with a
  /// check mark for idle, a ring for focus/break.
  static Future<na.Image?> _renderIcon(TrayMood mood) async {
    const size = 32.0;
    final color = switch (mood) {
      TrayMood.idle => const ui.Color(0xFF2564CF),
      TrayMood.focus => const ui.Color(0xFFD13438),
      TrayMood.rest => const ui.Color(0xFF498205),
    };
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    const centre = ui.Offset(size / 2, size / 2);
    canvas.drawCircle(centre, size / 2 - 1, ui.Paint()..color = color);
    final white = ui.Paint()
      ..color = const ui.Color(0xFFFFFFFF)
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = ui.StrokeCap.round;
    if (mood == TrayMood.idle) {
      final check = ui.Path()
        ..moveTo(9, 16.5)
        ..lineTo(14, 21.5)
        ..lineTo(23.5, 11);
      canvas.drawPath(check, white);
    } else {
      canvas
        ..drawArc(
          ui.Rect.fromCircle(center: centre, radius: 9),
          -math.pi / 2,
          math.pi * 1.5,
          false,
          white,
        )
        ..drawCircle(centre, 2.5, white..style = ui.PaintingStyle.fill);
    }
    final image = await recorder.endRecording().toImage(32, 32);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return null;
    final b64 = base64Encode(bytes.buffer.asUint8List());
    return na.Image.fromBase64(b64) ??
        na.Image.fromBase64('data:image/png;base64,$b64');
  }
}
