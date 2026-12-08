import 'dart:io';

/// Runs a downloaded Windows installer for an in-app update. A fake stands
/// in for tests.
abstract interface class UpdateInstaller {
  /// Starts [installerPath] without waiting for it. The caller then quits
  /// the app so the installer can replace its files.
  Future<void> start(String installerPath);
}

/// Inno Setup flags (app/installer/focus_tasks.iss): `/SILENT` shows only a
/// progress window, `/SUPPRESSMSGBOXES` and `/NORESTART` keep it hands-off,
/// and `/RELAUNCH=1` makes the installer start the updated app when done.
const installerArguments = [
  '/SILENT',
  '/SUPPRESSMSGBOXES',
  '/NORESTART',
  '/RELAUNCH=1',
];

class NativeUpdateInstaller implements UpdateInstaller {
  @override
  Future<void> start(String installerPath) async {
    await Process.start(
      installerPath,
      installerArguments,
      mode: ProcessStartMode.detached,
    );
  }
}
