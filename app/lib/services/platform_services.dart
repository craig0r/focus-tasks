import 'dart:io';

import 'package:nativeapi/nativeapi.dart' as na;

/// Where secrets (sync token, GitHub token) are kept, for UI text.
String get secretStoreName => Platform.isWindows
    ? 'Windows Credential Manager'
    : Platform.isMacOS
    ? 'the macOS Keychain'
    : 'your desktop keyring (Secret Service)';

/// Linux builds come from scripts/linux/install.sh, not an installer.
bool get updatesFromSource => Platform.isLinux;

/// Stable identity used for the startup entry, single-instance lock and
/// notifications (matches the AUMID in LocalReminderNotifier).
const appId = 'dev.focustasks.FocusTasks';

/// "Start Focus Tasks when I sign in". A fake stands in for tests.
abstract interface class LaunchAtLoginService {
  bool get isSupported;
  bool get isEnabled;

  /// Returns whether the change took effect.
  bool setEnabled({required bool enabled});
}

/// nativeapi's LaunchAtLogin: a per-user startup entry (no admin) that
/// runs this executable with `--background`, so it starts in the tray.
class NativeLaunchAtLogin implements LaunchAtLoginService {
  na.LaunchAtLogin? _entry;

  na.LaunchAtLogin? get _handle => _entry ??= _create();

  static na.LaunchAtLogin? _create() {
    if (!na.LaunchAtLogin.isSupported()) return null;
    final entry = na.LaunchAtLogin.createWithIdAndDisplayName(
      appId,
      'Focus Tasks',
    );
    entry?.setProgram(Platform.resolvedExecutable, const ['--background']);
    return entry;
  }

  @override
  bool get isSupported => na.LaunchAtLogin.isSupported();

  @override
  bool get isEnabled => _handle?.isEnabled ?? false;

  @override
  bool setEnabled({required bool enabled}) {
    final h = _handle;
    if (h == null) return false;
    // Re-point at the current executable (it moves when the app is
    // reinstalled elsewhere or run from a build folder).
    h.setProgram(Platform.resolvedExecutable, const ['--background']);
    return enabled ? h.enable() : h.disable();
  }
}

/// Opens links in the default browser. A fake stands in for tests.
abstract interface class UrlLauncher {
  bool open(String url);
}

class NativeUrlLauncher implements UrlLauncher {
  @override
  bool open(String url) => na.UrlOpener.instance.open(url).success;
}
