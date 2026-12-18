import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:todo_grande/app/config.dart';
import 'package:todo_grande/data/auth/auth_client.dart';
import 'package:todo_grande/data/auth/oidc.dart';
import 'package:todo_grande/data/auth/session.dart';

import 'fakes.dart';

void main() {
  const config = AppConfig(
    apiUrl: 'http://api.test',
    powersyncUrl: 'http://ps.test',
    authUrl: 'http://auth.test',
  );
  const code = OidcResult(
    code: 'c1',
    verifier: 'v1',
    redirectUri: 'todogrande://auth/callback',
  );
  late List<http.Request> requests;
  late MemoryStore store;
  late Session session;
  late FakeOidcFlow oidc;
  var now = DateTime.utc(2026, 12, 6, 10);

  AuthClient client(
    Future<http.Response> Function(http.Request) handler, {
    bool web = false,
  }) {
    requests = [];
    return AuthClient(
      client: MockClient((r) {
        requests.add(r);
        return handler(r);
      }),
      config: config,
      session: session,
      oidc: oidc,
      isWeb: web,
      now: () => now,
    );
  }

  setUp(() async {
    store = MemoryStore();
    session = Session(store);
    await session.load();
    oidc = FakeOidcFlow(code);
    now = DateTime.utc(2026, 12, 6, 10);
  });

  test('login exchanges the code', () async {
    final auth = client(
      (_) async => reply(tokens(refresh: 'rt1', idToken: 'id1')),
    );
    await auth.login();
    final r = requests.single;
    expect(r.method, 'POST');
    expect(r.url.toString(), 'http://auth.test/oauth/token');
    expect(r.bodyFields, {
      'grant_type': 'authorization_code',
      'code': 'c1',
      'code_verifier': 'v1',
      'redirect_uri': 'todogrande://auth/callback',
      'client_id': 'todo-grande',
    });
    expect(session.userId, 'u1');
    expect(session.refreshToken, 'rt1');
    expect(session.idToken, 'id1');
    expect(auth.status.value, AuthStatus.loggedIn);
  });

  test('login with no refresh token fails', () async {
    final auth = client((_) async => reply(tokens()));
    await expectLater(
      auth.login(),
      throwsA(
        isA<AuthException>().having((e) => e.code, 'code', 'no_refresh_token'),
      ),
    );
    expect(session.userId, isNull);
    expect(auth.status.value, AuthStatus.loggedOut);
  });

  test('login cancelled keeps logged out', () async {
    oidc.result = null;
    final auth = client((_) async => reply(tokens(refresh: 'rt1')));
    await auth.login();
    expect(requests, isEmpty);
    expect(auth.status.value, AuthStatus.loggedOut);
  });

  test('web login keeps no refresh token in the store', () async {
    var n = 0;
    final auth = client((_) async {
      n++;
      return reply(tokens(expiresIn: 60, refresh: 'rt$n', idToken: 'id$n'));
    }, web: true);
    await auth.login();
    expect(store.values.containsKey('todo_grande.refreshToken'), isFalse);
    expect(session.refreshToken, isNull);
    expect(session.userId, 'u1');
    now = now.add(const Duration(seconds: 31));
    await auth.accessToken();
    expect(requests.last.bodyFields['grant_type'], 'refresh_token');
    expect(requests.last.bodyFields['refresh_token'], 'rt1');
  });

  test('refresh rotates the token', () async {
    await session.save(userId: 'u1', refreshToken: 'rt1');
    final auth = client((_) async => reply(tokens(refresh: 'rt2')));
    await auth.refresh();
    final r = requests.single;
    expect(r.url.toString(), 'http://auth.test/oauth/token');
    expect(r.bodyFields, {
      'grant_type': 'refresh_token',
      'refresh_token': 'rt1',
      'client_id': 'todo-grande',
    });
    expect(session.refreshToken, 'rt2');
    expect(store.values['todo_grande.refreshToken'], 'rt2');
  });

  test('invalid_grant clears and reports revoked', () async {
    await session.save(userId: 'u1', refreshToken: 'rt1');
    final auth = client((_) async => reply({'error': 'invalid_grant'}, 400));
    var revoked = 0;
    final sub = auth.revoked.listen((_) => revoked++);
    await expectLater(auth.refresh(), throwsA(isA<AuthException>()));
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(revoked, 1);
    expect(session.userId, isNull);
    expect(session.refreshToken, isNull);
    expect(store.values, isEmpty);
    expect(auth.status.value, AuthStatus.loggedOut);
  });

  Future<void> expectSessionKept(
    Future<http.Response> Function(http.Request) handler,
  ) async {
    await session.save(userId: 'u1', refreshToken: 'rt1');
    final auth = client(handler);
    var revoked = 0;
    final sub = auth.revoked.listen((_) => revoked++);
    await expectLater(auth.refresh(), throwsA(anything));
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(revoked, 0);
    expect(session.userId, 'u1');
    expect(session.refreshToken, 'rt1');
    expect(auth.status.value, AuthStatus.loggedIn);
  }

  test('other refresh errors keep the session', () async {
    await expectSessionKept((_) async => http.Response('', 503));
  });

  test('network error keeps the session', () async {
    await expectSessionKept((_) async => throw http.ClientException('down'));
  });

  test('logout revokes and ends the session', () async {
    await session.save(userId: 'u1', refreshToken: 'rt1');
    await session.save(idToken: 'id1');
    var requestsAtEnd = -1;
    oidc.onEndSession = (_) => requestsAtEnd = requests.length;
    final auth = client((_) async => http.Response('', 200));
    await auth.logout();
    final r = requests.single;
    expect(r.method, 'POST');
    expect(r.url.toString(), 'http://auth.test/revoke');
    expect(r.bodyFields, {
      'token': 'rt1',
      'token_type_hint': 'refresh_token',
      'client_id': 'todo-grande',
    });
    expect(oidc.endSessions, ['id1']);
    expect(requestsAtEnd, 1);
    expect(session.userId, isNull);
    expect(session.idToken, isNull);
    expect(auth.status.value, AuthStatus.loggedOut);
  });

  test('login of a different user clears the local data first', () async {
    await session.save(userId: 'u0');
    String? userAtClear;
    final auth = client((_) async => reply(tokens(refresh: 'rt1')))
      ..clearLocalData = () async => userAtClear = session.userId;
    await auth.login();
    expect(userAtClear, 'u0');
    expect(session.userId, 'u1');
    expect(auth.status.value, AuthStatus.loggedIn);
  });

  test('login of the same user keeps the local data', () async {
    await session.save(userId: 'u1');
    var clears = 0;
    final auth = client((_) async => reply(tokens(refresh: 'rt1')))
      ..clearLocalData = () async => clears++;
    await auth.login();
    expect(clears, 0);
  });

  test('web logout clears the local data before it leaves the page', () async {
    final events = <String>[];
    oidc.onEndSession = (_) => events.add('endSession');
    final auth = client((_) async => reply(tokens(refresh: 'rt1')), web: true)
      ..clearLocalData = () async => events.add('clear');
    await auth.login();
    await auth.logout();
    expect(events, ['clear', 'endSession']);
    expect(session.userId, isNull);
  });

  test('logout works offline', () async {
    await session.save(userId: 'u1', refreshToken: 'rt1');
    oidc.onEndSession = (_) => throw Exception('offline');
    final auth = client((_) async => throw http.ClientException('down'));
    await auth.logout();
    expect(session.userId, isNull);
    expect(session.refreshToken, isNull);
    expect(auth.status.value, AuthStatus.loggedOut);
  });

  test('accessToken refreshes when 30 s or less remain', () async {
    var n = 0;
    final auth = client((r) async {
      n++;
      return reply(
        tokens(
          access: jwt('u1', sig: 'at$n'),
          expiresIn: 60,
          refresh: 'rt$n',
        ),
      );
    });
    await session.save(userId: 'u1', refreshToken: 'rt0');
    await auth.refresh();
    now = now.add(const Duration(seconds: 29));
    expect(await auth.accessToken(), jwt('u1', sig: 'at1'));
    now = now.add(const Duration(seconds: 1));
    expect(await auth.accessToken(), jwt('u1', sig: 'at2'));
    expect(requests.last.bodyFields['grant_type'], 'refresh_token');
  });

  test('token with no subject keeps the stored user', () async {
    await session.save(userId: 'u0', refreshToken: 'rt1');
    var clears = 0;
    final auth = client(
      (_) async => reply(tokens(access: 'opaque', refresh: 'rt2')),
    )..clearLocalData = () async => clears++;
    await expectLater(
      auth.login(),
      throwsA(isA<AuthException>().having((e) => e.code, 'code', 'no_subject')),
    );
    expect(clears, 0);
    expect(session.userId, 'u0');
    expect(session.refreshToken, 'rt1');
    expect(auth.status.value, AuthStatus.loggedIn);
  });

  test('token with no subject saves nothing', () async {
    final auth = client(
      (_) async => reply(tokens(access: 'opaque', refresh: 'rt1')),
    );
    await expectLater(
      auth.login(),
      throwsA(isA<AuthException>().having((e) => e.code, 'code', 'no_subject')),
    );
    expect(session.userId, isNull);
    expect(store.values, isEmpty);
    expect(auth.status.value, AuthStatus.loggedOut);
  });

  test('logout wins over a refresh in flight', () async {
    await session.save(userId: 'u1', refreshToken: 'rt1');
    final answer = Completer<http.Response>();
    final auth = client(
      (r) => r.url.path == '/oauth/token'
          ? answer.future
          : Future.value(http.Response('', 200)),
    );
    final pending = auth.refresh();
    await Future<void>.delayed(Duration.zero);
    await auth.logout();
    answer.complete(reply(tokens(refresh: 'rt2')));
    await pending;
    expect(auth.status.value, AuthStatus.loggedOut);
    expect(session.userId, isNull);
    expect(session.refreshToken, isNull);
    expect(store.values, isEmpty);
  });

  test('token answer with no access token fails', () async {
    final auth = client((_) async => reply({'refresh_token': 'rt1'}));
    await expectLater(
      auth.login(),
      throwsA(
        isA<AuthException>().having((e) => e.code, 'code', 'no_access_token'),
      ),
    );
    expect(auth.status.value, AuthStatus.loggedOut);
  });
}
