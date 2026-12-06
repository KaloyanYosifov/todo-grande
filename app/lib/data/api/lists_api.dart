import '../auth/auth_client.dart';
import 'google_api.dart' show apiCall;

class Invite {
  const Invite({required this.code, required this.expiresAt});

  final String code;
  final DateTime? expiresAt;
}

/// The list sharing routes of the api.
class ListsApi {
  ListsApi(this.auth);

  final AuthClient auth;

  Future<Invite> createInvite(String listId) async {
    final json = await apiCall(auth, 'POST', '/api/lists/$listId/invites');
    return Invite(
      code: json['code'] as String,
      expiresAt: DateTime.tryParse(json['expires_at'] as String? ?? ''),
    );
  }

  /// Joins the list of the code and returns its id.
  Future<String> join(String code) async {
    final json = await apiCall(
      auth,
      'POST',
      '/api/lists/join',
      body: {'code': code},
    );
    return json['list_id'] as String;
  }

  /// Removes a member. A member who removes itself leaves the list.
  Future<void> removeMember(String listId, String userId) =>
      apiCall(auth, 'DELETE', '/api/lists/$listId/members/$userId');
}
