import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focus_tasks/providers/app_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/shell_providers.dart';
import 'package:focus_tasks/providers/sync_providers.dart';
import 'package:focus_tasks/services/update_installer.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../fakes.dart';
import '../sync/sync_harness.dart';

Future<void> idle() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

final List<int> installerBytes = utf8.encode('pretend installer');
final installerSha = sha256.convert(installerBytes).toString();
const assetApiUrl =
    'https://api.github.com/repos/craig0r/focus-tasks/releases/assets/7';
const signedUrl = 'https://objects.githubusercontent.com/signed/setup.exe';

class FakeUpdateInstaller implements UpdateInstaller {
  final started = <String>[];

  @override
  Future<void> start(String installerPath) async => started.add(installerPath);
}

Map<String, Object?> release(
  String tag, {
  bool withInstaller = true,
  String? digest,
}) => {
  'tag_name': tag,
  'html_url': 'https://github.com/craig0r/focus-tasks/releases/tag/$tag',
  'draft': false,
  'prerelease': false,
  'body': '',
  'assets': [
    if (withInstaller)
      {
        'name': 'FocusTasks-Setup-${tag.substring(1)}.exe',
        'browser_download_url': 'https://github.com/download/$tag/setup.exe',
        'url': assetApiUrl,
        'digest': 'sha256:${digest ?? installerSha}',
      },
  ],
};

