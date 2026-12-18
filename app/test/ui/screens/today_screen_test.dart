import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/repos/calendar_repo.dart';

import '../harness.dart';

void main() {
  Future<Harness> seeded() async {
    final h = await Harness.create();
    final doneAt = DateTime(2026, 12, 6, 9).toUtc().toIso8601String();
    h.tasks.rows.addAll([
      task('t1', 'Old bill', date: '2026-12-01'),
      task('t2', 'Buy milk', date: '2026-12-06'),
      task('t3', 'Call mom', date: '2026-12-06', time: '18:00'),
      task('t4', 'Walk', date: '2026-12-06', doneAt: doneAt),
      task('t5', 'Read', date: '2026-12-05', doneAt: doneAt),
    ]);
    h.calendar.items.add(
      CalendarItem(
        kind: CalendarItemKind.event,
        id: 'e1',
        title: 'Standup',
        start: DateTime(2026, 12, 6, 11),
        end: DateTime(2026, 12, 6, 11, 30),
        allDay: false,
        colorKey: 'work',
        calendarName: 'Work',
      ),
    );
    return h;
  }

  testWidgets('the summary board shows done, overdue and the next event', (
    tester,
  ) async {
    final h = await seeded();
    await h.pump(tester);
    expect(find.text('2 of 5 done'), findsOneWidget);
    expect(find.text('Overdue'), findsWidgets);
    expect(find.text('11:00 Standup'), findsOneWidget);
  });

  testWidgets('previous and next show another day, and the date returns', (
    tester,
  ) async {
    final h = await seeded();
    await h.pump(tester);
    expect(find.text('Sun 6 Dec'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Previous day'));
    await tester.pumpAndSettle();
    expect(find.text('Yesterday'), findsWidgets);
    // Another day has no overdue rows; it shows what was done on it.
    expect(find.text('Old bill'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Go to today'));
    await tester.pumpAndSettle();
    expect(find.text('Old bill'), findsOneWidget);
  });

  testWidgets('the list filter shows the rows of one list', (tester) async {
    final h = await seeded();
    h.tasks.rows.add(task('t8', 'Plan trip', list: 'us', date: '2026-12-06'));
    await h.pump(tester);
    expect(find.text('Buy milk'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Filter by list'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Us').last);
    await tester.pumpAndSettle();
    expect(find.text('Plan trip'), findsOneWidget);
    expect(find.text('Buy milk'), findsNothing);
    expect(find.text('Standup'), findsNothing);
  });

  testWidgets('a list in the side bar opens Today for that list', (
    tester,
  ) async {
    final h = await seeded();
    h.tasks.rows.add(task('t8', 'Plan trip', list: 'us', date: '2026-12-06'));
    await h.pump(tester, width: 1280);
    await tester.tap(find.bySemanticsLabel('Us').first);
    await tester.pumpAndSettle();
    expect(find.text('Plan trip'), findsOneWidget);
    expect(find.text('Buy milk'), findsNothing);
    await tester.enterText(find.bySemanticsLabel('Add a task'), 'Pack bags');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(h.tasks.created.last.listId, 'us');
  });

  testWidgets('at midnight Today shows the next day', (tester) async {
    var clock = testNow;
    final h = await Harness.create(now: () => clock);
    h.tasks.rows.addAll([
      task('t2', 'Buy milk', date: '2026-12-06'),
      task(
        't4',
        'Walk',
        date: '2026-12-06',
        doneAt: testNow.toUtc().toIso8601String(),
      ),
    ]);
    await h.pump(tester);
    expect(find.text('Walk'), findsOneWidget);
    clock = DateTime(2026, 12, 7, 0, 0, 1);
    await tester.pump(const Duration(hours: 14, seconds: 2));
    await tester.pump();
    expect(find.text('Walk'), findsNothing);
    expect(find.textContaining('was due'), findsOneWidget);
  });

  testWidgets('rows are grouped as Overdue, Today and Done', (tester) async {
    final h = await seeded();
    await h.pump(tester);
    Finder group(String title) =>
        find.descendant(of: find.byType(ListView), matching: find.text(title));
    final overdue = tester.getTopLeft(group('Overdue').last).dy;
    final today = tester.getTopLeft(group('Today').last).dy;
    final done = tester.getTopLeft(group('Done').last).dy;
    expect(overdue < today && today < done, isTrue);
    expect(
      tester.getTopLeft(find.text('Old bill')).dy,
      inInclusiveRange(overdue, today),
    );
    expect(
      tester.getTopLeft(find.text('Buy milk')).dy,
      inInclusiveRange(today, done),
    );
    expect(tester.getTopLeft(find.text('Walk')).dy, greaterThan(done));
  });

  testWidgets(
    'a Google event is read only and Make task opens the sheet filled in',
    (tester) async {
      final h = await seeded();
      await h.pump(tester);
      expect(find.text('Google · Work · read only'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Make task: Standup'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Standup'), findsOneWidget);
      expect(find.bySemanticsLabel('When: Today, 11:00'), findsOneWidget);
    },
  );

  testWidgets('quick add creates the task on Enter', (tester) async {
    final h = await Harness.create();
    await h.pump(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Add a task'),
      'Pay rent 16.12 #us',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final d = h.tasks.created.single;
    expect(d.title, 'Pay rent');
    expect(d.date, '2026-12-16');
    expect(d.listId, 'us');
    // The field is empty and keeps the focus for the next task.
    final field = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(field.controller.text, isEmpty);
    expect(field.focusNode.hasFocus, isTrue);
  });

  testWidgets(
    'later tasks show under Upcoming, and tasks with no date under No date',
    (tester) async {
      final h = await seeded();
      h.tasks.rows.addAll([
        task('t6', 'Dentist', date: '2026-12-07', time: '15:00'),
        task('t7', 'Fix bike'),
      ]);
      await h.pump(tester, height: 1600);
      final upcoming = tester.getTopLeft(find.text('Upcoming')).dy;
      final noDate = tester.getTopLeft(find.text('No date')).dy;
      expect(
        tester.getTopLeft(find.text('Done').last).dy < upcoming &&
            upcoming < noDate,
        isTrue,
      );
      expect(
        tester.getTopLeft(find.text('Dentist')).dy,
        inInclusiveRange(upcoming, noDate),
      );
      expect(find.text('Tomorrow, 15:00'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Fix bike')).dy, greaterThan(noDate));
      // An overdue row shows its day, not the raw date, and says it was due.
      expect(find.text('1 Dec'), findsOneWidget);
      expect(find.text('Inbox · was due Tue 1 Dec'), findsOneWidget);
    },
  );

  testWidgets('a phone has a + Task button in the header', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, width: 390, height: 844);
    await tester.tap(find.bySemanticsLabel('+ Task'));
    await tester.pumpAndSettle();
    expect(find.text('New task'), findsOneWidget);
    expect(find.bySemanticsLabel('When: Today'), findsOneWidget);
  });

  testWidgets('the empty state shows Nothing for today', (tester) async {
    final h = await Harness.create();
    await h.pump(tester);
    expect(find.text('Nothing for today'), findsOneWidget);
  });

  testWidgets('a checkbox toggles the task', (tester) async {
    final h = await seeded();
    await h.pump(tester);
    await tester.tap(find.bySemanticsLabel('Done: Buy milk'));
    await tester.pumpAndSettle();
    expect(h.tasks.rows.firstWhere((r) => r.id == 't2').doneAt, isNotNull);
  });

  testWidgets('a number key opens a screen, but not in a text field', (
    tester,
  ) async {
    final h = await seeded();
    await h.pump(tester);
    await tester.tap(find.widgetWithText(TextField, 'Add a task'));
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('week-view')), findsNothing);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('week-view')), findsOneWidget);
  });
}
