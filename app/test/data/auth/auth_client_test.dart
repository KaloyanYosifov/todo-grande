import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:todo_grande/app/config.dart';
import 'package:todo_grande/data/auth/auth_client.dart';
import 'package:todo_grande/data/auth/session.dart';

import 'fakes.dart';

void main() {
  const config = AppConfig(
    apiUrl: 'http://api.test',
    powersyncUrl: 'http://ps.test',
  );
  late List<http.Request> requests;
  late MemoryStore store;
  late Session session;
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
      isWeb: web,
      now: () => now,
    );
  }

  setUp(() async {
    store = MemoryStore();
    session = Session(store);
    await session.load();
    now = DateTime.utc(2026, 12, 6, 10);
  });

  test('login with no TOTP stores the access token in memory', () async {
    final auth = client((_) async => reply(tokens(refresh: 'rt1')));
    expect(await auth.login('you@example.com', 'pw'), LoginStep.done);
    expect(await auth.accessToken(), 'at1');
    expect(store.values.values, isNot(contains('at1')));
    expect(session.userId, 'u1');
    expect(auth.status.value, AuthStatus.loggedIn);
  });

  test('login with mfa_token needs loginTotp', () async {
    final auth = client((r) async {
      if (r.url.path == '/api/auth/login') return reply({'mfa_token': 'mfa1'});
      expect(jsonDecode(r.body), containsPair('mfa_token', 'mfa1'));
      expect(jsonDecode(r.body), containsPair('code', '123456'));
      return reply(tokens(refresh: 'rt1'));
    });
    expect(await auth.login('you@example.com', 'pw'), LoginStep.totp);
    expect(auth.status.value, AuthStatus.loggedOut);
    await auth.loginTotp('123456');
    expect(requests.last.url.path, '/api/auth/login/totp');
    expect(auth.status.value, AuthStatus.loggedIn);
  });

  test('native refresh sends X-Client and the refresh token, then stores the new one', () async {
    await session.save(userId: 'u1', refreshToken: 'rt1');
    final auth = client(
      (_) async => reply(tokens(access: 'at2', refresh: 'rt2')),
    );
    await auth.refresh();
    final r = requests.single;
    expect(r.url.toString(), 'http://api.test/api/auth/refresh');
    expect(r.headers['X-Client'], 'native');
    expect(jsonDecode(r.body), {'refresh_token': 'rt1'});
    expect(session.refreshToken, 'rt2');
    expect(store.values['todo_grande.refreshToken'], 'rt2');
    expect(await auth.accessToken(), 'at2');
  });

  test('web refresh sends X-Requested-With, no token in the body, and stores no refresh token', () async {
    await session.save(userId: 'u1');
    final auth = client((_) async => reply(tokens(access: 'at2')), web: true);
    await auth.refresh();
    final r = requests.single;
    expect(r.headers['X-Requested-With'], 'todo-grande');
    expect(r.headers.containsKey('X-Client'), isFalse);
    expect(r.body, isEmpty);
    expect(store.values.keys.where((k) => k.contains('refresh')), isEmpty);
    expect(await auth.accessToken(), 'at2');
  });

  test('session_revoked from refresh clears the session', () async {
    await session.save(userId: 'u1', refreshToken: 'rt1');
    final auth = client((_) async => reply({'error': 'session_revoked'}, 401));
    await expectLater(auth.refresh(), throwsA(isA<AuthException>()));
    expect(session.userId, isNull);
    expect(session.refreshToken, isNull);
    expect(store.values, isEmpty);
    expect(auth.status.value, AuthStatus.loggedOut);
  });

  test('accessToken refreshes when 30 s or less remain', () async {
    var n = 0;
    final auth = client((r) async {
      n++;
      return reply(tokens(access: 'at$n', expiresIn: 60, refresh: 'rt$n'));
    });
    await auth.login('you@example.com', 'pw');
    now = now.add(const Duration(seconds: 29));
    expect(await auth.accessToken(), 'at1');
    now = now.add(const Duration(seconds: 1));
    expect(await auth.accessToken(), 'at2');
    expect(requests.last.url.path, '/api/auth/refresh');
  });
}
