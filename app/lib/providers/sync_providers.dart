import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/data/repositories/sync_repository.dart';
import 'package:focus_tasks/providers/compact_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/services/secret_store.dart';
import 'package:focus_tasks/services/sync_api.dart';
import 'package:focus_tasks/services/sync_engine.dart';

/// Default server (the owner's homelab). Editable per install.
/// No built-in server: the owner enters their own sync server's address.
const defaultSyncUrl = '';

/// Example shown in the empty URL field.
const exampleSyncUrl = 'https://tasks.example.com';

/// Device-local sync configuration (never synced: each install chooses
/// local-only or server sync, and its server). The token lives in the OS
/// secret store, not the database.
abstract final class SyncKeys {
  static const enabled = 'sync.enabled';
  static const url = 'sync.url';
  static const lastSuccess = 'sync.last_success';

  /// The server the local data was last synced with; switching away from
  /// it re-uploads everything.
  static const syncedUrl = 'sync.synced_url';
  static const tokenSecret = 'focus_tasks.sync_token';
}

final secretStoreProvider = Provider<SecretStore>((ref) => SecureSecretStore());

/// Quiet time after a local change before syncing (shorter in tests).
final syncDebounceProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 2),
);

/// Builds the HTTP client; tests swap in one wired to an in-process server.
final syncApiFactoryProvider =
    Provider<SyncApi Function(String url, String token)>((ref) => SyncApi.new);

enum SyncPhase { loading, off, idle, syncing, error }

@immutable
final class SyncStatus {
  const new({
    this.phase = SyncPhase.loading,
    this.url = defaultSyncUrl,
    this.hasToken = false,
    this.lastSuccess,
    this.error,
  });

  final SyncPhase phase;
  final String url;
  final bool hasToken;
  final DateTime? lastSuccess;
  final String? error;

  bool get enabled => phase != SyncPhase.off && phase != SyncPhase.loading;

  SyncStatus copyWith({
    SyncPhase? phase,
    String? url,
    bool? hasToken,
    DateTime? lastSuccess,
    String? error,
    bool clearError = false,
  }) => SyncStatus(
    phase: phase ?? this.phase,
    url: url ?? this.url,
    hasToken: hasToken ?? this.hasToken,
    lastSuccess: lastSuccess ?? this.lastSuccess,
    error: clearError ? null : (error ?? this.error),
  );
}

String normalizeSyncUrl(String url) =>
    url.trim().replaceAll(RegExp(r'/+$'), '');

/// Client sync (CLAUDE.md §4): off by default (local-only); when on, syncs
/// on start, after local changes (debounced), on window focus and every
/// 5 min, without ever blocking the UI.
class SyncController extends Notifier<SyncStatus> {
  static const periodic = Duration(minutes: 5);
  static const focusGap = Duration(seconds: 30);

  Timer? _debounce;
  Timer? _periodic;
  StreamSubscription<Object?>? _tableSub;
  StreamSubscription<void>? _focusSub;
  bool _running = false;
  bool _again = false;
  String? _token;

  SyncRepository get _repo => ref.read(servicesProvider).sync;

  @override
  SyncStatus build() {
    ref.onDispose(_stopTriggers);
    unawaited(_load());
    return const SyncStatus();
  }

  Future<void> _load() async {
    final local = ref.read(servicesProvider).local;
    final enabled = await local.get(SyncKeys.enabled) == 'true';
    final url = await local.get(SyncKeys.url) ?? defaultSyncUrl;
    final last = DateTime.tryParse(await local.get(SyncKeys.lastSuccess) ?? '');
    _token = await ref.read(secretStoreProvider).read(SyncKeys.tokenSecret);
    state = SyncStatus(
      phase: enabled ? SyncPhase.idle : SyncPhase.off,
      url: url,
      hasToken: _token?.isNotEmpty ?? false,
      lastSuccess: last,
    );
    if (enabled) {
      _startTriggers();
      unawaited(syncNow());
    }
  }