void main() {
  late Device device;
  late FakeSecretStore secrets;
  late FakeUrlLauncher urls;
  late FakeLaunchAtLogin startup;
  late FakeShell shell;
  late FakeUpdateInstaller installer;
  late ProviderContainer container;
  late http.Response Function(http.Request) github;
  late List<http.Request> requests;

  ProviderContainer newContainer() => ProviderContainer(
    overrides: [
      servicesProvider.overrideWithValue(device.services),
      secretStoreProvider.overrideWithValue(secrets),
      urlLauncherProvider.overrideWithValue(urls),
      launchAtLoginProvider.overrideWithValue(startup),
      // The Windows (installer) behaviour, whatever platform runs the tests.
      builtFromSourceProvider.overrideWithValue(false),
      inAppInstallProvider.overrideWithValue(true),
      desktopShellProvider.overrideWithValue(shell),
      updateInstallerProvider.overrideWithValue(installer),
      appVersionProvider.overrideWith((ref) async => const AppVersion(0, 9, 0)),
      updateHttpClientProvider.overrideWithValue(
        MockClient((r) async {
          requests.add(r);
          return github(r);
        }),
      ),
    ],
  )..listen(updateProvider, (_, _) {});

  UpdateController updates() => container.read(updateProvider.notifier);
  UpdateState state() => container.read(updateProvider);

  setUp(() async {
    device = await Device.create('A');
    secrets = FakeSecretStore();
    urls = FakeUrlLauncher();
    startup = FakeLaunchAtLogin();
    shell = FakeShell();
    installer = FakeUpdateInstaller();
    requests = [];
    github = (_) => http.Response(jsonEncode(release('v0.9.1')), 200);
    container = newContainer();
    await idle();
  });

  tearDown(() async {
    container.dispose();
    await device.close();
  });

  test('without a token: checks anonymously on start (public repo)', () async {
    expect(state().hasToken, isFalse);
    final req = requests.single;
    expect(req.headers.containsKey('authorization'), isFalse);
    expect(state().available?.version, const AppVersion(0, 9, 1));
    expect(updates().canInstall, isTrue);
  });

  test(
    'with a token: offers a newer release and downloads its installer',
    () async {
      await updates().setToken('ghp_token');
      expect(state().available?.version, const AppVersion(0, 9, 1));
      final req = requests.last;
      expect(
        req.url.toString(),
        'https://api.github.com/repos/craig0r/focus-tasks/releases/latest',
      );
      expect(req.headers['authorization'], 'Bearer ghp_token');
      expect(secrets.values[UpdateKeys.tokenSecret], 'ghp_token');

      updates().download();
      expect(
        urls.opened.single,
        'https://github.com/download/v0.9.1/setup.exe',
      );
    },
  );

  test('the same or an older version is not offered', () async {
    github = (_) => http.Response(jsonEncode(release('v0.9.0')), 200);
    await updates().setToken('t');
    expect(state().available, isNull);
    expect(state().latest?.version, const AppVersion(0, 9, 0));
    expect(state().error, isNull);
  });

  test('no releases yet (404) is not an error', () async {
    github = (_) => http.Response('{"message":"Not Found"}', 404);
    await updates().setToken('t');
    expect(state().available, isNull);
    expect(state().latest, isNull);
    expect(state().error, isNull);
    expect(state().lastChecked, isNotNull);
  });

  test('a rate limit is reported', () async {
    github = (_) => http.Response('{"message":"API rate limit exceeded"}', 403);
    await updates().check(manual: true);
    expect(state().error, contains('rate-limiting'));
  });

  test('a rejected token is reported', () async {
    github = (_) => http.Response('{"message":"Bad credentials"}', 401);
    await updates().setToken('expired');
    expect(state().error, 'GitHub rejected the token');
  });

  test(
    'skipping hides the offer until a newer version; manual checks ignore it',
    () async {
      await updates().setToken('t');
      await updates().skip();
      expect(state().available, isNull);

      await updates().check();
      expect(state().available, isNull, reason: 'skipped version stays hidden');
      await updates().check(manual: true);
      expect(state().available?.version, const AppVersion(0, 9, 1));

      await updates().skip();
      github = (_) => http.Response(jsonEncode(release('v0.9.2')), 200);
      await updates().check();
      expect(state().available?.version, const AppVersion(0, 9, 2));
    },
  );

  test('checks automatically on start at most once a day', () async {
    await updates().setToken('t');
    container.dispose();
    requests.clear();
    container = newContainer();
    await idle();
    expect(requests, isEmpty, reason: 'checked moments ago');

    container.dispose();
    device.clock.advance(const Duration(hours: 25));
    container = newContainer();
    await idle();
    expect(requests, hasLength(1));
  });

  test('a source build (Linux) opens the release page, not the .exe', () async {
    container.dispose();
    container = ProviderContainer(
      overrides: [
        servicesProvider.overrideWithValue(device.services),
        secretStoreProvider.overrideWithValue(secrets),
        urlLauncherProvider.overrideWithValue(urls),
        launchAtLoginProvider.overrideWithValue(startup),
        builtFromSourceProvider.overrideWithValue(true),
        appVersionProvider.overrideWith(
          (ref) async => const AppVersion(0, 9, 0),
        ),
        updateHttpClientProvider.overrideWithValue(
          MockClient((r) async => github(r)),
        ),
      ],
    )..listen(updateProvider, (_, _) {});
    await idle();
    await updates().setToken('t');
    updates().download();
    expect(urls.opened.single, endsWith('/releases/tag/v0.9.1'));
  });

  group('in-app install', () {
    late List<http.Request> downloads;

    setUp(() {
      downloads = [];
      final api = github;
      github = (r) {
        if (r.url.toString() == assetApiUrl) {
          downloads.add(r);
          return http.Response('', 302, headers: {'location': signedUrl});
        }
        if (r.url.toString() == signedUrl) {
          downloads.add(r);
          return http.Response.bytes(installerBytes, 200);
        }
        return api(r);
      };
    });

    test('downloads with the token, checks it, runs it and quits', () async {
      await updates().setToken('t');
      expect(updates().canInstall, isTrue);
      await updates().install();

      expect(downloads[0].headers['authorization'], 'Bearer t');
      expect(downloads[0].headers['accept'], 'application/octet-stream');
      expect(
        downloads[1].headers.containsKey('authorization'),
        isFalse,
        reason: 'the signed download URL must not get the token',
      );
      final path = installer.started.single;
      expect(path, endsWith('FocusTasks-Setup-0.9.1.exe'));
      expect(File(path).readAsBytesSync(), installerBytes);
      expect(shell.quitCalled, isTrue);
      File(path).parent.deleteSync(recursive: true);
    });

    test('a checksum mismatch stops before running anything', () async {
      github = (r) => r.url.toString().contains('releases/latest')
          ? http.Response(jsonEncode(release('v0.9.1', digest: 'ff00')), 200)
          : r.url.toString() == assetApiUrl
          ? http.Response('', 302, headers: {'location': signedUrl})
          : http.Response.bytes(installerBytes, 200);
      await updates().setToken('t');
      await updates().install();
      expect(installer.started, isEmpty);
      expect(shell.quitCalled, isFalse);
      expect(state().installing, isFalse);
      expect(state().error, contains('checksum'));
    });

    test('a failed download is reported and the app keeps running', () async {
      github = (r) => r.url.toString().contains('releases/latest')
          ? http.Response(jsonEncode(release('v0.9.1')), 200)
          : http.Response('{"message":"Bad credentials"}', 401);
      await updates().setToken('t');
      await updates().install();
      expect(installer.started, isEmpty);
      expect(shell.quitCalled, isFalse);
      expect(state().error, 'GitHub rejected the token');
    });

    test('without a token it downloads anonymously', () async {
      await updates().install();
      expect(downloads[0].headers.containsKey('authorization'), isFalse);
      final path = installer.started.single;
      expect(File(path).readAsBytesSync(), installerBytes);
      expect(shell.quitCalled, isTrue);
      File(path).parent.deleteSync(recursive: true);
    });

    test('source builds use the browser', () async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          servicesProvider.overrideWithValue(device.services),
          secretStoreProvider.overrideWithValue(secrets),
          urlLauncherProvider.overrideWithValue(urls),
          launchAtLoginProvider.overrideWithValue(startup),
          // The Windows installer's download, on any test platform.
          builtFromSourceProvider.overrideWithValue(false),
          inAppInstallProvider.overrideWithValue(false),
          desktopShellProvider.overrideWithValue(shell),
          updateInstallerProvider.overrideWithValue(installer),
          appVersionProvider.overrideWith(
            (ref) async => const AppVersion(0, 9, 0),
          ),
          updateHttpClientProvider.overrideWithValue(
            MockClient((r) async => github(r)),
          ),
        ],
      )..listen(updateProvider, (_, _) {});
      await idle();
      await updates().setToken('t');
      expect(updates().canInstall, isFalse);
      await updates().install();
      expect(installer.started, isEmpty);
      expect(
        urls.opened.single,
        'https://github.com/download/v0.9.1/setup.exe',
      );
    });
  });

  test('a release without an installer downloads from its page', () async {
    github = (_) =>
        http.Response(jsonEncode(release('v1.0.0', withInstaller: false)), 200);
    await updates().setToken('t');
    updates().download();
    expect(urls.opened.single, endsWith('/releases/tag/v1.0.0'));
  });

  test('with no desktop keyring the token is not saved and says why', () async {
    secrets.unavailable = true;
    final before = requests.length;
    await updates().setToken('t');
    expect(state().hasToken, isFalse);
    expect(state().error, 'No desktop keyring');
    expect(requests, hasLength(before));
  });

  test('removing the token deletes it', () async {
    await updates().setToken('t');
    await updates().setToken('');
    expect(state().hasToken, isFalse);
    expect(secrets.values.containsKey(UpdateKeys.tokenSecret), isFalse);
  });

  group('start with Windows', () {
    test('reflects and changes the startup entry', () async {
      expect(container.read(startupProvider), isFalse);
      await container.read(startupProvider.notifier).setEnabled(enabled: true);
      expect(startup.isEnabled, isTrue);
      expect(container.read(startupProvider), isTrue);
      await container.read(startupProvider.notifier).setEnabled(enabled: false);
      expect(startup.isEnabled, isFalse);
    });

    test('unsupported platforms report off', () async {
      startup
        ..isSupported = false
        ..isEnabled = true;
      container.invalidate(startupProvider);
      expect(container.read(startupProvider), isFalse);
    });
  });

  test('launch options parse the command line', () {
    final o = LaunchOptions.fromArgs(const ['--background', '--compact']);
    expect((o.background, o.compact), (true, true));
    expect(LaunchOptions.fromArgs(const []).background, isFalse);
  });
}
