import 'package:flutter/material.dart';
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

  testWidgets('the summary board shows done, overdue and the next event', (tester) async {
    final h = await seeded();
    await h.pump(tester);
    expect(find.text('2 of 5 done'), findsOneWidget);
    expect(find.text('1 overdue'), findsOneWidget);
    expect(find.text('11:00 Standup'), findsOneWidget);
  });

  testWidgets('rows are grouped as Overdue, Today and Done', (tester) async {
    final h = await seeded();
    await h.pump(tester);
    final overdue = tester.getTopLeft(find.text('OVERDUE')).dy;
    final today = tester.getTopLeft(find.text('TODAY')).dy;
    final done = tester.getTopLeft(find.text('DONE')).dy;
    expect(overdue < today && today < done, isTrue);
    expect(tester.getTopLeft(find.text('Old bill')).dy, inInclusiveRange(overdue, today));
    expect(tester.getTopLeft(find.text('Buy milk')).dy, inInclusiveRange(today, done));
    expect(tester.getTopLeft(find.text('Walk')).dy, greaterThan(done));
  });

  testWidgets('a Google event is read only and Make task opens the sheet filled in', (tester) async {
    final h = await seeded();
    await h.pump(tester);
    expect(find.text('read only'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Make task: Standup'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Standup'), findsOneWidget);
    expect(find.widgetWithText(TextField, '11:00'), findsOneWidget);
  });

  testWidgets('quick add creates the task on Enter', (tester) async {
    final h = await Harness.create();
    await h.pump(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Quick add'), 'Pay rent 16.12 #us');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final d = h.tasks.created.single;
    expect(d.title, 'Pay rent');
    expect(d.date, '2026-12-16');
    expect(d.listId, 'us');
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
}
