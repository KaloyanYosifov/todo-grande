import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../app/config.dart';
import 'session.dart';

enum LoginStep { totp, done }

/// The auth state of the app. [failed] means that the server refused the
/// stored login: the user must log in again, and the local data stays.
enum AuthStatus { loggedOut, loggedIn, failed }

/// An error code from the auth api, for example `invalid_credentials`.
class AuthException implements Exception {
  const AuthException(this.code, [this.status = 0]);

  final String code;
  final int status;

  @override
  String toString() => 'AuthException($code, $status)';
}

/// The invite step after the password: the TOTP secret to add to an app.
class InviteSetup {
  const InviteSetup({
    required this.secret,
    required this.otpauthUrl,
    required this.totpRequired,
  });

  final String secret;
  final String otpauthUrl;
  final bool totpRequired;
}

/// Talks to the go-shares auth routes. Native builds send `X-Client: native`
/// and keep the refresh token in the secure store. The web build uses the
/// HttpOnly cookie and sends `X-Requested-With: todo-grande`.
class AuthClient {
  AuthClient({
    required http.Client client,
    required this.config,
    required this.session,
    required this.isWeb,
    DateTime Function()? now,
    this.deviceName = 'Todo Grande',
  }) : _http = client,
       _now = now ?? DateTime.now {
    status.value = session.hasUser ? AuthStatus.loggedIn : AuthStatus.loggedOut;
  }

  static const csrfValue = 'todo-grande';

  final http.Client _http;
  final AppConfig config;
  final Session session;
  final bool isWeb;
  final String deviceName;
  final DateTime Function() _now;

  final status = ValueNotifier(AuthStatus.loggedOut);

  /// Runs after a revoked session cleared the login, so the app can delete
  /// the local data.
  final _revoked = StreamController<void>.broadcast();
  Stream<void> get revoked => _revoked.stream;

  String? _accessToken;
  DateTime? _expiresAt;
  String? _mfaToken;
  Future<void>? _refreshing;

  http.Client get httpClient => _http;

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (isWeb) 'X-Requested-With': csrfValue else 'X-Client': 'native',
  };

  Future<Map<String, dynamic>> _post(
    String path, [
    Map<String, Object?>? body,
  ]) async {
    final res = await _http.post(
      config.api(path),
      headers: _headers,
      body: body == null ? null : jsonEncode(body),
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

  Future<void> _takeTokens(Map<String, dynamic> json) async {
    _accessToken = json['access_token'] as String;
    _expiresAt = _now().add(
      Duration(seconds: (json['expires_in'] as num?)?.toInt() ?? 900),
    );
    await session.save(
      userId: json['user_id'] as String?,
      refreshToken: isWeb ? null : json['refresh_token'] as String?,
    );
    status.value = AuthStatus.loggedIn;
  }

  /// Logs in. It returns [LoginStep.totp] when the account needs a code.
  Future<LoginStep> login(String email, String password) async {
    final json = await _post('/api/auth/login', {
      'email': email,
      'password': password,
      'device_name': deviceName,
    });
    final mfa = json['mfa_token'] as String?;
    if (mfa != null) {
      _mfaToken = mfa;
      return LoginStep.totp;
    }
    await _takeTokens(json);
    return LoginStep.done;
  }

  /// The second step of the login, with a TOTP code or a recovery code.
  Future<void> loginTotp(String code, {bool recovery = false}) async {
    final json = await _post('/api/auth/login/totp', {
      'mfa_token': _mfaToken,
      if (recovery) 'recovery_code': code else 'code': code,
      'device_name': deviceName,
    });
    _mfaToken = null;
    await _takeTokens(json);
  }

  /// Sets the password of an invite and returns the TOTP secret.
  Future<InviteSetup> acceptInvite(String token, String password) async {
    final json = await _post('/api/auth/invite/accept', {
      'token': token,
      'password': password,
    });
    return InviteSetup(
      secret: json['secret'] as String,
      otpauthUrl: json['otpauth_url'] as String,
      totpRequired: json['totp_required'] as bool? ?? true,
    );
  }

  /// Confirms the invite with a TOTP code. It logs in and returns the
  /// recovery codes.
  Future<List<String>> confirmInvite(String token, String code) async {
    final json = await _post('/api/auth/invite/confirm', {
      'token': token,
      'code': code,
      'device_name': deviceName,
    });
    await _takeTokens(json);
    return [
      for (final c in json['recovery_codes'] as List? ?? const []) c as String,
    ];
  }

  /// Gets a new access token. Only one refresh runs at a time.
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    try {
      final json = await _post(
        '/api/auth/refresh',
        isWeb ? null : {'refresh_token': session.refreshToken},
      );
      await _takeTokens(json);
    } on AuthException catch (e) {
      if (e.code == 'session_revoked') {
        await _clear();
        _revoked.add(null);
      } else if (e.status == 401) {
        _accessToken = null;
        status.value = AuthStatus.failed;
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

  Future<void> logout() async {
    try {
      await _post(
        '/api/auth/logout',
        isWeb ? null : {'refresh_token': session.refreshToken},
      );
    } on Object {
      // The local logout runs also when the server cannot be reached.
    }
    await _clear();
  }

  Future<void> _clear() async {
    _accessToken = null;
    _expiresAt = null;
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
