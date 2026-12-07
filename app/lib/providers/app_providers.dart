import 'dart:async';
import 'dart:convert';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/sync_providers.dart';
import 'package:focus_tasks/services/platform_services.dart';
import 'package:focus_tasks/services/secret_store.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

/// How this process was started (see `main`).
@immutable
final class LaunchOptions {
  const new({this.background = false, this.compact = false});

  factory fromArgs(List<String> args) => LaunchOptions(
    background: args.contains('--background'),
    compact: args.contains('--compact'),
  );

  /// Started by Windows at sign-in: stay in the tray.
  final bool background;
  final bool compact;
}

final launchOptionsProvider = Provider<LaunchOptions>(
  (ref) => const LaunchOptions(),
);

/// This build's version (from the executable's version resource, which
/// Flutter fills from pubspec.yaml).
final appVersionProvider = FutureProvider<AppVersion>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return AppVersion.tryParse(info.version) ?? const AppVersion(0, 0, 0);
});

final launchAtLoginProvider = Provider<LaunchAtLoginService>(
  (ref) => NativeLaunchAtLogin(),
);

final urlLauncherProvider = Provider<UrlLauncher>((ref) => NativeUrlLauncher());

/// True for builds made by scripts/linux/install.sh (no installer to
/// download; updating means re-running the script).
final builtFromSourceProvider = Provider<bool>((ref) => updatesFromSource);

/// How to update a source build.
const sourceUpdateCommand = 'scripts/linux/install.sh --update';

/// "Start Focus Tasks when I sign in" (device-local by nature: it's a
/// Windows startup entry for this PC).
class StartupController extends Notifier<bool> {
  @override
  bool build() {
    final service = ref.watch(launchAtLoginProvider);
    return service.isSupported && service.isEnabled;
  }

  Future<bool> setEnabled({required bool enabled}) async {
    final service = ref.read(launchAtLoginProvider);
    final ok = service.setEnabled(enabled: enabled);
    state = service.isEnabled;
    return ok;
  }
}

final startupProvider = NotifierProvider<StartupController, bool>(
  StartupController.new,
);

// --- Updates -----------------------------------------------------------------

/// Releases live on the (private) code repo.
const releasesRepo = 'craig0r/focus-tasks';
const releasesPageUrl = 'https://github.com/$releasesRepo/releases';

abstract final class UpdateKeys {
  static const tokenSecret = 'focus_tasks.github_token';
  static const lastCheck = 'updates.last_check';
  static const skipped = 'updates.skipped';
}

/// HTTP client for GitHub; tests substitute a MockClient.
final updateHttpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

@immutable
final class UpdateState {
  const new({
    this.hasToken = false,
    this.checking = false,
    this.available,
    this.latest,
    this.lastChecked,
    this.error,
  });

  /// With a token the app checks automatically; without one, "Check for
  /// updates" opens the Releases page instead (the repo is private).
  final bool hasToken;
  final bool checking;

  /// A newer release to offer (not skipped).
  final ReleaseInfo? available;

  /// The newest release seen by the last check (null: none published).
  final ReleaseInfo? latest;
  final DateTime? lastChecked;
  final String? error;

  UpdateState copyWith({
    bool? hasToken,
    bool? checking,
    ReleaseInfo? available,
    bool clearAvailable = false,
    ReleaseInfo? latest,
    DateTime? lastChecked,
    String? error,
    bool clearError = false,
  }) => UpdateState(
    hasToken: hasToken ?? this.hasToken,
    checking: checking ?? this.checking,
    available: clearAvailable ? null : (available ?? this.available),
    latest: latest ?? this.latest,
    lastChecked: lastChecked ?? this.lastChecked,
    error: clearError ? null : (error ?? this.error),
  );
}

/// Update check (CLAUDE.md §8, Milestone 9): compares this build with the
/// newest GitHub release and offers the installer as a manual download.
class UpdateController extends Notifier<UpdateState> {
  static const interval = Duration(hours: 24);

  Timer? _timer;
  String? _token;

  @override
  UpdateState build() {
    ref.onDispose(() => _timer?.cancel());
    unawaited(_load());
    return const UpdateState();
  }

