import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/app/router.dart';
import 'package:todo_grande/data/auth/auth_client.dart';

import '../ui/harness.dart';

void main() {
  testWidgets('failed status opens the login screen', (tester) async {
    final h = await Harness.create();
    h.services.auth.status.value = AuthStatus.failed;
    await h.pump(tester);
    expect(find.text('Your login ended. Log in again.'), findsOneWidget);
    expect(find.text('Log in'), findsOneWidget);
  });

  testWidgets('logged in on /login goes to Today', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, location: Routes.login);
    expect(find.text('Log in'), findsNothing);
  });
}
