// Runs against the e2e stack. Start it with `make e2e-macos` or `make e2e-ios`.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:todo_grande/app/app_scope.dart';
import 'package:todo_grande/app/config.dart';
import 'package:todo_grande/main.dart' as app;

import 'forwarder.dart';
import 'helpers.dart';

/// Types into the quick-add field and submits it. A second submit through
/// the test text input does not reach the field on macOS, so this calls
/// onSubmitted like the Enter key does.
Future<void> quickAdd(WidgetTester tester, String text) async {
  final field = tester.widget<TextField>(
    find.widgetWithText(TextField, 'Quick add'),
  );
  field.controller!.text = text;
  field.onSubmitted!(text);
  await tester.pump();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('log in, add tasks offline, sync, and see the calendar', (
    tester,
  ) async {
    final secret = await acceptInvite();
    final api = await GatewayForwarder.open(Uri.parse(apiUrl));
    final sync = await GatewayForwarder.open(Uri.parse(powersyncUrl));
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final folder = dir.path;
    debugPrint('e2e database folder: $folder');
    addTearDown(api.stop);
    addTearDown(sync.stop);

    await app.startApp(
      MemoryStore(),
      config: AppConfig(apiUrl: api.url, powersyncUrl: sync.url),
      dbPath: '$folder/e2e-${DateTime.now().microsecondsSinceEpoch}.db',
    );
    await waitFor(
      tester,
      'login screen',
      () => find.text('Log in').evaluate().isNotEmpty,
    );

    // 1. Log in with TOTP. The invite used the current step.
    await tester.enterText(
      find.widgetWithText(TextField, 'Email'),
      inviteEmail,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      password,
    );
    await tester.tap(find.text('Log in'));
    await waitFor(
      tester,
      'TOTP step',
      () => find.widgetWithText(TextField, 'Code').evaluate().isNotEmpty,
    );
    await nextStep();
    await tester.enterText(
      find.widgetWithText(TextField, 'Code'),
      totp(secret, DateTime.now()),
    );
    await tester.tap(find.text('Verify'));
    await waitFor(
      tester,
      'Today',
      () => find.widgetWithText(TextField, 'Quick add').evaluate().isNotEmpty,
    );
    await waitFor(
      tester,
      'first sync',
      () => find.textContaining('Synced').evaluate().isNotEmpty,
    );

    // 2. Quick add.
    await quickAdd(tester, 'Buy milk 09:00');
    await waitFor(
      tester,
      'Buy milk in Today',
      () => find.text('Buy milk').evaluate().isNotEmpty,
    );

    await waitFor(
      tester,
      'Buy milk uploaded',
      () => find
          .textContaining(RegExp(r'^Synced .* · 0 pending$'))
          .evaluate()
          .isNotEmpty,
    );

    // 3. Offline.
    await api.stop();
    await sync.stop();
    await waitFor(
      tester,
      'offline label',
      () => find.text('Offline · 0 pending').evaluate().isNotEmpty,
    );
    await quickAdd(tester, 'Call landlord');
    await waitFor(
      tester,
      'Call landlord in Today',
      () => find.text('Call landlord').evaluate().isNotEmpty,
    );
    await waitFor(
      tester,
      'one pending',
      () => find.text('Offline · 1 pending').evaluate().isNotEmpty,
    );

    // 4. Online again.
    await api.start();
    await sync.start();
    await waitFor(
      tester,
      'synced',
      () => find.textContaining('Synced').evaluate().isNotEmpty,
      timeout: const Duration(seconds: 20),
    );
    final context = tester.element(find.widgetWithText(TextField, 'Quick add'));
    final token = await AppScope.of(context).auth.accessToken();
    expect(await serverHasTask(token!, 'Call landlord', folder), isTrue);

    // 5. The calendar shows the dated task as a block. A window under 840 px
    // wide (the iPhone, a small macOS window) uses the day view instead of
    // the week view.
    await tester.tap(find.bySemanticsLabel('Calendar').first);
    await waitFor(
      tester,
      'week or day view',
      () =>
          find.byKey(const ValueKey('week-view')).evaluate().isNotEmpty ||
          find.byKey(const ValueKey('day-view')).evaluate().isNotEmpty,
    );
    await waitFor(
      tester,
      'Buy milk block',
      () => find.bySemanticsLabel(RegExp('^Buy milk')).evaluate().isNotEmpty,
    );
  });
}
