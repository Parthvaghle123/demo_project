import 'dart:convert';

import 'package:http/http.dart' as http;

/// Returns the signed-in user's login token, or null if nobody is signed in.
typedef LoginTokenProvider = Future<String?> Function();

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Small JSON client for the TenBox backend. Adds the user's login token
/// as `Authorization: Bearer ...` and unwraps the `data` field.
class TenBoxApiClient {
  TenBoxApiClient({
    required this.baseUrl,
    required this.tokenProvider,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final LoginTokenProvider tokenProvider;
  final http.Client _client;

  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) async {
    final token = await tokenProvider();
    if (token == null || token.isEmpty) {
      throw ApiException('You are not signed in.');
    }

    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final http.Response res;
    try {
      res = await _client.post(
        Uri.parse('$base$path'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode(body),
      );
    } catch (e) {
      throw ApiException('Network error: $e');
    }

    Object? decoded;
    try {
      decoded = res.body.isEmpty ? null : jsonDecode(res.body);
    } catch (_) {
      decoded = null;
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      final msg = decoded is Map && decoded['message'] != null
          ? decoded['message'].toString()
          : 'Request failed (${res.statusCode})';
      throw ApiException(
        res.statusCode == 401 ? 'Session expired. Please sign in again.' : msg,
        statusCode: res.statusCode,
      );
    }

    final data = decoded is Map ? decoded['data'] : null;
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }
}
