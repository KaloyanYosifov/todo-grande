import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/db/app_database.dart';
import 'package:todo_grande/data/repos/calendar_repo.dart';

import '../harness.dart';

Future<Harness> seeded() async {
  final h = await Harness.create();
  h.calendar.calendars.add(
    const CalendarRow(
      id: 'c1',
      userId: me,
      googleCalendarId: 'work@x',
      name: 'Work',
      color: 'work',
      shown: true,
      isAppCalendar: false,
    ),
  );
  h.tasks.rows.add(task('t1', 'Dentist', date: '2026-12-03', time: '09:00'));
  h.calendar.items.addAll([
    CalendarItem(
      kind: CalendarItemKind.task,
      id: 't1',
      title: 'Dentist',
      start: DateTime(2026, 12, 3, 9),
      end: DateTime(2026, 12, 3, 10),
      allDay: false,
      colorKey: 'task',
    ),
    CalendarItem(
      kind: CalendarItemKind.event,
      id: 'e1',
      title: 'Standup',
      start: DateTime(2026, 12, 4, 11),
      end: DateTime(2026, 12, 4, 11, 30),
      allDay: false,
      colorKey: 'work',
      calendarName: 'Work',
    ),
  ]);
  return h;
}

void main() {
  testWidgets('the Day, Week and Month tabs switch the view', (tester) async {
    final h = await seeded();
    await h.pump(tester, location: '/calendar?view=week&date=2026-12-06');
    expect(find.byKey(const ValueKey('week-view')), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Month'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('month-view')), findsOneWidget);
    expect(find.bySemanticsLabel('Dentist'), findsOneWidget);
    expect(find.text('Nov 30'), findsOneWidget);
    expect(find.text('Jan 1'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Day'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('day-view')), findsOneWidget);
  });

  testWidgets('previous and next move by one unit, and Today returns', (
    tester,
  ) async {
    final h = await seeded();
    await h.pump(tester, location: '/calendar?view=week&date=2026-12-06');
    expect(find.text('Nov – Dec 2026'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Next'));
    await tester.pumpAndSettle();
    expect(find.text('December 2026'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Previous'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Previous'));
    await tester.pumpAndSettle();
    expect(find.text('November 2026'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Go to today'));
    await tester.pumpAndSettle();
    expect(find.text('Nov – Dec 2026'), findsOneWidget);
  });

  for (final (view, width) in [
    ('month', 1280.0),
    ('week', 1280.0),
    ('day', 1280.0),
    ('month', 390.0),
    ('day', 390.0),
  ]) {
    testWidgets('the arrows stay in place: $view at $width', (tester) async {
      final h = await seeded();
      await h.pump(
        tester,
        width: width,
        location: '/calendar?view=$view&date=2026-05-06',
      );
      final next = find.bySemanticsLabel('Next');
      final at = tester.getCenter(next);
      for (var i = 0; i < 40; i++) {
        await tester.tapAt(at);
        await tester.pumpAndSettle();
        expect(tester.getCenter(next), at, reason: 'after ${i + 1} taps');
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a calendar toggle writes calendars.shown', (tester) async {
    final h = await seeded();
    await h.pump(tester, location: '/calendar?view=week&date=2026-12-06');
    await tester.tap(find.bySemanticsLabel('Show Work'));
    await tester.pumpAndSettle();
    expect(h.calendar.shown, [('c1', false)]);
    expect(find.bySemanticsLabel(RegExp('^Standup')), findsNothing);
  });

  testWidgets('the side bar has no toggle for the app calendar', (
    tester,
  ) async {
    final h = await seeded();
    h.calendar.calendars.add(
      const CalendarRow(
        id: 'c2',
        userId: me,
        googleCalendarId: 'app@x',
        name: 'Todo Grande',
        shown: true,
        isAppCalendar: true,
      ),
    );
    await h.pump(tester, location: '/calendar?view=week&date=2026-12-06');
    expect(find.bySemanticsLabel('Show Work'), findsOneWidget);
    expect(find.bySemanticsLabel('Show Todo Grande'), findsNothing);
  });

  testWidgets(
    'a task block opens the task sheet, and an event shows Make task',
    (tester) async {
      final h = await seeded();
      await h.pump(tester, location: '/calendar?view=week&date=2026-12-06');
      await tester.tap(find.bySemanticsLabel(RegExp('^Dentist')));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Save task'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel(RegExp('^Standup')));
      await tester.pumpAndSettle();
      expect(find.text('Work'), findsWidgets);
      expect(find.text('11:00 – 11:30'), findsOneWidget);
      expect(find.text('read only'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Make task'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Standup'), findsOneWidget);
    },
  );

  testWidgets('dragging a task block changes its date and time', (
    tester,
  ) async {
    final h = await seeded();
    await h.pump(tester, location: '/calendar?view=week&date=2026-12-06');
    final block = find.bySemanticsLabel(RegExp('^Dentist'));
    final columnWidth = tester
        .getSize(find.byKey(const ValueKey('day-column-2026-12-03')))
        .width;
    await tester.drag(block, Offset(columnWidth, 44 * 2));
    await tester.pumpAndSettle();
    final row = h.tasks.rows.single;
    expect(row.date, '2026-12-04');
    expect(row.time, '11:00');
  });

  testWidgets('a phone shows the day view with the week strip', (tester) async {
    final h = await seeded();
    await h.pump(
      tester,
      width: 390,
      location: '/calendar?view=week&date=2026-12-03',
    );
    expect(find.byKey(const ValueKey('day-view')), findsOneWidget);
    expect(find.byKey(const ValueKey('week-strip')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Dentist')), findsOneWidget);
  });
}
