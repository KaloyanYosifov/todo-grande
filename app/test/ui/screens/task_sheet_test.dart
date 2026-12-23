import 'package:drift/drift.dart' show Value;

import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/db/app_database.dart';
import 'package:todo_grande/data/repos/calendar_repo.dart';
import 'package:todo_grande/domain/repeat.dart';
import 'package:todo_grande/ui/screens/task_sheet.dart';
import 'package:todo_grande/ui/screens/today_screen.dart';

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
    expect(find.text('You cannot undo this.'), findsOneWidget);
    expect(h.tasks.deleted, isEmpty);
    await tester.tap(find.bySemanticsLabel('Confirm delete'));
    await tester.pumpAndSettle();
    expect(h.tasks.deleted, ['t1']);
  });

  testWidgets('the circle at the title finishes the task', (tester) async {
    final h = await open(tester, row: task('t1', 'Buy milk'));
    final circle = find.descendant(
      of: find.byType(TaskSheet),
      matching: find.bySemanticsLabel('Done: Buy milk'),
    );
    await tapAndSettle(tester, circle);
    expect(h.tasks.rows.single.doneAt, isNotNull);
    await tapAndSettle(tester, circle);
    expect(h.tasks.rows.single.doneAt, isNull);
  });

  testWidgets('on a phone the sheet covers the nav bar', (tester) async {
    final h = await Harness.create();
    h.tasks.rows.add(task('t1', 'Buy milk', date: '2026-12-06'));
    await h.pump(tester, width: 390, height: 844, location: '/task/t1');
    expect(tester.getBottomLeft(find.byType(TaskSheet)).dy, 844);
    expect(find.text('Cancel'), findsNothing);
    expect(tester.takeException(), isNull);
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

  /// Picks [hour]:00 in the When picker, which has the label [when].
  Future<void> pickHour(WidgetTester tester, String when, String hour) async {
    await tapAndSettle(tester, find.bySemanticsLabel(when));
    if (find.text('+ Add time').evaluate().isNotEmpty) {
      await tapAndSettle(tester, find.text('+ Add time'));
    }
    await tapAndSettle(tester, find.byKey(const ValueKey('when-hour')));
    await tapAndSettle(tester, find.text(hour).hitTestable().last);
    await tapAndSettle(tester, find.bySemanticsLabel('Done: pick date'));
  }

  testWidgets('a first time sets the default reminder', (tester) async {
    final h = await open(tester);
    await pickHour(tester, 'When: Today', '12');
    await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
    expect(h.tasks.rows.single.reminderMin, 15);
  });

  testWidgets('None stays None', (tester) async {
    final h = await open(tester);
    await pickHour(tester, 'When: Today', '12');
    await tapAndSettle(tester, find.byKey(const ValueKey('task-reminder')));
    await tapAndSettle(tester, find.text('None').last);
    await pickHour(tester, 'When: Today, 12:00', '13');
    expect(find.bySemanticsLabel('When: Today, 13:00'), findsOneWidget);
    await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
    expect(h.tasks.rows.single.reminderMin, isNull);
  });

  testWidgets('an old task with a time keeps None', (tester) async {
    final h = await open(
      tester,
      row: task('t1', 'Buy milk', date: '2026-12-06', time: '12:00'),
    );
    await pickHour(tester, 'When: Today, 12:00', '13');
    expect(find.bySemanticsLabel('When: Today, 13:00'), findsOneWidget);
    await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
    expect(h.tasks.rows.single.reminderMin, isNull);
  });

  testWidgets('Make task from an event has the default reminder', (
    tester,
  ) async {
    final h = await Harness.create();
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
        source: 'Google',
      ),
    );
    await h.pump(tester);
    await tapAndSettle(tester, find.bySemanticsLabel('Make task: Standup'));
    await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
    expect(h.tasks.created.single.reminderMin, 15);
  });

  group('repeats', () {
    const saturdays = RepeatRule(
      mode: RepeatMode.fixed,
      unit: RepeatUnit.week,
      weekdays: {DateTime.saturday},
    );

    /// Opens a task of the repeat r1 on Saturday 19 Dec.
    Future<Harness> openRepeat(
      WidgetTester tester, {
      RepeatRow? r,
      String list = 'inbox',
      String? date = '2026-12-19',
      String? assignee,
      String? doneAt,
    }) async {
      final h = await Harness.create();
      h.tasks.repeats.add(r ?? repeat('r1'));
      h.tasks.rows.add(
        task(
          't1',
          'Vacuum the flat',
          list: list,
          date: date,
          assignee: assignee,
          doneAt: doneAt,
          repeatId: 'r1',
          repeatDate: '2026-12-19',
        ),
      );
      await h.pump(tester, location: '/task/t1');
      return h;
    }

    Future<void> setUnit(WidgetTester tester, String unit) async {
      await tapAndSettle(tester, find.byKey(const ValueKey('repeat-unit')));
      await tapAndSettle(tester, find.text(unit).last);
      await tapAndSettle(tester, find.bySemanticsLabel('Set repeat'));
    }

    testWidgets('the Repeat row shows for an open task with a date', (
      tester,
    ) async {
      await open(tester);
      expect(find.bySemanticsLabel('Repeat: Never'), findsOneWidget);
    });

    testWidgets('the Repeat row shows the rule of the task', (tester) async {
      await openRepeat(tester);
      expect(find.bySemanticsLabel('Repeat: Every Saturday'), findsOneWidget);
    });

    testWidgets('a task with no date or a finished task has no Repeat row', (
      tester,
    ) async {
      await open(tester, row: task('t1', 'Buy milk'));
      expect(find.text('Repeat'), findsNothing);
    });

    testWidgets('a finished task has no Repeat row', (tester) async {
      await open(
        tester,
        row: task('t1', 'Buy milk', date: '2026-12-06', doneAt: 'x'),
      );
      expect(find.text('Repeat'), findsNothing);
    });

    testWidgets('a new task with a repeat creates one draft with the rule', (
      tester,
    ) async {
      final h = await Harness.create();
      await h.pump(tester);
      unawaited(showTaskSheet(tester.element(find.byType(TodayScreen))));
      await tester.pumpAndSettle();
      await tester.enterText(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextField),
            )
            .first,
        'Vitamins',
      );
      await tapAndSettle(tester, find.bySemanticsLabel('Repeat: Never'));
      await setUnit(tester, 'day');
      expect(find.bySemanticsLabel('Repeat: Every day'), findsOneWidget);
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      final d = h.tasks.created.single;
      expect(
        d.repeat,
        const RepeatRule(mode: RepeatMode.fixed, unit: RepeatUnit.day),
      );
      expect(d.date, '2026-12-06');
    });

    testWidgets('a new rule on a task with no repeat asks nothing', (
      tester,
    ) async {
      final h = await open(
        tester,
        row: task('t1', 'Buy milk', date: '2026-12-06', time: '09:00'),
      );
      await tapAndSettle(tester, find.bySemanticsLabel('Repeat: Never'));
      await tapAndSettle(tester, find.bySemanticsLabel('Set repeat'));
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      expect(find.text('Which dates do you want to change?'), findsNothing);
      final (id, d) = h.repeats.changes.single;
      expect(id, 't1');
      expect(
        d.repeat,
        const RepeatRule(
          mode: RepeatMode.fixed,
          unit: RepeatUnit.week,
          weekdays: {DateTime.sunday},
        ),
      );
      expect(h.tasks.updates, isEmpty);
    });

    testWidgets('a new title on a repeat task asks: only this date', (
      tester,
    ) async {
      final h = await openRepeat(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Vacuum the flat'),
        'Vacuum',
      );
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      expect(find.text('Which dates do you want to change?'), findsOneWidget);
      await tapAndSettle(tester, find.text('Only 19 Dec'));
      expect(h.tasks.rows.single.title, 'Vacuum');
      expect(h.repeats.changes, isEmpty);
    });

    testWidgets('a moved task keeps the days of the repeat', (tester) async {
      final h = await openRepeat(tester, date: '2026-12-20');
      await tester.enterText(
        find.widgetWithText(TextField, 'Vacuum the flat'),
        'Vacuum',
      );
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      await tapAndSettle(tester, find.text('20 Dec and later'));
      final (_, d) = h.repeats.changes.single;
      expect(d.date, '2026-12-20');
      expect(d.repeat, saturdays);
      expect(h.repeats.start, '2026-12-19');
    });

    testWidgets('a new date on a task with no date is for this task only', (
      tester,
    ) async {
      final h = await openRepeat(tester, date: null);
      await tapAndSettle(tester, find.bySemanticsLabel(RegExp('^When: ')));
      await tapAndSettle(tester, find.text('Done').last);
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      expect(h.repeats.changes, isEmpty);
      expect(h.tasks.updates.single.$2.date.value, isNotNull);
    });

    testWidgets('another list for a repeat with turns asks', (tester) async {
      final h = await openRepeat(
        tester,
        r: repeat('r1', list: 'us', assignee: me, turnWith: partner),
        list: 'us',
        assignee: me,
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('task-list')));
      await tapAndSettle(tester, find.text('Inbox').last);
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      expect(find.text('Which dates do you want to change?'), findsOneWidget);
      await tapAndSettle(tester, find.text('Only 19 Dec'));
      expect(h.repeats.changes, isEmpty);
    });

    testWidgets('one date in another list leaves the repeat', (tester) async {
      final h = await openRepeat(tester);
      await tapAndSettle(tester, find.byKey(const ValueKey('task-list')));
      await tapAndSettle(tester, find.text('Us').last);
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      await tapAndSettle(tester, find.text('Only 19 Dec'));
      final (_, changes) = h.tasks.updates.single;
      expect(changes.listId.value, 'us');
      expect(changes.repeatId, const Value<String?>(null));
      expect(changes.repeatDate, const Value<String?>(null));
    });

    testWidgets('a new title on a repeat task asks: this and later', (
      tester,
    ) async {
      final h = await openRepeat(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Vacuum the flat'),
        'Vacuum',
      );
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      await tapAndSettle(tester, find.text('19 Dec and later'));
      final (_, d) = h.repeats.changes.single;
      expect(d.title, 'Vacuum');
      expect(d.repeat, saturdays);
      expect(h.tasks.updates, isEmpty);
    });

    testWidgets('Cancel in the question keeps the sheet open', (tester) async {
      final h = await openRepeat(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Vacuum the flat'),
        'Vacuum',
      );
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      await tapAndSettle(tester, find.text('Cancel').last);
      expect(find.bySemanticsLabel('Save task'), findsOneWidget);
      expect(h.tasks.updates, isEmpty);
      expect(h.repeats.changes, isEmpty);
    });

    testWidgets('a new rule on a repeat task asks nothing', (tester) async {
      final h = await openRepeat(tester);
      await tapAndSettle(
        tester,
        find.bySemanticsLabel('Repeat: Every Saturday'),
      );
      await setUnit(tester, 'day');
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      expect(find.text('Which dates do you want to change?'), findsNothing);
      expect(
        h.repeats.changes.single.$2.repeat,
        const RepeatRule(mode: RepeatMode.fixed, unit: RepeatUnit.day),
      );
    });

    testWidgets('Save with no change writes nothing', (tester) async {
      final h = await openRepeat(tester);
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      expect(find.bySemanticsLabel('Save task'), findsNothing);
      expect(h.tasks.updates, isEmpty);
      expect(h.repeats.changes, isEmpty);
    });

    testWidgets('a move to Sunday for later dates gives every Sunday', (
      tester,
    ) async {
      final h = await openRepeat(tester);
      await tapAndSettle(tester, find.bySemanticsLabel('When: Sat 19 Dec'));
      await tapAndSettle(tester, find.text('20'));
      await tapAndSettle(tester, find.bySemanticsLabel('Done: pick date'));
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      await tapAndSettle(tester, find.text('19 Dec and later'));
      final (_, d) = h.repeats.changes.single;
      expect(d.date, '2026-12-20');
      expect(
        d.repeat,
        const RepeatRule(
          mode: RepeatMode.fixed,
          unit: RepeatUnit.week,
          weekdays: {DateTime.sunday},
        ),
      );
    });

    testWidgets('with turns the assignee names both people', (tester) async {
      final h = await openRepeat(
        tester,
        r: repeat('r1', list: 'us', assignee: me, turnWith: partner),
        list: 'us',
        assignee: me,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'Assignee\W+You, then Maria')),
        findsOneWidget,
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('task-assignee')));
      await tapAndSettle(tester, find.text('Maria').last);
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      expect(find.text('Which dates do you want to change?'), findsNothing);
      final (_, d) = h.repeats.changes.single;
      expect(d.assigneeId, partner);
      expect(d.turnWithId, me);
    });

    testWidgets('Nobody turns the turns off', (tester) async {
      final h = await openRepeat(
        tester,
        r: repeat('r1', list: 'us', assignee: me, turnWith: partner),
        list: 'us',
        assignee: me,
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('task-assignee')));
      await tapAndSettle(tester, find.text('Nobody').last);
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      final (_, d) = h.repeats.changes.single;
      expect(d.assigneeId, isNull);
      expect(d.turnWithId, isNull);
    });

    testWidgets('Skip deletes the task', (tester) async {
      final h = await openRepeat(tester);
      expect(find.bySemanticsLabel('Delete task'), findsNothing);
      await tapAndSettle(tester, find.text('Skip or stop'));
      await tapAndSettle(tester, find.text('Skip 19 Dec'));
      expect(h.tasks.deleted, ['t1']);
      expect(h.repeats.stopped, isEmpty);
    });

    testWidgets('Stop stops the repeat', (tester) async {
      final h = await openRepeat(tester);
      await tapAndSettle(tester, find.text('Skip or stop'));
      await tapAndSettle(tester, find.text('Stop the repeat'));
      expect(h.repeats.stopped, ['r1']);
      expect(h.tasks.deleted, isEmpty);
    });

    testWidgets('a finished repeat task has Delete', (tester) async {
      await openRepeat(tester, doneAt: 'x');
      expect(find.bySemanticsLabel('Delete task'), findsOneWidget);
      expect(find.text('Skip or stop'), findsNothing);
    });

    testWidgets('a repeat with an error shows it', (tester) async {
      await openRepeat(tester, r: repeat('r1', error: 'The list is gone'));
      expect(find.text('The list is gone'), findsOneWidget);
    });

    testWidgets('a cleared date changes only this task', (tester) async {
      final h = await openRepeat(tester);
      await tapAndSettle(tester, find.bySemanticsLabel('When: Sat 19 Dec'));
      await tapAndSettle(tester, find.bySemanticsLabel('Remove date'));
      await tapAndSettle(tester, find.bySemanticsLabel('Save task'));
      expect(find.text('Which dates do you want to change?'), findsNothing);
      expect(h.tasks.rows.single.date, isNull);
      expect(h.repeats.changes, isEmpty);
    });
  });
}
