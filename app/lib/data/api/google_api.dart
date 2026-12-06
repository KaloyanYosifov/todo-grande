import 'dart:convert';

import '../auth/auth_client.dart';

/// An error from the api, with its error code.
class ApiException implements Exception {
  const ApiException(this.code, this.status);

  final String code;
  final int status;

  @override
  String toString() => 'ApiException($code, $status)';
}

/// Throws an [ApiException] for a status of 300 or more, and returns the
/// decoded body.
Future<Map<String, dynamic>> apiCall(AuthClient auth, String method, String path, {Object? body}) async {
  final res = await auth.send(method, path, body: body);
  Map<String, dynamic> json = const {};
  if (res.body.isNotEmpty) {
    try {
      json = jsonDecode(res.body) as Map<String, dynamic>;
    } on FormatException {
      json = const {};
    }
  }
  if (res.statusCode >= 300) throw ApiException(json['error'] as String? ?? 'http_${res.statusCode}', res.statusCode);
  return json;
}

/// The Google Calendar routes of the api.
class GoogleApi {
  GoogleApi(this.auth);

  final AuthClient auth;

  /// Pushes the task to Google again after an error.
  Future<void> retryTask(String taskId) => apiCall(auth, 'POST', '/api/tasks/$taskId/google-retry');
}
