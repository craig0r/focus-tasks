import 'dart:convert';

import 'package:core/core.dart';
import 'package:server/server.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  final handler = buildHandler(token: 'secret');

  Future<Response> get(String path, {String? auth}) => Future.sync(
    () => handler(
      Request(
        'GET',
        Uri.parse('http://localhost$path'),
        headers: {'authorization': ?auth},
      ),
    ),
  );

  test('/health is public and reports protocol version', () async {
    final res = await get('/health');
    expect(res.statusCode, 200);
    final body = HealthResponse.fromJson(
      jsonDecode(await res.readAsString()) as Map<String, Object?>,
    );
    expect(body.ok, isTrue);
    expect(body.version, protocolVersion);
  });

  test('other paths require the bearer token', () async {
    expect((await get('/sync')).statusCode, 401);
    expect((await get('/sync', auth: 'Bearer wrong')).statusCode, 401);
    expect((await get('/sync', auth: 'Bearer secret')).statusCode, 404);
  });
}
