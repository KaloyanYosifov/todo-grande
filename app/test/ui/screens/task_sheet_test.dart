import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/db/app_database.dart';

import '../harness.dart';

void main() {
  Future<Harness> open(
    WidgetTester tester, {
    TaskEventRow? event,
    TaskRow? row,
  }) async {
    final h = await Harness.create();
    h.tasks.rows.add(row ?? task('t1', 'Buy milk', date: '2026-12-06'));
    if (event != null) h.tasks.events.add(event);
    await h.pump(tester, location: '/task/t1');
    return h;
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('it edits all fields and Save writes through the repository', (
    tester,
  ) async {
    final h = await open(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Buy milk'),
      'Buy oat milk',
    );
    await tapAndSettle(tester, find.byKey(const ValueKey('task-list')));
    await tapAndSettle(tester, find.text('Us').last);
    await tapAndSettle(tester, find.byKey(const ValueKey('task-assignee')));
    // Only members of Us show.
    expect(find.text('Maria').last, findsOneWidget);
    await tapAndSettle(tester, find.text('Maria').last);

    // One picker sets the date and the time.
    await tapAndSettle(tester, find.bySemanticsLabel('When: Today'));
    await tapAndSettle(tester, find.text('11'));
    await tapAndSettle(tester, find.text('+ Add time'));
    await tapAndSettle(tester, find.byKey(const ValueKey('when-hour')));
    await tapAndSettle(tester, find.text('12').hitTestable().last);
    expect(find.text('Fri 11 Dec, 12:00'), findsOneWidget);
    await tapAndSettle(tester, find.bySemanticsLabel('Done: pick date'));
    expect(find.bySemanticsLabel('When: Fri 11 Dec, 12:00'), findsOneWidget);

    await tapAndSettle(tester, find.byKey(const ValueKey('task-duration')));
    await tapAndSettle(tester, find.text('45 min').last);
    await tapAndSettle(tester, find.byKey(const ValueKey('task-reminder')));
    await tapAndSettle(tester, find.text('15 min before').last);
    await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
    final row = h.tasks.rows.single;
    expect(row.title, 'Buy oat milk');
    expect(row.listId, 'us');
    expect(row.assigneeId, partner);
    expect(row.date, '2026-12-11');
    expect(row.time, '12:00');
    expect(row.durationMin, 45);
    expect(row.reminderMin, 15);
  });

  testWidgets(
    'a task with no time hides duration and reminder, and Inbox hides the assignee',
    (tester) async {
      await open(tester);
      expect(find.byKey(const ValueKey('task-duration')), findsNothing);
      expect(find.byKey(const ValueKey('task-reminder')), findsNothing);
      expect(find.byKey(const ValueKey('task-assignee')), findsNothing);
    },
  );

  testWidgets('No date clears the date and the time', (tester) async {
    final h = await open(
      tester,
      row: task('t1', 'Buy milk', date: '2026-12-06', time: '09:30'),
    );
    await tapAndSettle(tester, find.bySemanticsLabel('When: Today, 09:30'));
    await tapAndSettle(tester, find.bySemanticsLabel('Remove date'));
    expect(find.bySemanticsLabel('When: No date'), findsOneWidget);
    await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
    final row = h.tasks.rows.single;
    expect(row.date, isNull);
    expect(row.time, isNull);
  });

  testWidgets('Cancel in the picker keeps the date', (tester) async {
    await open(tester);
    await tapAndSettle(tester, find.bySemanticsLabel('When: Today'));
    // The week starts on Monday, as in the app calendar.
    Finder inPicker(String text) =>
        find.descendant(of: find.byType(Dialog), matching: find.text(text));
    final monday = tester.getTopLeft(inPicker('M')).dx;
    final weekend = [
      for (var i = 0; i < 2; i++) tester.getTopLeft(inPicker('S').at(i)).dx,
    ];
    expect(weekend.every((x) => x > monday), isTrue);
    await tapAndSettle(tester, find.text('Tomorrow'));
    await tapAndSettle(tester, find.text('Cancel').last);
    expect(find.bySemanticsLabel('When: Today'), findsOneWidget);
  });

  testWidgets('Save with no title shows an error and saves nothing', (
    tester,
  ) async {
    final h = await open(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Buy milk'), '');
    await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
    expect(find.text('Enter a title'), findsOneWidget);
    expect(h.tasks.updates, isEmpty);
  });

  testWidgets('the Google line shows the calendar for status ok', (
    tester,
  ) async {
    await open(
      tester,
      event: const TaskEventRow(
        id: 'x',
        taskId: 't1',
        userId: me,
        status: 'ok',
      ),
    );
    expect(find.text('In Google'), findsOneWidget);
    expect(find.text("Kaloyan's calendar"), findsOneWidget);
  });

  testWidgets('the Google line shows the error with Retry', (tester) async {
    final h = await open(
      tester,
      event: const TaskEventRow(
        id: 'x',
        taskId: 't1',
        userId: me,
        status: 'error',
        error: 'quota',
      ),
    );
    expect(find.text('Not in Google: quota'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Retry Google'));
    await tester.pumpAndSettle();
    expect(h.google.retried, ['t1']);
  });

  testWidgets('a failed Retry shows an error', (tester) async {
    final h = await open(
      tester,
      event: const TaskEventRow(
        id: 'x',
        taskId: 't1',
        userId: me,
        status: 'error',
        error: 'quota',
      ),
    );
    h.google.offline = true;
    await tester.tap(find.bySemanticsLabel('Retry Google'));
    await tester.pumpAndSettle();
    expect(
      find.text('The server cannot be reached. Try again.'),
      findsOneWidget,
    );
  });

  testWidgets('Delete asks first', (tester) async {
    final h = await open(tester);
    await tester.tap(find.bySemanticsLabel('Delete task'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this task?'), findsOneWidget);
    expect(h.tasks.deleted, isEmpty);
    await tester.tap(find.bySemanticsLabel('Confirm delete'));
    await tester.pumpAndSettle();
    expect(h.tasks.deleted, ['t1']);
  });

  testWidgets('the body saves with the task', (tester) async {
    final h = await open(
      tester,
      row: task('t1', 'Buy milk', date: '2026-12-06', noteId: 'n1'),
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Add a note'),
      'two litres',
    );
    await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
    expect(h.tasks.rows.single.bodyMd, 'two litres');
  });

  testWidgets('From note on a task link opens the note', (tester) async {
    final h = await Harness.create();
    h.tasks.rows.add(task('t1', 'Buy milk', date: '2026-12-06', noteId: 'n1'));
    h.notes.notes.add(
      const NoteRow(
        id: 'n1',
        listId: 'inbox',
        title: 'Trip',
        version: 1,
        bodyMd: 'plan',
      ),
    );
    await h.pump(tester, location: '/task/t1');
    await tapAndSettle(tester, find.bySemanticsLabel('From note: Trip'));
    expect(find.bySemanticsLabel('Edit note'), findsOneWidget);
  });

  testWidgets('the selects have the row label as their name', (tester) async {
    await open(
      tester,
      row: task('t1', 'Buy milk', date: '2026-12-06', time: '09:00'),
    );
    // One node has the field name and the value.
    for (final (name, value) in [
      ('List', 'Inbox'),
      ('Duration', 'None'),
      ('Reminder', 'None'),
    ]) {
      expect(
        find.bySemanticsLabel(RegExp('$name\\W+$value')),
        findsOneWidget,
        reason: name,
      );
    }
  });
}
