import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:todo_grande/app/config.dart';
import 'package:todo_grande/data/auth/auth_client.dart';
import 'package:todo_grande/data/auth/session.dart';
import 'package:todo_grande/ui/kit/paper/paper_kit.dart';
import 'package:todo_grande/ui/kit/paper/paper_theme.dart';
import 'package:todo_grande/ui/kit/tg_kit_scope.dart';
import 'package:todo_grande/ui/screens/login_screen.dart';

import '../../data/auth/fakes.dart';

void main() {
  late bool loggedIn;

  Future<void> pumpLogin(
    WidgetTester tester,
    Future<http.Response> Function(http.Request) handler,
  ) async {
    loggedIn = false;
    final session = Session(MemoryStore());
    await session.load();
    final auth = AuthClient(
      client: MockClient(handler),
      config: const AppConfig(apiUrl: 'http://api.test', powersyncUrl: ''),
      session: session,
      isWeb: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: paperLightTheme(),
        home: TgKitScope(
          kit: const PaperKit(),
          child: LoginScreen(auth: auth, onLoggedIn: () => loggedIn = true),
        ),
      ),
    );
  }

  Future<void> fill(WidgetTester tester) async {
    await tester.enterText(
      find.widgetWithText(TextField, 'Email'),
      'you@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'secret password',
    );
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
  }

  testWidgets('empty fields show a message and send no request', (
    tester,
  ) async {
    var calls = 0;
    await pumpLogin(tester, (r) async {
      calls++;
      return reply({});
    });
    await tester.enterText(
      find.widgetWithText(TextField, 'Email'),
      'you@example.com',
    );
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your email and password.'), findsOneWidget);
    expect(calls, 0);
  });

  testWidgets('email, password, then the TOTP step', (tester) async {
    await pumpLogin(tester, (r) async {
      if (r.url.path == '/api/auth/login') return reply({'mfa_token': 'mfa1'});
      expect(jsonDecode(r.body)['code'], '123456');
      return reply(tokens(refresh: 'rt1'));
    });
    await fill(tester);
    expect(find.widgetWithText(TextField, 'Code'), findsOneWidget);
    expect(loggedIn, isFalse);
    await tester.enterText(find.widgetWithText(TextField, 'Code'), '123456');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(loggedIn, isTrue);
  });

  testWidgets('a wrong password shows the error', (tester) async {
    await pumpLogin(
      tester,
      (_) async => reply({'error': 'invalid_credentials'}, 401),
    );
    await fill(tester);
    expect(find.text('Wrong email or password.'), findsOneWidget);
  });

  testWidgets('a locked account shows the wait message', (tester) async {
    await pumpLogin(tester, (_) async => reply({'error': 'locked'}, 429));
    await fill(tester);
    expect(find.text('Too many tries. Wait 15 minutes.'), findsOneWidget);
  });

  testWidgets('the IP rate limit asks for a short wait', (tester) async {
    await pumpLogin(tester, (_) async => reply({'error': 'rate_limited'}, 429));
    await fill(tester);
    expect(find.text('Too many tries. Wait a minute.'), findsOneWidget);
  });
}
