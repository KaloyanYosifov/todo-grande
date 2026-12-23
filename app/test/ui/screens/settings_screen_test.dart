import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/auth/auth_client.dart';
import 'package:todo_grande/data/db/app_database.dart';
import 'package:todo_grande/data/sync/sync_state.dart';
import 'package:todo_grande/ui/kit/props.dart';
import 'package:todo_grande/ui/screens/settings_screen.dart';

import '../harness.dart';

void main() {
  testWidgets('not connected: Connect Google opens the URL from the api', (
    tester,
  ) async {
    final h = await Harness.create();
    await h.pump(tester, location: '/settings');
    await tester.tap(find.bySemanticsLabel('Connect Google'));
    await tester.pumpAndSettle();
    expect(h.google.calls, ['connect']);
    expect(h.opened, [h.google.connectUrl]);
  });

  testWidgets(
    'connected: status, target calendar, switches, Sync now and Disconnect',
    (tester) async {
      final h = await Harness.create();
      h.settings.google = GoogleStatusRow(
        id: 'g',
        userId: me,
        status: 'ok',
        lastSyncedAt: DateTime(2026, 12, 6, 9, 55).toUtc().toIso8601String(),
      );
      h.calendar.calendars.addAll(const [
        CalendarRow(
          id: 'c0',
          userId: me,
          googleCalendarId: 'tg',
          name: 'Todo Grande',
          shown: true,
          isAppCalendar: true,
        ),
        CalendarRow(
          id: 'c1',
          userId: me,
          googleCalendarId: 'w',
          name: 'Work',
          shown: true,
          isAppCalendar: false,
        ),
      ]);
      await h.pump(tester, location: '/settings');
      expect(find.text('Connected · synced 09:55'), findsOneWidget);
      expect(find.text('Todo Grande (made by the app)'), findsOneWidget);
      // The side bar shows the Google sync under the app sync.
      expect(find.text('Google synced 5m ago'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Show Work'));
      await tester.pumpAndSettle();
      expect(h.calendar.shown, [('c1', false)]);
      await tester.tap(find.bySemanticsLabel('Sync now'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Disconnect Google'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Confirm disconnect'));
      await tester.pumpAndSettle();
      expect(h.google.calls, ['sync-now', 'disconnect']);
    },
  );

  testWidgets('revoked: the danger alert with Reconnect Google', (
    tester,
  ) async {
    final h = await Harness.create();
    h.settings.google = const GoogleStatusRow(
      id: 'g',
      userId: me,
      status: 'revoked',
    );
    await h.pump(tester, location: '/settings');
    expect(
      find.text('Google access was revoked. Tasks do not reach Google.'),
      findsOneWidget,
    );
    await tester.tap(find.bySemanticsLabel('Reconnect Google'));
    await tester.pumpAndSettle();
    expect(h.google.calls, ['connect']);
  });

  testWidgets('the callback result shows', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, location: '/settings?google=connected');
    expect(find.text('Google connected'), findsOneWidget);
    await h.pump(tester, location: '/settings?google=error&reason=denied');
    expect(find.text('Google access was not given.'), findsOneWidget);
  });

  test('each app open sets the device zone', () async {
    final h = await Harness.create();
    await applyDeviceTimeZone(h.settings, () async => 'Europe/Sofia');
    expect(h.settings.zones, ['Europe/Sofia']);
    await applyDeviceTimeZone(h.settings, () async => 'Europe/Sofia');
    expect(h.settings.zones, ['Europe/Sofia']);
    await applyDeviceTimeZone(h.settings, () async => 'America/New_York');
    expect(h.settings.zones, ['Europe/Sofia', 'America/New_York']);
    await applyDeviceTimeZone(h.settings, () async => '');
    expect(h.settings.zones, ['Europe/Sofia', 'America/New_York']);
    h.settings.settingsRow = null;
    await applyDeviceTimeZone(h.settings, () async => 'Europe/Sofia');
    expect(h.settings.zones, ['Europe/Sofia', 'America/New_York']);
  });

  testWidgets('shared lists show their members, and Invite opens Lists', (
    tester,
  ) async {
    final h = await Harness.create();
    await h.pump(tester, location: '/settings');
    expect(find.bySemanticsLabel('Members of Us'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Make an invite link'));
    await tester.pumpAndSettle();
    expect(find.text('New list'), findsWidgets);
  });

  testWidgets('Log out asks first while changes wait for the upload', (
    tester,
  ) async {
    final h = await Harness.create();
    h.sync.value = const SyncState(
      'Offline · 2 pending',
      TgSyncKind.offline,
      pending: 2,
    );
    await h.pump(tester, location: '/settings');
    await tester.tap(find.bySemanticsLabel('Log out'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('2 changes are not on the server yet'),
      findsOneWidget,
    );
    await tester.tap(find.bySemanticsLabel('Cancel'));
    await tester.pumpAndSettle();
    expect(h.services.auth.status.value, AuthStatus.loggedIn);
  });
}
