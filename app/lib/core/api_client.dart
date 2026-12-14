import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'models.dart';

class ApiException implements Exception {
  const ApiException(this.status, this.code, this.message, [this.details]);
  final int status;
  final String code;
  final String message;
  final Json? details;

  bool get isNetwork => status == 0;
  bool get isAuth => status == 401;

  @override
  String toString() => message;
}

/// Thin JSON client for the EPISTO server. Tokens travel only in the
/// Authorization header, never in URLs.
class ApiClient {
  ApiClient({required String baseUrl, this.token, http.Client? client})
      : baseUrl = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl,
        _http = client ?? http.Client();

  final String baseUrl;
  String? token;
  final http.Client _http;
  static const _timeout = Duration(seconds: 20);

  Uri uri(String path, [Map<String, String>? query]) {
    final u = Uri.parse('$baseUrl$path');
    return query == null || query.isEmpty ? u : u.replace(queryParameters: {...u.queryParameters, ...query});
  }

  Map<String, String> get _headers => {
        'accept': 'application/json',
        if (token != null) 'authorization': 'Bearer $token',
      };

  Map<String, String> get authHeaders => {if (token != null) 'authorization': 'Bearer $token'};

  String mediaUrl(String mediaId) => '$baseUrl/v1/media/$mediaId';

  Future<Json> get(String path, {Map<String, String>? query}) => _send(() => _http.get(uri(path, query), headers: _headers));

  Future<Json> post(String path, [Json? body]) => _send(() => _http.post(
        uri(path),
        headers: {..._headers, 'content-type': 'application/json'},
        body: jsonEncode(body ?? const <String, dynamic>{}),
      ));

  Future<Json> patch(String path, Json body) => _send(() => _http.patch(
        uri(path),
        headers: {..._headers, 'content-type': 'application/json'},
        body: jsonEncode(body),
      ));

  Future<Json> put(String path, Json body) => _send(() => _http.put(
        uri(path),
        headers: {..._headers, 'content-type': 'application/json'},
        body: jsonEncode(body),
      ));

  Future<Json> delete(String path) => _send(() => _http.delete(uri(path), headers: _headers));

  Future<Json> upload(String path, Uint8List bytes, String contentType, {Map<String, String>? query}) => _send(
        () => _http.post(uri(path, query), headers: {..._headers, 'content-type': contentType}, body: bytes),
        timeout: const Duration(minutes: 2),
      );

  /// Streams a file to the server (attachments): it is never read whole into memory.
  Future<Json> uploadFile(String path, File file, int length, String contentType, {Map<String, String>? query}) => _send(
        () async {
          final req = http.StreamedRequest('POST', uri(path, query))
            ..headers.addAll({..._headers, 'content-type': contentType})
            ..contentLength = length;
          file.openRead().listen(req.sink.add, onError: req.sink.addError, onDone: req.sink.close, cancelOnError: true);
          return http.Response.fromStream(await _http.send(req));
        },
        // Slow mobile data: give a large file time.
        timeout: Duration(seconds: 60 + length ~/ (64 * 1024)),
      );

  /// Downloads an attachment into [to] (via a temporary file next to it).
  Future<void> download(String path, File to) async {
    final part = File('${to.path}.part');
    http.StreamedResponse res;
    try {
      res = await _http.send(http.Request('GET', uri(path))..headers.addAll(authHeaders)).timeout(_timeout);
    } on TimeoutException {
      throw const ApiException(0, 'timeout', 'The download did not start. Check your connection.');
    } on SocketException {
      throw const ApiException(0, 'offline', 'You appear to be offline.');
    } on http.ClientException catch (e) {
      throw ApiException(0, 'network', 'Could not reach the server (${e.message}).');
    }
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw ApiException(
        res.statusCode,
        res.statusCode == 410 ? 'gone' : 'http_${res.statusCode}',
        res.statusCode == 404 || res.statusCode == 410 ? 'This file is no longer on the server.' : 'The server returned an error (${res.statusCode}).',
      );
    }
    try {
      final sink = part.openWrite();
      await res.stream.timeout(const Duration(seconds: 60)).pipe(sink);
      await part.rename(to.path);
    } catch (e) {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      if (e is TimeoutException) throw const ApiException(0, 'timeout', 'The download stalled. Try again.');
      rethrow;
    }
  }

  Future<Json> _send(Future<http.Response> Function() run, {Duration timeout = _timeout}) async {
    http.Response res;
    try {
      res = await run().timeout(timeout);
    } on TimeoutException {
      throw const ApiException(0, 'timeout', 'The server took too long to answer. Check your connection.');
    } on SocketException {
      throw const ApiException(0, 'offline', 'You appear to be offline.');
    } on http.ClientException catch (e) {
      throw ApiException(0, 'network', 'Could not reach the server (${e.message}).');
    } on HandshakeException {
      throw const ApiException(0, 'tls', 'Secure connection to the server failed.');
    }
    Json body = <String, dynamic>{};
    if (res.body.isNotEmpty) {
      try {
        body = jMap(jsonDecode(res.body));
      } catch (_) {
        body = <String, dynamic>{};
      }
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return body;
    final err = jMap(body['error']);
    throw ApiException(
      res.statusCode,
      jStr(err['code'], 'http_${res.statusCode}'),
      jStr(err['message'], 'The server returned an error (${res.statusCode}).'),
      err['details'] is Map ? jMap(err['details']) : null,
    );
  }

  void close() => _http.close();
}
