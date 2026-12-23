import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/db/app_database.dart';

import 'harness.dart';

void main() {
  testWidgets(
    'at 1280 px the side bar has the items, lists, actions and the sync label',
    (tester) async {
      final h = await Harness.create();
      await h.pump(tester, width: 1280);
      for (final label in [
        'Today',
        'Calendar',
        'Notes',
        'Inbox',
        'Us',
        '+ Task',
        '+ Note',
        'Settings',
      ]) {
        expect(find.bySemanticsLabel(label), findsWidgets, reason: label);
      }
      expect(find.text('Synced just now · 0 pending'), findsOneWidget);
      expect(find.byKey(const ValueKey('tg-nav-bar')), findsNothing);
    },
  );

  testWidgets(
    'at 390 px the bottom nav bar shows and the sync label is under the header',
    (tester) async {
      final h = await Harness.create();
      await h.pump(tester, width: 390);
      expect(find.byKey(const ValueKey('tg-nav-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('tg-side-bar')), findsNothing);
      final label = find.text('Synced just now · 0 pending');
      expect(label, findsOneWidget);
      final header = tester.getBottomLeft(find.text('Today').first);
      expect(tester.getTopLeft(label).dy, greaterThanOrEqualTo(header.dy));
    },
  );

  testWidgets('a nav item opens its screen', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, width: 1280);
    await tester.tap(find.bySemanticsLabel('Settings').first);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Connect Google'), findsOneWidget);
  });

  testWidgets('with no calendars the side bar links to Settings', (
    tester,
  ) async {
    final h = await Harness.create();
    await h.pump(tester, width: 1280, location: '/calendar');
    await tester.tap(find.bySemanticsLabel('Connect a calendar in Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsWidgets);
    expect(find.bySemanticsLabel('Connect Google'), findsWidgets);
  });

  testWidgets('Manage lists in the side bar opens the Lists screen', (
    tester,
  ) async {
    final h = await Harness.create();
    await h.pump(tester, width: 1280);
    await tester.tap(find.bySemanticsLabel('Manage lists'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Create list'), findsOneWidget);
  });

  testWidgets('two calendars with one name show their provider', (
    tester,
  ) async {
    final h = await Harness.create();
    for (final (id, name, provider) in [
      ('c1', 'Home', 'google'),
      ('c2', 'Home', 'apple'),
      ('c3', 'Work', 'google'),
    ]) {
      h.calendar.calendars.add(
        CalendarRow(
          id: id,
          userId: me,
          googleCalendarId: id,
          provider: provider,
          name: name,
          shown: true,
          isAppCalendar: false,
        ),
      );
    }
    await h.pump(tester, location: '/calendar');
    for (final label in [
      'Show Home (Google)',
      'Show Home (Apple)',
      'Show Work',
    ]) {
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
    }
  });
}
