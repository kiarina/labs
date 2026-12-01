import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../media.dart';

/// The way to the family's own PC (the Host), and nowhere else (Part 18).
///
/// In Spirits Garden the phone reaches the Host over WebRTC; here the lab
/// stands in for that tunnel with plain HTTP to `HOST_URL` (a web server on
/// the PC, `host_server.py`). Scripts (`sg.http`), pages (`host://`) and the
/// spirit (`host_http`) all go through [request], which takes a path only:
/// what the canvas makes can read and write the family's PC, and cannot send
/// anything to any other place.
class HostLink {
  HostLink._();

  static final instance = HostLink._();

  static const maxBody = 1 << 20;
  static const timeout = Duration(seconds: 15);

  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 5);

  Uri? get base {
    final s = env('HOST_URL');
    if (s.isEmpty) return null;
    final u = Uri.parse(s);
    return u.path.endsWith('/') ? u : u.replace(path: '${u.path}/');
  }

  /// `GET /notes`, `POST /notes` with a body... The answer:
  /// `{status, ok, json?, text?, ms}`, or `{status: 0, ok: false, error}`.
  Future<Map<String, Object?>> request(
    String method,
    String path, {
    Object? body,
    String? contentType,
  }) async {
    final sw = Stopwatch()..start();
    Map<String, Object?> fail(String error) => {
      'status': 0,
      'ok': false,
      'error': error,
      'ms': sw.elapsedMilliseconds,
    };
    final b = base;
    if (b == null) return fail('no Host connected');
    final uri = _resolve(b, path);
    if (uri == null) return fail('a path on the Host only (like /notes)');
    try {
      final req = await _client
          .openUrl(method.toUpperCase(), uri)
          .timeout(timeout);
      if (body != null) {
        final bytes = body is List<int>
            ? body
            : utf8.encode(body is String ? body : jsonEncode(body));
        if (bytes.length > maxBody) return fail('body over 1 MB');
        req.headers.contentType = contentType != null
            ? ContentType.parse(contentType)
            : body is String
            ? ContentType.text
            : ContentType.json;
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(timeout);
      final bytes = await res
          .fold<List<int>>([], (a, c) => a..addAll(c))
          .timeout(timeout);
      final text = utf8.decode(bytes, allowMalformed: true);
      Object? json;
      if ((res.headers.contentType?.mimeType ?? '').contains('json')) {
        try {
          json = jsonDecode(text);
        } on Object {
          json = null;
        }
      }
      return {
        'status': res.statusCode,
        'ok': res.statusCode >= 200 && res.statusCode < 300,
        if (json != null) 'json': json else 'text': text,
        'ms': sw.elapsedMilliseconds,
      };
    } on TimeoutException {
      return fail('the Host did not answer in ${timeout.inSeconds} s');
    } on Object catch (e) {
      return fail('the Host is not reachable ($e)');
    }
  }

  /// The raw answer, for pages (`host://` through the page server).
  Future<HttpClientResponse?> forward(
    String method,
    String path,
    Stream<List<int>> body,
    String? contentType,
  ) async {
    final b = base;
    final uri = b == null ? null : _resolve(b, path);
    if (uri == null) return null;
    // Read it whole: a chunked body is not read by every server.
    final bytes = await body.fold<List<int>>([], (a, c) => a..addAll(c));
    if (bytes.length > maxBody) return null;
    final req = await _client.openUrl(method, uri).timeout(timeout);
    if (contentType != null) {
      req.headers.set(HttpHeaders.contentTypeHeader, contentType);
    }
    req.contentLength = bytes.length;
    req.add(bytes);
    return req.close().timeout(timeout);
  }

  /// [path] under [b]; null if it would leave the Host.
  static Uri? _resolve(Uri b, String path) {
    final p = path.trim();
    if (!p.startsWith('/') || p.startsWith('//') || p.contains('://')) {
      return null;
    }
    final u = b.resolve(p.substring(1));
    if (u.scheme != b.scheme || u.host != b.host || u.port != b.port) {
      return null;
    }
    return u;
  }
}
