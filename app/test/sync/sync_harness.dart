import 'package:core/core.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:focus_tasks/data/app_services.dart';
import 'package:focus_tasks/data/db/database.dart';
import 'package:focus_tasks/data/db/mappers.dart';
import 'package:focus_tasks/services/sync_api.dart';
import 'package:focus_tasks/services/sync_engine.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:server/server.dart';
import 'package:shelf/shelf.dart' as shelf;

const syncToken = 'test-token-0123456789';
const syncUrl = 'https://sync.test';

/// The real sync server, in-process.
class FakeServer {
  new({Clock? clock})
    : store = SyncStore.inMemory(),
      clock = clock ?? FixedClock.local(2026, 12, 2, 9) {
    handler = buildHandler(
      token: syncToken,
      store: store,
      clock: this.clock,
      logRequestsToStdout: false,
    );
  }

  final SyncStore store;
  final Clock clock;
  late final shelf.Handler handler;
  int requests = 0;

  /// An http client whose requests go straight to [handler].
  http.Client client() => MockClient((request) async {
    requests++;
    final response = await handler(
      shelf.Request(
        request.method,
        request.url,
        headers: request.headers,
        body: request.body,
      ),
    );
    return http.Response(
      await response.readAsString(),
      response.statusCode,
      headers: response.headers,
    );
  });

  SyncApi api({String token = syncToken}) =>
      SyncApi(syncUrl, token, client: client());

  void close() => store.close();
}

/// One installation of the app: its own database, clock and HLC node.
class Device {
  new _(this.name, this.db, this.clock, this.services);

  static Future<Device> create(String name, {FixedClock? clock}) async {
    // Several databases at once is the point of these tests.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = AppDatabase(NativeDatabase.memory());
    final c = clock ?? FixedClock.local(2026, 12, 2, 9);
    return Device._(name, db, c, await AppServices.open(db, c));
  }

  final String name;
  final AppDatabase db;
  final FixedClock clock;
  final AppServices services;

  Future<SyncReport> sync(FakeServer server, {int batchSize = 500}) =>
      SyncEngine(
        services.sync,
        server.api(),
        batchSize: batchSize,
        afterPull: () async {
          await services.ensureDefaultList();
        },
      ).run();

  Future<List<Task>> tasks() async => [
    for (final r in await (db.select(
      db.tasks,
    )..where((t) => t.deleted.equals(false))).get())
      taskFromRow(r),
  ];

  Future<List<Task>> allTasksIncludingDeleted() async => [
    for (final r in await db.select(db.tasks).get()) taskFromRow(r),
  ];

  Future<List<TaskList>> lists() => services.lists.allLists();

  Future<String> defaultListId() => services.ensureDefaultList();

  Future<Task> addTask(String title) async =>
      await services.tasks.create(listId: await defaultListId(), title: title);

  /// Comparable snapshot of every synced table (sync columns included).
  Future<Map<String, Object?>> snapshot() async {
    List<Map<String, Object?>> rows(List<SyncedRecord> rs) =>
        (rs.map((r) => r.toJson()).toList()
          ..sort((a, b) => '${a['id']}'.compareTo('${b['id']}')));
    return {
      'lists': rows([
        for (final r in await db.select(db.taskLists).get()) listFromRow(r),
      ]),
      'groups': rows([
        for (final r in await db.select(db.listGroups).get()) groupFromRow(r),
      ]),
      'tasks': rows([
        for (final r in await db.select(db.tasks).get()) taskFromRow(r),
      ]),
      'steps': rows([
        for (final r in await db.select(db.steps).get()) stepFromRow(r),
      ]),
      'pomodoro': rows([
        for (final r in await db.select(db.pomodoroSessions).get())
          pomodoroFromRow(r),
      ]),
      'settings': rows([
        for (final r in await db.select(db.settings).get()) settingFromRow(r),
      ]),
    };
  }

  Future<void> close() => db.close();
}
