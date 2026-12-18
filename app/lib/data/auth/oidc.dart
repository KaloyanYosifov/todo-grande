export 'oidc_io.dart' if (dart.library.js_interop) 'oidc_web.dart';

/// The OIDC client of the app at the auth service.
const clientId = 'todo-grande';

/// Without `offline_access` the auth service gives no refresh token.
const scopes = ['openid', 'email', 'offline_access'];

const nativeRedirectUri = 'todogrande://auth/callback';
const nativePostLogoutUri = 'todogrande://logout';

/// The web callback page.
const webCallbackPath = '/auth/callback';

/// The page to open after the web callback: [saved] when it is a page of
/// this origin, else `/`.
String returnPath(String? saved) {
  if (saved == null ||
      !saved.startsWith('/') ||
      saved.startsWith('//') ||
      saved.startsWith(webCallbackPath)) {
    return '/';
  }
  return saved;
}

/// The result of the web callback page.
sealed class OidcCallback {
  const OidcCallback();
}

/// The authorization code, with the PKCE verifier and the redirect URI that
/// the token request must repeat.
class OidcResult extends OidcCallback {
  const OidcResult({
    required this.code,
    required this.verifier,
    required this.redirectUri,
  });

  final String code;
  final String verifier;
  final String redirectUri;
}

/// A silent login (`prompt=none`) found no session at the auth service.
class OidcLoginRequired extends OidcCallback {
  const OidcLoginRequired();
}

/// The callback page has another error, or no valid code and state.
class OidcCallbackFailed extends OidcCallback {
  const OidcCallbackFailed();
}

/// The platform part of the OIDC flow. The auth client does the token and
/// revoke calls itself.
abstract class OidcFlow {
  /// Returns `null` when the user cancels. A [silent] login asks with
  /// `prompt=none`.
  Future<OidcResult?> authorize({bool silent = false});

  /// Opens the end-session page of the auth service.
  Future<void> endSession(String? idToken);
}
