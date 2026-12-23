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
/// onSubmitted like the Enter key does. The app keeps the text until the
/// Inbox is there, so this submits again until the field is empty.
Future<void> quickAdd(WidgetTester tester, String text) async {
  TextField field() => tester.widget<TextField>(
    find.widgetWithText(TextField, 'Add a task'),
  );
  field().controller!.text = text;
  await waitFor(tester, 'quick add of $text', () {
    if (field().controller!.text.isNotEmpty) field().onSubmitted!(text);
    return field().controller!.text.isEmpty;
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('log in, add tasks offline, sync, and see the calendar', (
    tester,
  ) async {
    expect(
      refreshToken,
      isNotEmpty,
      reason: 'run the test with make e2e-macos or make e2e-ios',
    );
    final api = await GatewayForwarder.open(Uri.parse(apiUrl));
    final sync = await GatewayForwarder.open(Uri.parse(powersyncUrl));
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final folder = dir.path;
    debugPrint('e2e database folder: $folder');
    addTearDown(api.stop);
    addTearDown(sync.stop);

    // With a user ID in the store the app starts with a refresh. A refresh
    // for a different user deletes the local data and stops the sync.
    final store = MemoryStore();
    await store.write('todo_grande.refreshToken', refreshToken);
    await store.write('todo_grande.userId', userId);

    await app.startApp(
      store,
      config: AppConfig(
        apiUrl: api.url,
        powersyncUrl: sync.url,
        authUrl: const String.fromEnvironment(
          'AUTH_URL',
          defaultValue: 'http://localhost:27090',
        ),
      ),
      dbPath: '$folder/e2e-${DateTime.now().microsecondsSinceEpoch}.db',
    );
    // 1. The refresh logs in the user that token.mjs made.
    await waitFor(
      tester,
      'Today of $email',
      () => find.widgetWithText(TextField, 'Add a task').evaluate().isNotEmpty,
    );
    await waitFor(
      tester,
      'first sync',
      () => find.textContaining('Synced').evaluate().isNotEmpty,
    );

    // 2. Quick add.
    await quickAdd(tester, 'Buy milk today 09:00');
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
    final context = tester.element(find.widgetWithText(TextField, 'Add a task'));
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
