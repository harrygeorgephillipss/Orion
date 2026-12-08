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
