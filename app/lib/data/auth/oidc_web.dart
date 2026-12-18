import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:web/web.dart' as web;

import '../../app/config.dart';
import 'oidc.dart';

OidcFlow platformOidcFlow(AppConfig config) => WebOidcFlow(config);

const _stateKey = 'todo_grande.oidc_state';
const _verifierKey = 'todo_grande.oidc_verifier';
const _returnKey = 'todo_grande.oidc_return';

String get _redirectUri => '${web.window.location.origin}$webCallbackPath';

/// Reads the code from the `/auth/callback` page. It returns `null` on other
/// pages, [OidcLoginRequired] when a silent login found no session, and
/// [OidcCallbackFailed] for other errors or a bad state. It changes the URL
/// back to the page that started the login, so that a reload does not use
/// the code again.
OidcCallback? takeCallback() {
  final uri = Uri.base;
  if (uri.path != webCallbackPath) return null;
  final storage = web.window.sessionStorage;
  final state = storage.getItem(_stateKey);
  final verifier = storage.getItem(_verifierKey);
  storage.removeItem(_stateKey);
  storage.removeItem(_verifierKey);
  web.window.history.replaceState(
    null,
    '',
    returnPath(storage.getItem(_returnKey)),
  );
  storage.removeItem(_returnKey);

  final query = uri.queryParameters;
  if (query['error'] == 'login_required') return const OidcLoginRequired();
  final code = query['code'];
  if (query['error'] != null ||
      code == null ||
      state == null ||
      verifier == null ||
      query['state'] != state) {
    return const OidcCallbackFailed();
  }
  return OidcResult(code: code, verifier: verifier, redirectUri: _redirectUri);
}

bool browserOnline() => web.window.navigator.onLine;

/// The web flow, with a full-page redirect. The result comes back on the
/// callback page, through [takeCallback].
class WebOidcFlow implements OidcFlow {
  WebOidcFlow(this.config);

  final AppConfig config;

  static const _chars =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';

  static String _random(int length) {
    final rnd = Random.secure();
    return String.fromCharCodes(
      List.generate(
        length,
        (_) => _chars.codeUnitAt(rnd.nextInt(_chars.length)),
      ),
    );
  }

  @override
  Future<OidcResult?> authorize({bool silent = false}) {
    final verifier = _random(64);
    final state = _random(32);
    final storage = web.window.sessionStorage;
    storage.setItem(_stateKey, state);
    storage.setItem(_verifierKey, verifier);
    final here = web.window.location;
    storage.setItem(_returnKey, '${here.pathname}${here.search}${here.hash}');
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    final url = config
        .auth('/authorize')
        .replace(
          queryParameters: {
            'response_type': 'code',
            'client_id': clientId,
            'redirect_uri': _redirectUri,
            'scope': scopes.join(' '),
            'state': state,
            'code_challenge': challenge,
            'code_challenge_method': 'S256',
            if (silent) 'prompt': 'none',
          },
        );
    web.window.location.href = url.toString();
    // The page leaves.
    return Completer<OidcResult?>().future;
  }

  @override
  Future<void> endSession(String? idToken) async {
    final url = config
        .auth('/end_session')
        .replace(
          queryParameters: {
            'client_id': clientId,
            'id_token_hint': ?idToken,
            'post_logout_redirect_uri': '${web.window.location.origin}/',
          },
        );
    web.window.location.href = url.toString();
  }
}
