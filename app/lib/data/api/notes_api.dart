import '../auth/auth_client.dart';
import 'google_api.dart' show apiCall;

/// The note routes of the api.
class NotesApi {
  NotesApi(this.auth);

  final AuthClient auth;

  /// Resolves a conflict copy. "mine" writes the copy as the next version,
  /// "theirs" deletes it.
  Future<void> resolveConflict(
    String noteId,
    String conflictId, {
    required bool keepMine,
  }) => apiCall(
    auth,
    'POST',
    '/api/notes/$noteId/conflicts/$conflictId/resolve',
    body: {'keep': keepMine ? 'mine' : 'theirs'},
  );
}
