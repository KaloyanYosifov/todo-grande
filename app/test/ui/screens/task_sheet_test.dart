import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/db/app_database.dart';

import '../harness.dart';

void main() {
  Future<Harness> open(WidgetTester tester, {TaskEventRow? event}) async {
    final h = await Harness.create();
    h.tasks.rows.add(task('t1', 'Buy milk', date: '2026-12-06'));
    if (event != null) h.tasks.events.add(event);
    await h.pump(tester, location: '/task/t1');
    return h;
  }

  testWidgets('it edits all fields and Save writes through the repository', (tester) async {
    final h = await open(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Buy milk'), 'Buy oat milk');
    await tester.tap(find.byKey(const ValueKey('task-list')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Us').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('task-assignee')));
    await tester.pumpAndSettle();
    // Only members of Us show.
    expect(find.text('Maria').last, findsOneWidget);
    await tester.tap(find.text('Maria').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Date'), '2026-12-11');
    await tester.enterText(find.widgetWithText(TextField, 'Time'), '18:00');
    await tester.enterText(find.widgetWithText(TextField, 'Duration (min)'), '45');
    await tester.enterText(find.widgetWithText(TextField, 'Reminder (min before)'), '15');
    await tester.tap(find.bySemanticsLabel('Save task'));
    await tester.pumpAndSettle();
    final row = h.tasks.rows.single;
    expect(row.title, 'Buy oat milk');
    expect(row.listId, 'us');
    expect(row.assigneeId, partner);
    expect(row.date, '2026-12-11');
    expect(row.time, '18:00');
    expect(row.durationMin, 45);
    expect(row.reminderMin, 15);
  });

  testWidgets('the Google line shows the calendar for status ok', (tester) async {
    await open(
      tester,
      event: const TaskEventRow(id: 'x', taskId: 't1', userId: me, status: 'ok'),
    );
    expect(find.text("In Google · Kaloyan's calendar"), findsOneWidget);
  });

  testWidgets('the Google line shows the error with Retry', (tester) async {
    final h = await open(
      tester,
      event: const TaskEventRow(id: 'x', taskId: 't1', userId: me, status: 'error', error: 'quota'),
    );
    expect(find.text('Not in Google: quota'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Retry Google'));
    await tester.pumpAndSettle();
    expect(h.google.retried, ['t1']);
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
}
