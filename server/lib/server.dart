import 'dart:convert';

import 'package:core/core.dart';
import 'package:server/sync_store.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

export 'package:server/sync_store.dart';

/// Most changes accepted in one `POST /sync`.
const maxPushChanges = 1000;

/// Builds the full request handler. Pure function of its inputs so tests
/// can run it in-process without opening a socket.
Handler buildHandler({
  required String token,
  required SyncStore store,
  Clock clock = const SystemClock(),
  bool logRequestsToStdout = true,
}) {
  final router = Router()
    ..get('/health', _health)
    ..get('/sync', (Request r) => _pull(r, store))
    ..post('/sync', (Request r) => _push(r, store, clock));
  // Later milestone: PUT/GET /blobs/<sha256>.

  var pipeline = const Pipeline();
  if (logRequestsToStdout) pipeline = pipeline.addMiddleware(logRequests());
  return pipeline
      .addMiddleware(bearerAuth(token, publicPaths: const {'health'}))
      .addHandler(router.call);
}

Response _health(Request request) =>
    jsonResponse(const HealthResponse(version: protocolVersion).toJson());

Response _pull(Request request, SyncStore store) {
  final params = request.url.queryParameters;
  final since = int.tryParse(params['since'] ?? '0');
  final limit = int.tryParse(params['limit'] ?? '500');
  if (since == null || since < 0 || limit == null || limit < 1) {
    return jsonResponse({'error': 'bad since/limit'}, status: 400);
  }
  return jsonResponse(store.pull(since: since, limit: limit).toJson());
}

Future<Response> _push(Request request, SyncStore store, Clock clock) async {
  final PushRequest body;
  try {
    body = PushRequest.fromJson(
      (jsonDecode(await request.readAsString()) as Map).cast<String, Object?>(),
    );
  } on Object {
    return jsonResponse({'error': 'malformed body'}, status: 400);
  }
  if (body.changes.length > maxPushChanges) {
    return jsonResponse({
      'error': 'too many changes (max $maxPushChanges)',
    }, status: 413);
  }
  return jsonResponse(store.push(body.changes, now: clock.nowUtc()).toJson());
}

Response jsonResponse(Object? body, {int status = 200}) => Response(
  status,
  body: jsonEncode(body),
  headers: const {'content-type': 'application/json'},
);

/// Requires `Authorization: Bearer <token>` on every path except
/// [publicPaths] (`/health` stays open for reverse-proxy and Docker health
/// checks; it reveals only the protocol version).
Middleware bearerAuth(String token, {Set<String> publicPaths = const {}}) {
  final expected = utf8.encode('Bearer $token');
  return (inner) => (request) {
    if (publicPaths.contains(request.url.path)) return inner(request);
    final header = request.headers['authorization'];
    if (header == null || !_constantTimeEquals(utf8.encode(header), expected)) {
      return jsonResponse({'error': 'unauthorized'}, status: 401);
    }
    return inner(request);
  };
}

bool _constantTimeEquals(List<int> a, List<int> b) {
  var diff = a.length ^ b.length;
  for (var i = 0; i < a.length && i < b.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