  Future<void> _load() async {
    _token = await ref.read(secretStoreProvider).read(UpdateKeys.tokenSecret);
    final last = DateTime.tryParse(
      await ref.read(servicesProvider).local.get(UpdateKeys.lastCheck) ?? '',
    );
    state = state.copyWith(
      hasToken: _token?.isNotEmpty ?? false,
      lastChecked: last,
    );
    // Re-evaluate every few hours; checks only when a day has passed.
    _timer = Timer.periodic(
      const Duration(hours: 6),
      (_) => unawaited(_checkIfDue()),
    );
    await _checkIfDue();
  }

  Future<void> _checkIfDue() async {
    if (!state.hasToken) return;
    final last = state.lastChecked;
    final now = ref.read(clockProvider).nowUtc();
    if (last == null || now.difference(last) >= interval) await check();
  }

  /// Checks GitHub now. Without a token there is nothing the app can see
  /// (private repo), so a [manual] check opens the Releases page instead.
  /// A manual check ignores a skipped version.
  Future<void> check({bool manual = false}) async {
    final token = _token;
    if (token == null || token.isEmpty) {
      if (manual) openReleasesPage();
      return;
    }
    state = state.copyWith(checking: true, clearError: true);
    try {
      final response = await ref
          .read(updateHttpClientProvider)
          .get(
            Uri.parse(
              'https://api.github.com/repos/$releasesRepo/releases/latest',
            ),
            headers: {
              'accept': 'application/vnd.github+json',
              'authorization': 'Bearer $token',
              'x-github-api-version': '2022-11-28',
              'user-agent': 'FocusTasks',
            },
          )
          .timeout(const Duration(seconds: 15));
      ReleaseInfo? latest;
      if (response.statusCode == 200) {
        latest = ReleaseInfo.fromGitHub(
          (jsonDecode(response.body) as Map).cast<String, Object?>(),
        );
      } else if (response.statusCode == 401) {
        throw const _UpdateError('GitHub rejected the token');
      } else if (response.statusCode != 404) {
        // 404: no releases published yet (or the token can't see the repo).
        throw _UpdateError('GitHub answered ${response.statusCode}');
      }
      final local = ref.read(servicesProvider).local;
      final now = ref.read(clockProvider).nowUtc();
      await local.set(UpdateKeys.lastCheck, now.toIso8601String());
      final current = await ref.read(appVersionProvider.future);
      final skipped = manual
          ? null
          : AppVersion.tryParse(await local.get(UpdateKeys.skipped));
      final offer = updateToOffer(
        current: current,
        latest: latest,
        skipped: skipped,
      );
      state = state.copyWith(
        checking: false,
        latest: latest,
        available: offer,
        clearAvailable: offer == null,
        lastChecked: now,
      );
    } on _UpdateError catch (e) {
      state = state.copyWith(checking: false, error: e.message);
    } on Object catch (e) {
      state = state.copyWith(
        checking: false,
        error: 'Could not reach GitHub ($e)',
      );
    }
  }

  /// Saves (or clears, with null/empty) the optional GitHub token.
  Future<void> setToken(String? token) async {
    final clean = token?.trim();
    try {
      await ref.read(secretStoreProvider).write(UpdateKeys.tokenSecret, clean);
    } on SecretStoreUnavailable catch (e) {
      state = state.copyWith(error: e.message);
      return;
    }
    _token = clean;
    state = state.copyWith(
      hasToken: clean?.isNotEmpty ?? false,
      clearAvailable: true,
      clearError: true,
    );
    if (clean?.isNotEmpty ?? false) await check(manual: true);
  }

  /// Opens the installer download (or the release page) in the browser.
  void download() {
    final release = state.available ?? state.latest;
    // Source builds (Linux) update with the install script; the release
    // page has the notes. The installer asset is Windows-only.
    final installer = ref.read(builtFromSourceProvider)
        ? null
        : release?.installerUrl;
    ref
        .read(urlLauncherProvider)
        .open(installer ?? release?.pageUrl ?? releasesPageUrl);
  }

  void openReleasesPage() =>
      ref.read(urlLauncherProvider).open(releasesPageUrl);

  /// Stops offering the current update (a newer one will be offered).
  Future<void> skip() async {
    final release = state.available;
    if (release == null) return;
    await ref
        .read(servicesProvider)
        .local
        .set(UpdateKeys.skipped, '${release.version}');
    state = state.copyWith(clearAvailable: true);
  }
}

final class _UpdateError implements Exception {
  const new(this.message);
  final String message;
}

final updateProvider = NotifierProvider<UpdateController, UpdateState>(
  UpdateController.new,
);
