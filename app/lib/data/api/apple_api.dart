import '../auth/auth_client.dart';
import 'google_api.dart' show apiCall;

/// The Apple Calendar routes of the api.
class AppleApi {
  AppleApi(this._client);

  final AuthClient _client;

  /// The api waits up to 45 s for iCloud.
  static const _timeout = Duration(seconds: 60);

  /// Logs in to iCloud with an app-specific password.
  Future<void> connect({required String appleId, required String password}) =>
      apiCall(
        _client,
        'POST',
        '/api/apple/connect',
        body: {'apple_id': appleId, 'password': password},
      ).timeout(_timeout);

  Future<void> disconnect() =>
      apiCall(_client, 'POST', '/api/apple/disconnect').timeout(_timeout);

  Future<void> syncNow() =>
      apiCall(_client, 'POST', '/api/apple/sync-now').timeout(_timeout);
}
