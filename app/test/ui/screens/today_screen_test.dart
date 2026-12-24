import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/repos/calendar_repo.dart';
import 'package:todo_grande/data/voice_input.dart';
import 'package:todo_grande/domain/repeat.dart';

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
        source: 'Google',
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

  Future<void> typeQuick(WidgetTester tester, String text) async {
    await tester.enterText(find.widgetWithText(TextField, 'Add a task'), text);
    await tester.pumpAndSettle();
  }

  Future<void> submitQuick(WidgetTester tester) async {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  testWidgets('quick add shows the result before Enter', (tester) async {
    final h = await Harness.create();
    await h.pump(tester);
    await typeQuick(tester, 'Call mom in 5 minutes');
    const preview = 'Call mom · Today, 10:05 · reminder at the time';
    expect(find.text(preview), findsOneWidget);
    await submitQuick(tester);
    final d = h.tasks.created.single;
    expect(d.title, 'Call mom');
    expect(d.date, '2026-12-06');
    expect(d.time, '10:05');
    expect(d.reminderMin, 0);
    expect(find.text(preview), findsNothing);
  });

  testWidgets('Enter saves the task that the preview shows', (tester) async {
    var clock = testNow;
    final h = await Harness.create(now: () => clock);
    await h.pump(tester);
    await typeQuick(tester, 'Call in 15 minutes');
    expect(
      find.text('Call · Today, 10:15 · reminder 15 min before'),
      findsOneWidget,
    );
    clock = testNow.add(const Duration(seconds: 40));
    await submitQuick(tester);
    final d = h.tasks.created.single;
    expect(d.time, '10:15');
    expect(d.reminderMin, 15);
  });

  testWidgets('a text that waits counts from Enter', (tester) async {
    var clock = testNow;
    final h = await Harness.create(now: () => clock);
    await h.pump(tester);
    await typeQuick(tester, 'Call mom in 5 minutes');
    clock = testNow.add(const Duration(minutes: 20));
    await submitQuick(tester);
    expect(h.tasks.created.single.time, '10:25');
  });

  testWidgets('the preview shows the list, the duration and the reminder', (
    tester,
  ) async {
    final h = await Harness.create();
    await h.pump(tester);
    await typeQuick(tester, 'Dinner tomorrow 19:00 90m #us');
    expect(
      find.text(
        'Dinner · Tomorrow, 19:00 · 90 min · Us · reminder 15 min before',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Not a date keeps the words in the title', (tester) async {
    final h = await Harness.create();
    await h.pump(tester);
    await typeQuick(tester, 'Black friday list');
    await tester.tap(find.bySemanticsLabel('Do not use the date Fri 11 Dec'));
    await tester.pumpAndSettle();
    expect(find.text('Black friday list · Today'), findsOneWidget);
    expect(find.text('Not a date'), findsNothing);
    await submitQuick(tester);
    final d = h.tasks.created.single;
    expect(d.title, 'Black friday list');
    expect(d.date, '2026-12-06');
    await typeQuick(tester, 'Call friday');
    expect(find.text('Call · Fri 11 Dec'), findsOneWidget);
  });

  testWidgets('an empty field shows no preview', (tester) async {
    final h = await Harness.create();
    await h.pump(tester);
    expect(find.text('Not a date'), findsNothing);
  });

  testWidgets('a time on another day goes to the shown day', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, location: '/today?date=2026-12-09');
    await typeQuick(tester, 'Gym 7:00');
    await submitQuick(tester);
    final d = h.tasks.created.single;
    expect(d.date, '2026-12-09');
    expect(d.reminderMin, 15);
  });

  testWidgets('a phone shows the preview', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, width: 390, height: 844);
    await typeQuick(tester, 'Call mom in 5 minutes');
    expect(
      find.text('Call mom · Today, 10:05 · reminder at the time'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a row names a reminder at the time', (tester) async {
    final h = await Harness.create();
    h.tasks.rows.add(
      task('t1', 'Call mom', date: '2026-12-06', time: '18:00', reminderMin: 0),
    );
    await h.pump(tester);
    expect(find.textContaining('reminder at the time'), findsOneWidget);
    expect(find.textContaining('reminder 0 min'), findsNothing);
  });

  testWidgets('a row with no time names no reminder', (tester) async {
    final h = await Harness.create();
    h.tasks.rows.add(
      task('t1', 'Pay rent', date: '2026-12-06', reminderMin: 15),
    );
    await h.pump(tester);
    expect(find.textContaining('no time'), findsOneWidget);
    expect(find.textContaining('reminder'), findsNothing);
  });

  testWidgets('Enter works after a click on Not a date', (tester) async {
    final h = await Harness.create();
    await h.pump(tester);
    await typeQuick(tester, 'Black friday list');
    await tester.tap(
      find.bySemanticsLabel('Do not use the date Fri 11 Dec'),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    final field = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(field.focusNode.hasFocus, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  group('voice', () {
    Finder mic() => find.bySemanticsLabel('Speak a task');
    String fieldText(WidgetTester tester) => tester
        .widget<EditableText>(find.byType(EditableText).first)
        .controller
        .text;

    Future<Harness> speak(WidgetTester tester, {double width = 390}) async {
      final h = await Harness.create();
      await h.pump(tester, width: width, height: 844);
      await tester.tap(mic());
      await tester.pumpAndSettle();
      return h;
    }

    testWidgets('spoken words fill the field and Add creates the task', (
      tester,
    ) async {
      final h = await speak(tester);
      expect(find.textContaining('Listening'), findsOneWidget);
      h.voice.words!('call mom');
      h.voice.words!('call mom at 8 pm');
      await tester.pumpAndSettle();
      expect(fieldText(tester), 'call mom at 8 pm');
      expect(
        find.text('call mom · Today, 20:00 · reminder 15 min before'),
        findsOneWidget,
      );
      expect(h.tasks.created, isEmpty);
      await tester.tap(find.bySemanticsLabel('Add this task'));
      await tester.pumpAndSettle();
      expect(h.tasks.created.single.title, 'call mom');
      expect(h.tasks.created.single.time, '20:00');
      expect(h.voice.calls, ['start', 'cancel']);
      expect(fieldText(tester), '');
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('late words do not fill the field after Add', (tester) async {
      final h = await speak(tester);
      h.voice.words!('call mom');
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Add this task'));
      await tester.pumpAndSettle();
      h.voice.words!('call mom');
      await tester.pumpAndSettle();
      expect(fieldText(tester), '');
    });

    testWidgets('speech goes after the text of the field', (tester) async {
      final h = await Harness.create();
      await h.pump(tester);
      await typeQuick(tester, 'Dentist ');
      await tester.tap(mic());
      await tester.pumpAndSettle();
      h.voice.words!('tomorrow at 8');
      await tester.pumpAndSettle();
      expect(fieldText(tester), 'Dentist tomorrow at 8');
    });

    testWidgets('a key press ends the speech and keeps the edit', (
      tester,
    ) async {
      final h = await speak(tester);
      h.voice.words!('call mom');
      await tester.pumpAndSettle();
      await typeQuick(tester, 'call mum');
      expect(h.voice.calls, ['start', 'cancel']);
      h.voice.words!('call mom today');
      await tester.pumpAndSettle();
      expect(fieldText(tester), 'call mum');
    });

    testWidgets('a second tap stops and keeps the words', (tester) async {
      final h = await speak(tester);
      h.voice.words!('call mom');
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Stop listening'));
      await tester.pumpAndSettle();
      expect(h.voice.calls, ['start', 'stop']);
      expect(fieldText(tester), 'call mom');
      expect(mic(), findsOneWidget);
      h.voice.words!('call mom at 8 pm');
      await tester.pumpAndSettle();
      expect(fieldText(tester), 'call mom at 8 pm');
    });

    testWidgets('the hint comes only when the microphone is on', (
      tester,
    ) async {
      final h = await speak(tester);
      h.voice.state.value = VoiceState.starting;
      await tester.pumpAndSettle();
      expect(find.textContaining('Listening'), findsNothing);
      expect(find.textContaining('microphone starts'), findsOneWidget);
    });

    testWidgets('the same words again keep the cursor', (tester) async {
      final h = await speak(tester);
      h.voice.words!('call mom');
      await tester.pumpAndSettle();
      final field = tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller;
      field.selection = const TextSelection.collapsed(offset: 4);
      h.voice.words!('call mom');
      expect(field.selection.baseOffset, 4);
    });

    testWidgets('a change of the day ends the speech', (tester) async {
      final h = await speak(tester, width: 1280);
      await tester.tap(find.bySemanticsLabel('Previous day'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(h.voice.calls, ['start', 'cancel']);
      expect(mic(), findsOneWidget);
    });

    testWidgets('a problem shows until the next text', (tester) async {
      final h = await speak(tester);
      h.voice.state.value = VoiceState.off;
      h.voice.problem!(VoiceProblem.notAllowed);
      await tester.pumpAndSettle();
      expect(find.textContaining('Allow the microphone'), findsOneWidget);
      await typeQuick(tester, 'Call mom');
      expect(find.textContaining('Allow the microphone'), findsNothing);
    });

    testWidgets('the speech ends when the screen closes', (tester) async {
      final h = await speak(tester, width: 1280);
      await tester.tap(find.text('Notes').first);
      await tester.pumpAndSettle();
      expect(h.voice.calls, ['start', 'cancel']);
    });

    testWidgets('the bar fits a small phone', (tester) async {
      final h = await speak(tester, width: 360);
      h.voice.words!('take out the bins every tuesday at 8 pm');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('repeats', () {
    final doneAt = DateTime(2026, 12, 6, 9).toUtc().toIso8601String();

    testWidgets('quick add shows the repeat and Enter creates it', (
      tester,
    ) async {
      final h = await Harness.create();
      await h.pump(tester);
      await typeQuick(tester, 'Take out the bins every tue 20:00 #us');
      expect(
        find.text(
          'Take out the bins · every Tuesday at 20:00, first Tue 8 Dec · Us · '
          'reminder 15 min before',
        ),
        findsOneWidget,
      );
      await submitQuick(tester);
      final d = h.tasks.created.single;
      expect(d.title, 'Take out the bins');
      expect(d.date, '2026-12-08');
      expect(
        d.repeat,
        const RepeatRule(
          mode: RepeatMode.fixed,
          unit: RepeatUnit.week,
          weekdays: {DateTime.tuesday},
        ),
      );
      expect(d.repeatReminderMin, 15);
    });

    testWidgets('a repeat that starts today says first today', (tester) async {
      final h = await Harness.create();
      await h.pump(tester);
      await typeQuick(tester, 'Vitamins every day');
      expect(find.text('Vitamins · every day, first today'), findsOneWidget);
    });

    testWidgets('Not a date keeps the repeat words in the title', (
      tester,
    ) async {
      final h = await Harness.create();
      await h.pump(tester);
      await typeQuick(tester, 'Take out the bins every tue 20:00');
      await tester.tap(find.text('Not a date'));
      await tester.pumpAndSettle();
      await submitQuick(tester);
      final d = h.tasks.created.single;
      expect(d.title, 'Take out the bins every tue 20:00');
      expect(d.repeat, isNull);
    });

    testWidgets('a repeat row shows the rule, the list and the turn', (
      tester,
    ) async {
      final h = await Harness.create();
      h.tasks.repeats.addAll([
        repeat('r1', list: 'us'),
        repeat('r2', list: 'us', assignee: me, turnWith: partner),
        repeat('r3', list: 'us', assignee: me, turnWith: partner),
      ]);
      h.tasks.rows.addAll([
        task(
          't1',
          'Bins',
          list: 'us',
          date: '2026-12-05',
          repeatId: 'r1',
          repeatDate: '2026-12-05',
        ),
        task(
          't2',
          'Vacuum',
          list: 'us',
          date: '2026-12-05',
          assignee: me,
          repeatId: 'r2',
          repeatDate: '2026-12-05',
        ),
        task(
          't3',
          'Dishes',
          list: 'us',
          date: '2026-12-05',
          assignee: partner,
          repeatId: 'r3',
          repeatDate: '2026-12-05',
        ),
      ]);
      await h.pump(tester);
      expect(find.text('every Saturday · Us'), findsOneWidget);
      expect(find.text('every Saturday · Us · your turn'), findsOneWidget);
      expect(find.text("every Saturday · Us · Maria's turn"), findsOneWidget);
      expect(find.byIcon(Icons.repeat), findsNWidgets(3));
      expect(find.textContaining('was due'), findsNothing);
    });

    testWidgets('a row with missed dates says how many', (tester) async {
      final h = await Harness.create();
      h.tasks.repeats.addAll([repeat('r1'), repeat('r2')]);
      for (final (id, date) in [
        ('a1', '2026-11-21'),
        ('a2', '2026-11-28'),
        ('a3', '2026-12-05'),
      ]) {
        h.tasks.rows.add(
          task(id, 'Bins', date: date, repeatId: 'r1', repeatDate: date),
        );
      }
      for (final (id, date) in [('b1', '2026-11-28'), ('b2', '2026-12-05')]) {
        h.tasks.rows.add(
          task(id, 'Plants', date: date, repeatId: 'r2', repeatDate: date),
        );
      }
      await h.pump(tester);
      expect(find.text('missed 2 times'), findsOneWidget);
      expect(find.text('missed 1 time'), findsOneWidget);
    });

    testWidgets('a finished row names the next date and the person', (
      tester,
    ) async {
      final h = await Harness.create();
      h.tasks.repeats.addAll([
        repeat('r1'),
        repeat('r2', list: 'us', assignee: me, turnWith: partner),
      ]);
      h.tasks.rows.addAll([
        task(
          't1',
          'Bins',
          date: '2026-12-05',
          doneAt: doneAt,
          repeatId: 'r1',
          repeatDate: '2026-12-05',
        ),
        task(
          't2',
          'Bins',
          date: '2026-12-26',
          repeatId: 'r1',
          repeatDate: '2026-12-26',
        ),
        task(
          't3',
          'Vacuum',
          list: 'us',
          date: '2026-12-05',
          assignee: me,
          doneAt: doneAt,
          repeatId: 'r2',
          repeatDate: '2026-12-05',
        ),
        task(
          't4',
          'Vacuum',
          list: 'us',
          date: '2026-12-12',
          assignee: partner,
          repeatId: 'r2',
          repeatDate: '2026-12-12',
        ),
      ]);
      await h.pump(tester);
      expect(find.text('Inbox · done 09:00 · next on 26 Dec'), findsOneWidget);
      expect(
        find.text("Us · done 09:00 · next on 12 Dec, Maria's turn"),
        findsOneWidget,
      );
    });

    testWidgets('a finished row with no next task', (tester) async {
      final h = await Harness.create();
      h.tasks.repeats.addAll([
        repeat('r1', mode: 'after_done', weekdays: null),
        repeat('r2'),
        repeat('r3', endDate: '2026-12-10'),
      ]);
      for (final (id, title, r) in [
        ('t1', 'Filter', 'r1'),
        ('t2', 'Bins', 'r2'),
        ('t3', 'Plants', 'r3'),
      ]) {
        h.tasks.rows.add(
          task(
            id,
            title,
            date: '2026-12-05',
            doneAt: doneAt,
            repeatId: r,
            repeatDate: '2026-12-05',
          ),
        );
      }
      await h.pump(tester);
      expect(
        find.text('Inbox · done 09:00 · next date comes after the sync'),
        findsOneWidget,
      );
      expect(find.text('Inbox · done 09:00 · next on 12 Dec'), findsOneWidget);
      expect(find.text('Inbox · done 09:00'), findsOneWidget);
    });

    testWidgets('a finished row of a stopped repeat has no next date', (
      tester,
    ) async {
      final h = await Harness.create();
      final stopped = DateTime(2026, 12, 6, 10).toUtc().toIso8601String();
      h.tasks.repeats.addAll([
        repeat('r1', deletedAt: stopped),
        repeat('r2', mode: 'after_done', weekdays: null, deletedAt: stopped),
      ]);
      for (final (id, title, r) in [
        ('t1', 'Bins', 'r1'),
        ('t2', 'Filter', 'r2'),
      ]) {
        h.tasks.rows.add(
          task(
            id,
            title,
            date: '2026-12-06',
            doneAt: doneAt,
            repeatId: r,
            repeatDate: '2026-12-06',
          ),
        );
      }
      h.tasks.rows.add(
        task(
          't3',
          'Bins',
          date: '2026-12-13',
          repeatId: 'r1',
          repeatDate: '2026-12-13',
        ),
      );
      await h.pump(tester);
      expect(find.text('Inbox · done 09:00'), findsNWidgets(2));
      expect(find.textContaining('next'), findsNothing);
    });

    testWidgets('the person of the next date counts the skipped dates', (
      tester,
    ) async {
      final h = await Harness.create();
      h.tasks.repeats.addAll([
        repeat(
          'r1',
          list: 'us',
          unit: 'day',
          weekdays: null,
          startDate: '2026-12-06',
          assignee: me,
          turnWith: partner,
        ),
        repeat(
          'r2',
          list: 'us',
          unit: 'day',
          weekdays: null,
          startDate: '2026-12-04',
          title: 'Vacuum',
          assignee: me,
          turnWith: partner,
        ),
      ]);
      h.tasks.rows.addAll([
        // 7 Dec was skipped, so 8 Dec is the turn of the first person again.
        task(
          't1',
          'Bins',
          list: 'us',
          date: '2026-12-06',
          assignee: me,
          doneAt: doneAt,
          repeatId: 'r1',
          repeatDate: '2026-12-06',
        ),
        task(
          't2',
          'Bins',
          list: 'us',
          date: '2026-12-08',
          assignee: me,
          repeatId: 'r1',
          repeatDate: '2026-12-08',
        ),
        // The second date, finished a day late. 6 Dec was missed.
        task(
          't3',
          'Vacuum',
          list: 'us',
          date: '2026-12-05',
          assignee: partner,
          doneAt: doneAt,
          repeatId: 'r2',
          repeatDate: '2026-12-05',
        ),
      ]);
      await h.pump(tester);
      expect(
        find.text('Us · done 09:00 · next on 8 Dec, your turn'),
        findsOneWidget,
      );
      expect(
        find.text("Us · done 09:00 · next on 7 Dec, Maria's turn"),
        findsOneWidget,
      );
    });
  });
}
