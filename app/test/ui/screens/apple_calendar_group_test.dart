import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:todo_grande/data/api/apple_api.dart';
import 'package:todo_grande/data/api/google_api.dart';
import 'package:todo_grande/data/db/app_database.dart';

import '../harness.dart';

const _calendars = [
  CalendarRow(
    id: 'a0',
    userId: me,
    googleCalendarId: 'https://caldav.icloud.com/1/tg/',
    provider: 'apple',
    name: 'Todo Grande',
    shown: true,
    isAppCalendar: true,
  ),
  CalendarRow(
    id: 'a1',
    userId: me,
    googleCalendarId: 'https://caldav.icloud.com/1/home/',
    provider: 'apple',
    name: 'Home',
    shown: true,
    isAppCalendar: false,
  ),
  CalendarRow(
    id: 'g1',
    userId: me,
    googleCalendarId: 'w',
    name: 'Work',
    shown: true,
    isAppCalendar: false,
  ),
];

Future<void> _openForm(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('Connect Apple Calendar'));
  await tester.pumpAndSettle();
}

Future<void> _submit(WidgetTester tester) async {
  await tester.enterText(
    find.bySemanticsLabel('Apple Account email'),
    ' me@example.com ',
  );
  await tester.enterText(
    find.bySemanticsLabel('App-specific password'),
    'abcd-efgh-ijkl-mnop',
  );
  await tester.ensureVisible(find.bySemanticsLabel('Log in to Apple Calendar'));
  await tester.tap(find.bySemanticsLabel('Log in to Apple Calendar'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('not connected: the form logs in with the app password', (
    tester,
  ) async {
    final h = await Harness.create();
    await h.pump(tester, location: '/settings', height: 1600);
    expect(find.bySemanticsLabel('Apple Account email'), findsNothing);
    await _openForm(tester);
    expect(find.textContaining('app-specific password'), findsOneWidget);
    await _submit(tester);
    expect(h.apple.calls, ['connect me@example.com abcd-efgh-ijkl-mnop']);
    expect(find.textContaining('Apple Calendar connected.'), findsOneWidget);
    expect(find.bySemanticsLabel('App-specific password'), findsNothing);

    h.settings.apple = const AppleStatusRow(id: 's', userId: me, status: 'ok');
    h.settings.changed();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Disconnect Apple Calendar'), findsOneWidget);
    expect(find.textContaining('Apple Calendar connected.'), findsNothing);

    h.settings.apple = const AppleStatusRow(
      id: 's',
      userId: me,
      status: 'revoked',
    );
    h.settings.changed();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('App-specific password'), findsOneWidget);
  });

  testWidgets('each login error has its own message', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, location: '/settings', height: 1600);
    await _openForm(tester);
    for (final (error, message) in [
      (
        const ApiException('not_app_password', 400),
        'This is not an app-specific password.',
      ),
      (
        const ApiException('apple_login_refused', 422),
        'Apple refused the login.',
      ),
      (const ApiException('apple_error', 502), 'iCloud did not answer'),
      (const ApiException('rate_limited', 429), 'Too many tries.'),
      (Exception('offline'), 'The server cannot be reached.'),
    ]) {
      h.apple.error = error;
      await _submit(tester);
      expect(find.textContaining(message), findsOneWidget);
    }
  });

  testWidgets('connected: only the Apple calendars, sync and disconnect', (
    tester,
  ) async {
    final h = await Harness.create();
    h.settings.apple = AppleStatusRow(
      id: 's',
      userId: me,
      status: 'ok',
      lastSyncedAt: DateTime(2026, 12, 6, 9, 55).toUtc().toIso8601String(),
    );
    h.calendar.calendars.addAll(_calendars);
    await h.pump(tester, location: '/settings', height: 1600);
    expect(find.text('Connected · synced 09:55'), findsOneWidget);
    expect(find.text('Apple synced 5m ago'), findsOneWidget);
    expect(find.bySemanticsLabel('Show Work from Apple'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Show Home from Apple'));
    await tester.pumpAndSettle();
    expect(h.calendar.shown, [('a1', false)]);
    await tester.tap(find.bySemanticsLabel('Sync Apple Calendar now'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Disconnect Apple Calendar'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Confirm disconnect'));
    await tester.pumpAndSettle();
    expect(h.apple.calls, ['sync-now', 'disconnect']);
  });

  testWidgets('the Google group does not list Apple calendars', (tester) async {
    final h = await Harness.create();
    h.settings.google = const GoogleStatusRow(
      id: 'g',
      userId: me,
      status: 'ok',
    );
    h.calendar.calendars.addAll(_calendars);
    await h.pump(tester, location: '/settings', height: 1600);
    expect(find.bySemanticsLabel('Show Work'), findsOneWidget);
    expect(find.bySemanticsLabel('Show Home'), findsNothing);
  });

  testWidgets('a refused password shows the message and the form', (
    tester,
  ) async {
    final h = await Harness.create();
    h.settings.apple = const AppleStatusRow(
      id: 's',
      userId: me,
      status: 'revoked',
      error: 'Apple refused the app-specific password.',
    );
    await h.pump(tester, location: '/settings', height: 1600);
    expect(
      find.text('Apple refused the app-specific password.'),
      findsOneWidget,
    );
    expect(find.text('Apple needs a new connection'), findsOneWidget);
    await _submit(tester);
    expect(h.apple.calls, hasLength(1));
  });

  testWidgets('an iCloud failure shows a warning and stays connected', (
    tester,
  ) async {
    final h = await Harness.create();
    h.settings.apple = const AppleStatusRow(
      id: 's',
      userId: me,
      status: 'ok',
      error: 'iCloud did not answer correctly.',
    );
    await h.pump(tester, location: '/settings', height: 1600);
    expect(find.text('iCloud did not answer correctly.'), findsOneWidget);
    expect(find.text('Apple does not sync now'), findsOneWidget);
    expect(find.bySemanticsLabel('Disconnect Apple Calendar'), findsOneWidget);
  });

  testWidgets('the task sheet shows an Apple error with Retry', (tester) async {
    final h = await Harness.create();
    h.tasks.rows.add(task('t1', 'Dentist', date: '2026-12-06'));
    h.tasks.appleEvents.add(
      const AppleTaskEventRow(
        id: 'e1',
        taskId: 't1',
        userId: me,
        href: 'https://caldav.icloud.com/1/tg/t1.ics',
        status: 'error',
        error: 'iCloud answered with status 403',
      ),
    );
    await h.pump(tester, location: '/task/t1');
    expect(
      find.text('Not in Apple: iCloud answered with status 403'),
      findsOneWidget,
    );
    await tester.tap(find.bySemanticsLabel('Retry Apple'));
    await tester.pumpAndSettle();
    expect(h.google.retried, ['t1']);
  });

  testWidgets('a call with no answer ends after a minute', (tester) async {
    final h = await Harness.create(
      api: (_) => Completer<http.Response>().future,
    );
    Object? error;
    unawaited(
      AppleApi(h.services.auth).syncNow().then(
        (_) {},
        onError: (Object e) {
          error = e;
        },
      ),
    );
    await tester.pump(const Duration(seconds: 59));
    expect(error, isNull);
    await tester.pump(const Duration(seconds: 2));
    expect(error, isA<TimeoutException>());
  });
}
