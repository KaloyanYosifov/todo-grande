import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:todo_grande/app/config.dart';
import 'package:todo_grande/data/auth/auth_client.dart';
import 'package:todo_grande/data/auth/oidc.dart';
import 'package:todo_grande/data/auth/session.dart';
import 'package:todo_grande/ui/kit/paper/paper_kit.dart';
import 'package:todo_grande/ui/kit/paper/paper_theme.dart';
import 'package:todo_grande/ui/kit/tg_kit_scope.dart';
import 'package:todo_grande/ui/screens/login_screen.dart';

import '../../data/auth/fakes.dart';

void main() {
  late int loggedIn;
  late AuthClient auth;

  const code = OidcResult(
    code: 'c1',
    verifier: 'v1',
    redirectUri: nativeRedirectUri,
  );

  Future<void> pumpLogin(
    WidgetTester tester, {
    OidcResult? result = code,
    Future<http.Response> Function(http.Request)? handler,
  }) async {
    loggedIn = 0;
    final session = Session(MemoryStore());
    await session.load();
    auth = AuthClient(
      client: MockClient(handler ?? (_) async => reply(tokens(refresh: 'rt1'))),
      config: const AppConfig(
        apiUrl: 'http://api.test',
        powersyncUrl: '',
        authUrl: 'http://auth.test',
      ),
      session: session,
      oidc: FakeOidcFlow(result),
      isWeb: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: paperLightTheme(),
        home: TgKitScope(
          kit: const PaperKit(),
          child: LoginScreen(auth: auth, onLoggedIn: () => loggedIn++),
        ),
      ),
    );
  }

  Future<void> tapLogIn(WidgetTester tester) async {
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows one log in button', (tester) async {
    await pumpLogin(tester);
    expect(find.text('Log in'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('tap logs in', (tester) async {
    await pumpLogin(tester);
    await tapLogIn(tester);
    expect(loggedIn, 1);
  });

  testWidgets('cancel stays on the screen', (tester) async {
    await pumpLogin(tester, result: null);
    await tapLogIn(tester);
    expect(loggedIn, 0);
    expect(
      find.text('Cannot reach the login server. Try again.'),
      findsNothing,
    );
    expect(find.text('Log in'), findsOneWidget);
  });

  testWidgets('error shows a message', (tester) async {
    await pumpLogin(tester, handler: (_) async => http.Response('', 503));
    await tapLogIn(tester);
    expect(loggedIn, 0);
    expect(
      find.text('Cannot reach the login server. Try again.'),
      findsOneWidget,
    );
  });

  testWidgets('failed status shows the reason', (tester) async {
    await pumpLogin(tester);
    auth.status.value = AuthStatus.failed;
    await tester.pump();
    final reason = find.text('Your login ended. Log in again.');
    expect(reason, findsOneWidget);
    expect(
      tester.getTopLeft(reason).dy,
      lessThan(tester.getTopLeft(find.text('Log in')).dy),
    );
  });
}
