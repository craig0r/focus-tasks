import 'dart:convert';

import 'package:core/core.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

/// Builds the full request handler. Pure function of config so tests can run
/// it in-process without opening a socket.
Handler buildHandler({required String token}) {
  final router = Router()..get('/health', _health);
  // Milestone 7: GET/POST /sync, PUT/GET /blobs/<sha256>.

  return const Pipeline()
      .addMiddleware(logRequests())
      .addMiddleware(bearerAuth(token, publicPaths: const {'health'}))
      .addHandler(router.call);
}

Response _health(Request request) =>
    jsonResponse(const HealthResponse(version: protocolVersion).toJson());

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
