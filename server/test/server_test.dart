import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:server/server.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

const token = 'test-token-0123456789';

final clock = FixedClock(DateTime.utc(2026, 12, 2, 15));
final int nowMs = clock.nowUtc().millisecondsSinceEpoch;

Task task(
  String id, {
  String title = 'x',
  int wall = 0,
  int counter = 0,
  String node = 'a',
  bool deleted = false,
}) => Task(
  SyncMeta(
    id: id,
    createdAt: DateTime.utc(2026, 12),
    updatedAt: Hlc(nowMs - 60000 + wall, counter, node),
    deleted: deleted,
  ),
  listId: 'l1',
  title: title,
  sortOrder: 1,
);

void main() {
  late SyncStore store;
  late Handler handler;

  setUp(() {
    store = SyncStore.inMemory();
    handler = buildHandler(
      token: token,
      store: store,
      clock: clock,
      logRequestsToStdout: false,
    );
  });

  tearDown(() => store.close());

  Future<Response> call(
    String method,
    String path, {
    Object? body,
    String? auth = token,
  }) => Future.sync(
    () => handler(
      Request(
        method,
        Uri.parse('http://localhost$path'),
        headers: {'authorization': ?auth == null ? null : 'Bearer $auth'},
        body: body == null ? null : jsonEncode(body),
      ),
    ),
  );

  Future<Map<String, Object?>> json(Response r) async =>
      (jsonDecode(await r.readAsString()) as Map).cast<String, Object?>();

  Future<PushResponse> push(List<SyncedRecord> records) async {
    final r = await call(
      'POST',
      '/sync',
      body: PushRequest([for (final x in records) SyncChange.fromRecord(x)])
          .toJson(),
    );
    expect(r.statusCode, 200);
    return PushResponse.fromJson(await json(r));
  }

  Future<PullResponse> pull(int since, {int limit = 500}) async {
    final r = await call('GET', '/sync?since=$since&limit=$limit');
    expect(r.statusCode, 200);
    return PullResponse.fromJson(await json(r));
  }

  group('auth and health', () {
    test('/health is public and reports the protocol version', () async {
      final r = await call('GET', '/health', auth: null);
      expect(r.statusCode, 200);
      expect(HealthResponse.fromJson(await json(r)).version, protocolVersion);
    });

    test('/sync requires the bearer token', () async {
      expect((await call('GET', '/sync', auth: null)).statusCode, 401);
      expect((await call('GET', '/sync', auth: 'wrong')).statusCode, 401);
      expect((await call('GET', '/sync')).statusCode, 200);
    });

    test('bad input is a 400; oversized pushes a 413', () async {
      expect((await call('GET', '/sync?since=-1')).statusCode, 400);
      final bad = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/sync'),
          headers: {'authorization': 'Bearer $token'},
          body: 'not json',
        ),
      );
      expect(bad.statusCode, 400);
      final big = PushRequest([
        for (var i = 0; i <= maxPushChanges; i++)
          SyncChange.fromRecord(task('t$i')),
      ]);
      expect((await call('POST', '/sync', body: big.toJson())).statusCode, 413);
    });
  });

  group('push', () {
    test('accepts new rows with increasing server_seq', () async {
      final r = await push([task('a'), task('b')]);
      expect(r.rejected, isEmpty);
      expect(r.accepted.map((x) => (x.id, x.serverSeq)), [('a', 1), ('b', 2)]);
    });

    test('newer HLC wins; older is rejected as stale', () async {
      await push([task('a', title: 'v1', wall: 10)]);
      final newer = await push([task('a', title: 'v2', wall: 20)]);
      expect(newer.accepted.single.serverSeq, 2);
      final older = await push([task('a', title: 'v0', wall: 5)]);
      expect(older.rejected.single.reason, 'stale');
      final rows = (await pull(0)).changes;
      expect(rows.single.row['title'], 'v2');
    });

    test('a tombstone wins an exact HLC tie', () async {
      await push([task('a', wall: 10)]);
      final r = await push([task('a', wall: 10, deleted: true)]);
      expect(r.accepted, hasLength(1));
      expect((await pull(0)).changes.single.row['deleted'], isTrue);
    });

    test('re-sending the stored version is accepted idempotently', () async {
      final first = await push([task('a', wall: 10)]);
      final again = await push([task('a', wall: 10)]);
      expect(again.rejected, isEmpty);
      expect(again.accepted.single.serverSeq, first.accepted.single.serverSeq);
      expect(store.lastSeq, 1);
    });

    test('invalid rows and far-future clocks are rejected per row', () async {
      final r = await call(
        'POST',
        '/sync',
        body: {
          'changes': [
            {
              'table': 'tasks',
              'row': {'id': 'broken'},
            },
            SyncChange.fromRecord(task('future', wall: 10 * 60000)).toJson(),
            SyncChange.fromRecord(task('ok')).toJson(),
          ],
        },
      );
      final body = PushResponse.fromJson(await json(r));
      expect(body.rejected.map((x) => (x.id, x.reason)), [
        ('broken', 'invalid'),
        ('future', 'clock_drift'),
      ]);
      expect(body.accepted.single.id, 'ok');
    });

    test(
      'rows are normalised: client-only fields dropped, server_seq set',
      () async {
        final row = task('a').toJson()..['dirty'] = true;
        await call(
          'POST',
          '/sync',
          body: {
            'changes': [
              {'table': 'tasks', 'row': row},
            ],
          },
        );
        final stored = (await pull(0)).changes.single.row;
        expect(stored.containsKey('dirty'), isFalse);
        expect(stored['server_seq'], 1);
      },
    );

    test('settings use the key as id across devices', () async {
      Setting s(String value, int wall, String node) => Setting(
        SyncMeta(
          id: 'theme',
          createdAt: DateTime.utc(2026),
          updatedAt: Hlc(nowMs - 60000 + wall, 0, node),
        ),
        value: value,
      );
      await push([s('dark', 1, 'a')]);
      await push([s('light', 2, 'b')]);
      final rows = (await pull(0)).changes;
      expect(rows.single.table, SyncTable.settings);
      expect(rows.single.row['value'], 'light');
    });
  });

  group('pull', () {
    test('pages by server_seq with next_since and more', () async {
      await push([for (var i = 0; i < 5; i++) task('t$i')]);
      final p1 = await pull(0, limit: 2);
      expect(p1.changes.map((c) => c.row['id']), ['t0', 't1']);
      expect((p1.nextSince, p1.more), (2, true));
      final p2 = await pull(p1.nextSince, limit: 2);
      final p3 = await pull(p2.nextSince, limit: 2);
      expect(p3.changes.map((c) => c.row['id']), ['t4']);
      expect((p3.nextSince, p3.more), (5, false));
      final empty = await pull(5);
      expect(empty.changes, isEmpty);
      expect((empty.nextSince, empty.more), (5, false));
    });

    test('an updated row moves to the end of the feed', () async {
      await push([task('a', wall: 1), task('b', wall: 1)]);
      await push([task('a', title: 'edited', wall: 2)]);
      final rows = await pull(2);
      expect(rows.changes.single.row['title'], 'edited');
      expect((await pull(0)).changes.map((c) => c.row['id']), ['b', 'a']);
    });
  });

  test('server_seq survives reopening the database file', () async {
    final dir = Directory.systemTemp.createTempSync('ft_sync');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/db.sqlite';
    SyncStore.open(path)
      ..push([SyncChange.fromRecord(task('a'))], now: clock.nowUtc())
      ..close();
    final reopened = SyncStore.open(path);
    final r = reopened.push([
      SyncChange.fromRecord(task('b')),
    ], now: clock.nowUtc());
    expect(r.accepted.single.serverSeq, 2);
    reopened.close();
  });

  test('backup writes a dated copy and keeps the newest N', () async {
    final dir = Directory.systemTemp.createTempSync('ft_backup');
    addTearDown(() => dir.deleteSync(recursive: true));
    store.push([SyncChange.fromRecord(task('a'))], now: clock.nowUtc());
    for (var d = 1; d <= 5; d++) {
      store.backup(dir, now: DateTime(2026, 12, d), keep: 3);
    }
    final names = dir.listSync().map((f) => f.uri.pathSegments.last).toList()
      ..sort();
    expect(names, [
      'focus-tasks-20261203.db',
      'focus-tasks-20261204.db',
      'focus-tasks-20261205.db',
    ]);
    final copy = SyncStore.open('${dir.path}/focus-tasks-20261205.db');
    expect(copy.lastSeq, 1, reason: 'backup is a usable database');
    copy.close();
  });
}
