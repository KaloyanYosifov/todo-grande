import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../app/config.dart';
import 'oidc.dart';
import 'session.dart';

/// The auth state of the app. [failed] means that the server refused the
/// stored login: the user must log in again, and the local data stays.
enum AuthStatus { loggedOut, loggedIn, failed }

/// An error code from the auth service, for example `invalid_grant`.
class AuthException implements Exception {
  const AuthException(this.code, [this.status = 0]);

  final String code;
  final int status;

  @override
  String toString() => 'AuthException($code, $status)';
}

/// The OIDC client of the app. [oidc] gets the authorization code, and this
/// class does the token and revoke calls. Native builds keep the refresh
/// token and the ID token in the secure store. The web build keeps them in
/// memory only.
class AuthClient {
  AuthClient({
    required http.Client client,
    required this.config,
    required this.session,
    required this.oidc,
    required this.isWeb,
    DateTime Function()? now,
  }) : _http = client,
       _now = now ?? DateTime.now {
    status.value = session.hasUser ? AuthStatus.loggedIn : AuthStatus.loggedOut;
  }

  final http.Client _http;
  final AppConfig config;
  final Session session;
  final OidcFlow oidc;
  final bool isWeb;
  final DateTime Function() _now;

  final status = ValueNotifier(AuthStatus.loggedOut);

  /// Runs after a revoked session cleared the login, so the app can delete
  /// the local data.
  final _revoked = StreamController<void>.broadcast();
  Stream<void> get revoked => _revoked.stream;

  /// Deletes the local data of the last user. The app sets it. A web logout
  /// and a login of a different user wait for it.
  Future<void> Function()? clearLocalData;

  String? _accessToken;
  DateTime? _expiresAt;
  String? _webRefreshToken;
  String? _webIdToken;
  Future<void>? _refreshing;

  /// Each logout increments it, so a token answer that arrives after a
  /// logout does not log the user in again.
  int _generation = 0;

  http.Client get httpClient => _http;

  String? get _refreshToken => isWeb ? _webRefreshToken : session.refreshToken;
  String? get _idToken => isWeb ? _webIdToken : session.idToken;

  // The api CORS rules list these headers.
  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (isWeb) 'X-Requested-With': 'todo-grande' else 'X-Client': 'native',
  };

  Future<Map<String, dynamic>> _postForm(
    String path,
    Map<String, String> form,
  ) async {
    final res = await _http.post(
      config.auth(path),
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: form,
    );
    Map<String, dynamic> json = const {};
    if (res.body.isNotEmpty) {
      try {
        json = jsonDecode(res.body) as Map<String, dynamic>;
      } on FormatException {
        json = const {};
      }
    }
    if (res.statusCode >= 300) {
      throw AuthException(
        json['error'] as String? ?? 'http_${res.statusCode}',
        res.statusCode,
      );
    }
    return json;
  }

  /// The `sub` of the access token payload. The app does not check the
  /// signature, the api does.
  static String? _subject(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final payload = utf8.decode(
        base64Url.decode(base64Url.normalize(parts[1])),
      );
      return (jsonDecode(payload) as Map<String, dynamic>)['sub'] as String?;
    } on FormatException {
      return null;
    }
  }

  Future<void> _exchange(Map<String, String> form) async {
    final generation = _generation;
    final json = await _postForm('/oauth/token', {
      ...form,
      'client_id': clientId,
    });
    if (generation != _generation) return;
    final refresh = json['refresh_token'] as String?;
    if (refresh == null) throw const AuthException('no_refresh_token');
    final access = json['access_token'] as String?;
    if (access == null) throw const AuthException('no_access_token');
    final userId = _subject(access);
    if (userId == null) throw const AuthException('no_subject');
    final idToken = json['id_token'] as String?;
    _accessToken = access;
    _expiresAt = _now().add(
      Duration(seconds: (json['expires_in'] as num?)?.toInt() ?? 900),
    );
    final last = session.userId;
    if (last != null && last != userId) {
      await clearLocalData?.call();
    }
    if (isWeb) {
      _webRefreshToken = refresh;
      _webIdToken = idToken ?? _webIdToken;
      await session.save(userId: userId);
    } else {
      await session.save(
        userId: userId,
        refreshToken: refresh,
        idToken: idToken,
      );
    }
    status.value = AuthStatus.loggedIn;
  }

  /// Logs in through the auth service. Nothing changes when the user
  /// cancels. A [silent] login on the web leaves the page and comes back to
  /// the callback page.
  Future<void> login({bool silent = false}) async {
    final result = await oidc.authorize(silent: silent);
    if (result == null) return;
    await completeWebCallback(result);
  }

  /// Exchanges the code of the authorize step for tokens.
  Future<void> completeWebCallback(OidcResult result) => _exchange({
    'grant_type': 'authorization_code',
    'code': result.code,
    'code_verifier': result.verifier,
    'redirect_uri': result.redirectUri,
  });

  /// Gets a new access token. Only one refresh runs at a time.
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    final token = _refreshToken;
    if (token == null) throw const AuthException('no_refresh_token');
    try {
      await _exchange({'grant_type': 'refresh_token', 'refresh_token': token});
    } on AuthException catch (e) {
      if (e.code == 'invalid_grant') {
        await _clear();
        _revoked.add(null);
      }
      rethrow;
    }
  }

  /// The access token. It refreshes when 30 s or less remain.
  Future<String?> accessToken() async {
    final expires = _expiresAt;
    if (_accessToken == null ||
        expires == null ||
        expires.difference(_now()) <= const Duration(seconds: 30)) {
      await refresh();
    }
    return _accessToken;
  }

  /// Revokes the refresh token and ends the session at the auth service. The
  /// local logout runs also when the auth service cannot be reached.
  Future<void> logout() async {
    _generation++;
    final token = _refreshToken;
    final idToken = _idToken;
    if (token != null) {
      try {
        await _postForm('/revoke', {
          'token': token,
          'token_type_hint': 'refresh_token',
          'client_id': clientId,
        });
      } on Object {
        // Offline: the local logout still runs.
      }
    }
    // On the web, endSession leaves the page, so the local data goes first.
    if (isWeb) {
      await _clear();
      await clearLocalData?.call();
    }
    try {
      await oidc.endSession(idToken);
    } on Object {
      // Offline or cancelled: the local logout still runs.
    }
    if (!isWeb) await _clear();
  }

  Future<void> _clear() async {
    _accessToken = null;
    _expiresAt = null;
    _webRefreshToken = null;
    _webIdToken = null;
    await session.clear();
    status.value = AuthStatus.loggedOut;
  }

  /// Sends a request to the api with the access token.
  Future<http.Response> send(String method, String path, {Object? body}) async {
    final token = await accessToken();
    final request = http.Request(method, config.api(path))
      ..headers.addAll(_headers)
      ..headers['Authorization'] = 'Bearer $token';
    if (body != null) request.body = jsonEncode(body);
    return http.Response.fromStream(await _http.send(request));
  }
}
