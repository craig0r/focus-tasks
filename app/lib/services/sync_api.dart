import 'dart:async';
import 'dart:convert';

import 'package:core/core.dart';
import 'package:http/http.dart' as http;

enum SyncErrorKind { network, unauthorized, server, protocol, clockDrift }

final class SyncException implements Exception {
  const new(this.kind, this.message);

  final SyncErrorKind kind;
  final String message;

  @override
  String toString() => 'SyncException($kind): $message';
}

/// HTTP client for the sync endpoints (CLAUDE.md §4).
class SyncApi {
  new(String baseUrl, this._token, {http.Client? client, Duration? timeout})
    : _base = Uri.parse(baseUrl.trim().replaceAll(RegExp(r'/+$'), '')),
      _client = client ?? http.Client(),
      _timeout = timeout ?? const Duration(seconds: 20);

  final Uri _base;
  final String _token;
  final http.Client _client;
  final Duration _timeout;

  Map<String, String> get _headers => {
    'authorization': 'Bearer $_token',
    'content-type': 'application/json',
  };

  Uri _url(String path, [Map<String, String>? query]) =>
      _base.replace(path: '${_base.path}$path', queryParameters: query);

  Future<Map<String, Object?>> _send(
    Future<http.Response> Function() call,
  ) async {
    final http.Response response;
    try {
      response = await call().timeout(_timeout);
    } on TimeoutException {
      throw const SyncException(
        SyncErrorKind.network,
        'The server did not answer in time',
      );
    } on Object catch (e) {
      throw SyncException(
        SyncErrorKind.network,
        'Could not reach the server ($e)',
      );
    }
    if (response.statusCode == 401) {
      throw const SyncException(
        SyncErrorKind.unauthorized,
        'The server rejected the token',
      );
    }
    if (response.statusCode != 200) {
      throw SyncException(
        SyncErrorKind.server,
        'Server error ${response.statusCode}',
      );
    }
    try {
      return (jsonDecode(response.body) as Map).cast<String, Object?>();
    } on Object {
      throw const SyncException(
        SyncErrorKind.protocol,
        'Unexpected response from the server',
      );
    }
  }

  /// `GET /health` (no token needed).
  Future<HealthResponse> health() async {
    final json = await _send(() => _client.get(_url('/health')));
    final health = HealthResponse.fromJson(json);
    if (health.version != protocolVersion) {
      throw SyncException(
        SyncErrorKind.protocol,
        'Server speaks protocol ${health.version}; '
        'this app needs $protocolVersion',
      );
    }
    return health;
  }

  Future<PullResponse> pull(int since, {int limit = 500}) async =>
      PullResponse.fromJson(
        await _send(
          () => _client.get(
            _url('/sync', {'since': '$since', 'limit': '$limit'}),
            headers: _headers,
          ),
        ),
      );

  Future<PushResponse> push(List<SyncChange> changes) async =>
      PushResponse.fromJson(
        await _send(
          () => _client.post(
            _url('/sync'),
            headers: _headers,
            body: jsonEncode(PushRequest(changes).toJson()),
          ),
        ),
      );

  void close() => _client.close();
}
