import 'package:flutter/services.dart';
import 'package:flutter_appauth/flutter_appauth.dart';

import '../../app/config.dart';
import 'auth_client.dart';
import 'oidc.dart';

OidcFlow platformOidcFlow(AppConfig config) => AppAuthOidcFlow(config);

/// The native builds have no callback page.
OidcCallback? takeCallback() => null;

/// Only the web start asks.
bool browserOnline() => true;

/// The native flow, with `flutter_appauth`.
class AppAuthOidcFlow implements OidcFlow {
  AppAuthOidcFlow(this.config, [this._appAuth = const FlutterAppAuth()]);

  final AppConfig config;
  final FlutterAppAuth _appAuth;

  // The local and e2e auth hosts use http.
  bool get _insecure => config.authUrl.startsWith('http://');

  AuthorizationServiceConfiguration get _service =>
      AuthorizationServiceConfiguration(
        authorizationEndpoint: config.auth('/authorize').toString(),
        tokenEndpoint: config.auth('/oauth/token').toString(),
        endSessionEndpoint: config.auth('/end_session').toString(),
      );

  @override
  Future<OidcResult?> authorize({bool silent = false}) async {
    try {
      final res = await _appAuth.authorize(
        AuthorizationRequest(
          clientId,
          nativeRedirectUri,
          serviceConfiguration: _service,
          scopes: scopes,
          promptValues: silent ? const ['none'] : null,
          allowInsecureConnections: _insecure,
        ),
      );
      final code = res.authorizationCode;
      final verifier = res.codeVerifier;
      if (code == null || verifier == null) {
        throw const AuthException('no_code');
      }
      return OidcResult(
        code: code,
        verifier: verifier,
        redirectUri: nativeRedirectUri,
      );
    } on FlutterAppAuthUserCancelledException {
      return null;
    } on PlatformException catch (e) {
      throw AuthException(e.code);
    }
  }

  @override
  Future<void> endSession(String? idToken) async {
    await _appAuth.endSession(
      EndSessionRequest(
        idTokenHint: idToken,
        postLogoutRedirectUrl: nativePostLogoutUri,
        serviceConfiguration: _service,
        allowInsecureConnections: _insecure,
      ),
    );
  }
}