  void _startTriggers() {
    _stopTriggers();
    final db = ref.read(servicesProvider).db;
    _tableSub = db
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            db.listGroups,
            db.taskLists,
            db.tasks,
            db.steps,
            db.pomodoroSessions,
            db.settings,
          ]),
        )
        .listen((_) {
          _debounce?.cancel();
          _debounce = Timer(
            ref.read(syncDebounceProvider),
            () => unawaited(_syncIfDirty()),
          );
        });
    _periodic = Timer.periodic(periodic, (_) => unawaited(syncNow()));
    _focusSub = ref.read(windowControllerProvider).focusGained.listen((_) {
      final last = state.lastSuccess;
      final now = ref.read(clockProvider).nowUtc();
      if (last == null || now.difference(last) > focusGap) unawaited(syncNow());
    });
  }

  void _stopTriggers() {
    _debounce?.cancel();
    _periodic?.cancel();
    unawaited(_tableSub?.cancel());
    unawaited(_focusSub?.cancel());
    _tableSub = null;
    _focusSub = null;
  }

  /// Local edits create dirty rows; rows applied from the server don't, so
  /// a pull never triggers another round.
  Future<void> _syncIfDirty() async {
    if (await _repo.dirtyCount() > 0) await syncNow();
  }

  /// Runs one sync pass now (or right after the one in progress).
  Future<void> syncNow() async {
    final token = _token;
    if (!state.enabled || token == null || token.isEmpty) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    state = state.copyWith(phase: SyncPhase.syncing);
    final api = ref.read(syncApiFactoryProvider)(state.url, token);
    try {
      await SyncEngine(
        _repo,
        api,
        afterPull: () async {
          await ref.read(servicesProvider).ensureDefaultList();
        },
      ).run();
      final now = ref.read(clockProvider).nowUtc();
      final local = ref.read(servicesProvider).local;
      await local.set(SyncKeys.lastSuccess, now.toIso8601String());
      await local.set(SyncKeys.syncedUrl, state.url);
      if (state.enabled) {
        state = state.copyWith(
          phase: SyncPhase.idle,
          lastSuccess: now,
          clearError: true,
        );
      }
    } on SyncException catch (e) {
      if (state.enabled) {
        state = state.copyWith(phase: SyncPhase.error, error: e.message);
      }
    } on Object catch (e) {
      if (state.enabled) {
        state = state.copyWith(
          phase: SyncPhase.error,
          error: 'Sync failed: $e',
        );
      }
    } finally {
      api.close();
      _running = false;
    }
    if (_again) {
      _again = false;
      await syncNow();
    }
  }

  /// Saves the settings from the Sync dialog. [token] null keeps the stored
  /// one. Switching to a different server re-uploads everything to it.
  Future<void> configure({
    required bool enabled,
    required String url,
    String? token,
  }) async {
    final local = ref.read(servicesProvider).local;
    final cleanUrl = normalizeSyncUrl(url);
    if (token != null) {
      await ref.read(secretStoreProvider).write(SyncKeys.tokenSecret, token);
      _token = token;
    }
    final syncedWith = await local.get(SyncKeys.syncedUrl);
    if (syncedWith != null && syncedWith != cleanUrl) {
      await _repo.markAllForUpload();
    }
    await local.set(SyncKeys.enabled, '$enabled');
    await local.set(SyncKeys.url, cleanUrl);
    state = state.copyWith(
      phase: enabled ? SyncPhase.idle : SyncPhase.off,
      url: cleanUrl,
      hasToken: _token?.isNotEmpty ?? false,
      clearError: true,
    );
    if (enabled) {
      _startTriggers();
      await syncNow();
    } else {
      _stopTriggers();
    }
  }

  /// Checks [url] and [token] without saving. Null means OK, otherwise a
  /// message for the user.
  Future<String?> testConnection(String url, String token) async {
    final api = ref.read(syncApiFactoryProvider)(normalizeSyncUrl(url), token);
    try {
      await api.health();
      // An authenticated request past the end of the feed checks the token.
      await api.pull(1 << 40, limit: 1);
      return null;
    } on SyncException catch (e) {
      return e.message;
    } finally {
      api.close();
    }
  }

  /// The saved token (for testing the connection without retyping it).
  Future<String?> storedToken() async => _token;

  /// Re-sends every local row (e.g. after the server was restored from an
  /// older backup).
  Future<void> reuploadEverything() async {
    await _repo.markAllForUpload();
    await syncNow();
  }
}

final syncProvider = NotifierProvider<SyncController, SyncStatus>(
  SyncController.new,
);
