import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/app/config.dart';
import 'package:todo_grande/data/auth/auth_client.dart';
import 'package:todo_grande/data/auth/oidc_io.dart';

class _FakeAppAuth implements FlutterAppAuth {
  _FakeAppAuth(this.onAuthorize);

  final Future<AuthorizationResponse> Function() onAuthorize;

  @override
  Future<AuthorizationResponse> authorize(AuthorizationRequest request) =>
      onAuthorize();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const config = AppConfig(
    apiUrl: 'http://api.test',
    powersyncUrl: '',
    authUrl: 'http://auth.test',
  );

  test('a platform error is an AuthException', () async {
    final flow = AppAuthOidcFlow(
      config,
      _FakeAppAuth(
        () async => throw FlutterAppAuthPlatformException(
          code: 'authorize_failed',
          platformErrorDetails: FlutterAppAuthPlatformErrorDetails(),
        ),
      ),
    );
    await expectLater(flow.authorize(), throwsA(isA<AuthException>()));
  });

  test('an answer with no code is an AuthException', () async {
    final flow = AppAuthOidcFlow(
      config,
      _FakeAppAuth(() async => const AuthorizationResponse()),
    );
    await expectLater(
      flow.authorize(),
      throwsA(isA<AuthException>().having((e) => e.code, 'code', 'no_code')),
    );
  });
}
