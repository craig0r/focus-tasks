import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:server/server.dart';
import 'package:shelf/shelf_io.dart';

/// Environment:
/// - `SYNC_TOKEN` (required): the single bearer token.
/// - `DB_PATH` (default `/data/focus-tasks.db`): SQLite file.
/// - `BACKUP_DIR` (default: `backups` next to the database): nightly
///   `VACUUM INTO` copies, newest 14 kept. Set to `off` to disable.
/// - `PORT` (default 8080).
///
/// `server --health` checks a running server on `PORT` and exits 0 if it
/// answers (used as the Docker healthcheck; the image has no curl).
Future<void> main(List<String> args) async {
  final env = Platform.environment;
  if (args.contains('--health')) exit(await _healthCheck(env));
  final token = env['SYNC_TOKEN'];
  if (token == null || token.length < 16) {
    stderr.writeln('SYNC_TOKEN must be set (at least 16 characters).');
    exit(64);
  }
  final dbPath = env['DB_PATH'] ?? '/data/focus-tasks.db';
  File(dbPath).parent.createSync(recursive: true);
  final store = SyncStore.open(dbPath);

  final backupSetting = env['BACKUP_DIR'];
  Timer? backups;
  if (backupSetting != 'off') {
    final dir = Directory(
      backupSetting ?? '${File(dbPath).parent.path}/backups',
    );
    void runBackup() {
      try {
        final file = store.backup(dir, now: const SystemClock().nowLocal());
        stdout.writeln('Backup written: ${file.path}');
      } on Object catch (e) {
        stderr.writeln('Backup failed: $e');
      }
    }

    runBackup();
    backups = Timer.periodic(const Duration(hours: 24), (_) => runBackup());
  }

  final port = int.parse(env['PORT'] ?? '8080');
  final server = await serve(
    buildHandler(token: token, store: store),
    InternetAddress.anyIPv4,
    port,
  );
  stdout.writeln(
    'Focus Tasks sync server on :${server.port}, db $dbPath, '
    'protocol $protocolVersion, last seq ${store.lastSeq}',
  );

  Future<void> shutdown(ProcessSignal signal) async {
    stdout.writeln('Shutting down ($signal)');
    backups?.cancel();
    await server.close();
    store.close();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen(shutdown);
  if (!Platform.isWindows) ProcessSignal.sigterm.watch().listen(shutdown);
}

Future<int> _healthCheck(Map<String, String> env) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  try {
    final port = env['PORT'] ?? '8080';
    final request = await client.getUrl(
      Uri.parse('http://127.0.0.1:$port/health'),
    );
    final response = await request.close().timeout(const Duration(seconds: 3));
    await response.drain<void>();
    return response.statusCode == 200 ? 0 : 1;
  } on Object {
    return 1;
  } finally {
    client.close(force: true);
  }
}
