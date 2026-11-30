import 'dart:io';

import 'package:server/server.dart';
import 'package:shelf/shelf_io.dart';

Future<void> main() async {
  final env = Platform.environment;
  final token = env['SYNC_TOKEN'];
  if (token == null || token.isEmpty) {
    stderr.writeln('SYNC_TOKEN must be set.');
    exit(64);
  }
  // DB_PATH is read here once storage lands in Milestone 7.

  final port = int.parse(env['PORT'] ?? '8080');
  final server = await serve(
    buildHandler(token: token),
    InternetAddress.anyIPv4,
    port,
  );
  stdout.writeln('Focus Tasks sync server listening on :${server.port}');
}
