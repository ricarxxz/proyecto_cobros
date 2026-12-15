import 'dart:convert';

import 'package:http/http.dart' as http;

/// Base URL configurable con:
/// --dart-define=API_BASE_URL=http://10.0.2.2:8001
const String apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://proyecto-cobros.onrender.com',
);

typedef UnauthorizedHandler = void Function();

class ApiSession {
  static String? token;
  static UnauthorizedHandler? onUnauthorized;
}

Map<String, String> _buildHeaders(Map<String, String>? extra) {
  final headers = <String, String>{...?extra};
  final token = ApiSession.token;
  if (token != null && token.isNotEmpty) {
    headers['Authorization'] = 'Bearer $token';
  }
  return headers;
}

void _checkUnauthorized(http.Response response, Uri url) {
  if (response.statusCode != 401) return;
  if (url.path.startsWith('/api/auth/')) return;
  ApiSession.onUnauthorized?.call();
}

Future<http.Response> apiGet(Uri url, {Map<String, String>? headers}) async {
  final response = await http.get(url, headers: _buildHeaders(headers));
  _checkUnauthorized(response, url);
  return response;
}

Future<http.Response> apiPost(
  Uri url, {
  Map<String, String>? headers,
  Object? body,
  Encoding? encoding,
}) async {
  final response = await http.post(
    url,
    headers: _buildHeaders(headers),
    body: body,
    encoding: encoding,
  );
  _checkUnauthorized(response, url);
  return response;
}
