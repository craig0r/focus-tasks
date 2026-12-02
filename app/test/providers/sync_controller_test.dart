import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focus_tasks/providers/compact_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/sync_providers.dart';
import 'package:focus_tasks/services/sync_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../fakes.dart';
import '../sync/sync_harness.dart';

Future<void> idle([int rounds = 8]) async {
  for (var i = 0; i < rounds; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

void main() {
  late Device device;
  late FakeServer server;
  late FakeServer otherServer;
  late FakeSecretStore secrets;
  late FakeWindow window;
  late ProviderContainer container;
  late List<String> calledUrls;

  ProviderContainer newContainer() => ProviderContainer(
    overrides: [
      servicesProvider.overrideWithValue(device.services),
      secretStoreProvider.overrideWithValue(secrets),
      windowControllerProvider.overrideWithValue(window),
      globalHotkeysProvider.overrideWithValue(FakeHotkeys()),
      syncDebounceProvider.overrideWithValue(const Duration(milliseconds: 50)),
      syncApiFactoryProvider.overrideWithValue((url, token) {
        calledUrls.add(url);
        final target = switch (url) {
          'https://sync.test' => server,
          'https://other.test' => otherServer,
          _ => null,
        };
        final client =
            target?.client() ??
            MockClient((_) async => throw http.ClientException('no route'));
        return SyncApi(url, token, client: client);
      }),
    ],
  )..listen(syncProvider, (_, _) {});

  SyncController controller() => container.read(syncProvider.notifier);
  SyncStatus status() => container.read(syncProvider);

  setUp(() async {
    device = await Device.create('A');
    server = FakeServer();
    otherServer = FakeServer();
    secrets = FakeSecretStore();
    window = FakeWindow();
    calledUrls = [];
    container = newContainer();
    await idle();
  });

  tearDown(() async {
    container.dispose();
    await device.close();
    server.close();
    otherServer.close();
  });

  test('off by default: local-only, no network at all', () async {
    expect(status().phase, SyncPhase.off);
    expect(status().url, defaultSyncUrl);
    await device.addTask('Private');
    await controller().syncNow();
    await idle();
    expect(calledUrls, isEmpty);
  });

  test(
    'turning sync on uploads, and the token is kept out of the DB',
    () async {
      await device.addTask('Hello');
      await controller().configure(
        enabled: true,
        url: 'https://sync.test/',
        token: syncToken,
      );
      await idle();
      expect(status().phase, SyncPhase.idle);
      expect(
        status().url,
        'https://sync.test',
        reason: 'trailing slash trimmed',
      );
      expect(status().lastSuccess, isNotNull);
      expect(server.store.lastSeq, greaterThan(0));
      expect(secrets.values[SyncKeys.tokenSecret], syncToken);
      final rows = await device.db.select(device.db.localSettings).get();
      expect(rows.map((r) => r.value), isNot(contains(syncToken)));
    },
  );

  test('settings and token survive a restart and sync on start', () async {
    await controller().configure(
      enabled: true,
      url: 'https://sync.test',
      token: syncToken,
    );
    await idle();
    container.dispose();
    calledUrls.clear();
    container = newContainer();
    await idle();
    expect(status().phase, SyncPhase.idle);
    expect(status().hasToken, isTrue);
    expect(calledUrls, isNotEmpty, reason: 'syncs on start');
  });

  test('a wrong token shows an error', () async {
    await controller().configure(
      enabled: true,
      url: 'https://sync.test',
      token: 'nope',
    );
    await idle();
    expect(status().phase, SyncPhase.error);
    expect(status().error, 'The server rejected the token');
  });

  test('test connection: ok, bad token, unreachable', () async {
    expect(
      await controller().testConnection('https://sync.test', syncToken),
      isNull,
    );
    expect(
      await controller().testConnection('https://sync.test', 'bad'),
      'The server rejected the token',
    );
    expect(
      await controller().testConnection('https://nowhere.test', syncToken),
      startsWith('Could not reach the server'),
    );
    expect(status().phase, SyncPhase.off, reason: 'testing saves nothing');
  });

  test(
    'a local change syncs after the debounce; remote applies do not loop',
    () async {
      await controller().configure(
        enabled: true,
        url: 'https://sync.test',
        token: syncToken,
      );
      await idle();
      final before = server.store.lastSeq;
      await device.addTask('Typed');
      await idle(12);
      expect(server.store.lastSeq, greaterThan(before));
      final requests = server.requests;
      await idle(12);
      expect(server.requests, requests, reason: 'quiet when nothing changed');
    },
  );

  test('window focus triggers a sync (rate-limited)', () async {
    await controller().configure(
      enabled: true,
      url: 'https://sync.test',
      token: syncToken,
    );
    await idle();
    final requests = server.requests;
    window.gainFocus();
    await idle();
    expect(server.requests, requests, reason: 'synced moments ago');
    device.clock.advance(const Duration(minutes: 1));
    window.gainFocus();
    await idle();
    expect(server.requests, greaterThan(requests));
  });

  test('switching servers re-uploads everything to the new one', () async {
    await device.addTask('Keep me');
    await controller().configure(
      enabled: true,
      url: 'https://sync.test',
      token: syncToken,
    );
    await idle();
    await controller().configure(enabled: true, url: 'https://other.test');
    await idle();
    expect(status().phase, SyncPhase.idle);
    expect(
      otherServer.store.pull(since: 0).changes.map((c) => c.row['title']),
      contains('Keep me'),
    );
  });

  test('turning sync off stops it', () async {
    await controller().configure(
      enabled: true,
      url: 'https://sync.test',
      token: syncToken,
    );
    await idle();
    await controller().configure(enabled: false, url: 'https://sync.test');
    final requests = server.requests;
    await device.addTask('After off');
    await idle(12);
    window.gainFocus();
    await idle();
    expect(server.requests, requests);
    expect(status().phase, SyncPhase.off);
  });

  test('re-upload everything re-sends every row', () async {
    await device.addTask('X');
    await controller().configure(
      enabled: true,
      url: 'https://sync.test',
      token: syncToken,
    );
    await idle();
    final seq = server.store.lastSeq;
    await controller().reuploadEverything();
    await idle();
    expect(status().phase, SyncPhase.idle);
    expect(
      server.store.lastSeq,
      seq,
      reason: 'identical rows are accepted idempotently',
    );
    expect(await device.services.sync.dirtyCount(), 0);
  });

  test('due dates keep their LocalDate form through sync', () async {
    await device.services.tasks.create(
      listId: await device.defaultListId(),
      title: 'Dated',
      dueDate: LocalDate(2026, 12, 25),
    );
    await controller().configure(
      enabled: true,
      url: 'https://sync.test',
      token: syncToken,
    );
    await idle();
    final row = server.store
        .pull(since: 0)
        .changes
        .firstWhere((c) => c.row['title'] == 'Dated');
    expect(row.row['due_date'], '2026-12-25');
  });
}
