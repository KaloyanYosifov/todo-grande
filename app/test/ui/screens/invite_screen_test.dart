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
import 'package:todo_grande/ui/screens/invite_screen.dart';

import '../../data/auth/fakes.dart';

void main() {
  testWidgets(
    'set a password, see the secret, enter the code, then see 10 recovery codes',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final requests = <http.Request>[];
      final codes = [for (var i = 0; i < 10; i++) 'code-$i'];
      final session = Session(MemoryStore());
      await session.load();
      final auth = AuthClient(
        client: MockClient((r) async {
          requests.add(r);
          if (r.url.path == '/api/auth/invite/accept') {
            return reply({
              'otpauth_url': 'otpauth://totp/Todo%20Grande:you?secret=ABC123',
              'secret': 'ABC123',
              'totp_required': true,
            });
          }
          return reply(tokens(refresh: 'rt1', codes: codes));
        }),
        config: const AppConfig(apiUrl: 'http://api.test', powersyncUrl: ''),
        session: session,
        isWeb: false,
      );
      var done = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: paperLightTheme(),
          home: TgKitScope(
            kit: const PaperKit(),
            child: InviteScreen(
              auth: auth,
              token: 'inv1',
              onDone: () => done = true,
            ),
          ),
        ),
      );

      await tester.enterText(
        find.widgetWithText(TextField, 'Password'),
        'a long password',
      );
      await tester.tap(find.text('Set password'));
      await tester.pumpAndSettle();
      expect(jsonDecode(requests.single.body), {
        'token': 'inv1',
        'password': 'a long password',
      });
      expect(find.textContaining('ABC123'), findsWidgets);

      await tester.enterText(find.widgetWithText(TextField, 'Code'), '654321');
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(requests.last.url.path, '/api/auth/invite/confirm');
      for (final code in codes) {
        expect(find.text(code), findsOneWidget);
      }
      expect(done, isFalse);
      await tester.tap(find.text('Saved, continue'));
      expect(done, isTrue);
    },
  );
}
