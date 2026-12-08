import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Small secret store (sync and GitHub tokens): Windows Credential Manager,
/// or the Secret Service (desktop keyring) on Linux, via
/// flutter_secure_storage. A fake stands in for tests.
abstract interface class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

/// Thrown by [SecretStore.write] when there is nowhere safe to keep a secret.
class SecretStoreUnavailable implements Exception {
  const new(this.message);
  final String message;

  @override
  String toString() => message;
}

const _noKeyringMessage =
    'No Secret Service keyring is running, so the token cannot be saved. '
    'Start one (e.g. GNOME Keyring, KWallet or KeePassXC), then try again.';

class SecureSecretStore implements SecretStore {
  static const _storage = FlutterSecureStorage();

  // flutter_secure_storage_linux throws a C++ exception (which aborts the
  // whole app) when libsecret finds no Secret Service, so on Linux it is
  // only used once one is known to be on the session bus.
  static Future<bool>? _available;

  static Future<bool> _isAvailable() => _available ??= Platform.isLinux
      ? secretServiceOnBus()
      : Future.value(true);

  @override
  Future<String?> read(String key) async {
    if (!await _isAvailable()) return null;
    return await _storage.read(key: key);
  }

  @override
  Future<void> write(String key, String? value) async {
    final clear = value == null || value.isEmpty;
    if (!await _isAvailable()) {
      if (clear) return;
      throw const SecretStoreUnavailable(_noKeyringMessage);
    }
    await (clear
        ? _storage.delete(key: key)
        : _storage.write(key: key, value: value));
  }
}

/// Whether a Secret Service (`org.freedesktop.secrets`) is running or can be
/// started on the D-Bus session bus.
Future<bool> secretServiceOnBus() async {
  const name = 'org.freedesktop.secrets';
  DBusClient? client;
  try {
    final bus = client = DBusClient.session(introspectable: false);
    Future<bool> check() async =>
        await bus.nameHasOwner(name) ||
        (await bus.listActivatableNames()).contains(name);
    return await check().timeout(const Duration(seconds: 3));
  } on Object {
    return false;
  } finally {
    unawaited(client?.close());
  }
}
