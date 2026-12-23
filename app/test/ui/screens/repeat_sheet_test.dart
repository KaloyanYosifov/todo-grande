import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/repos/lists_repo.dart';
import 'package:todo_grande/domain/repeat.dart';
import 'package:todo_grande/ui/screens/repeat_sheet.dart';
import 'package:todo_grande/ui/screens/today_screen.dart';

import '../harness.dart';

const _two = [
  Member(userId: me, role: 'owner', name: 'Kaloyan'),
  Member(userId: partner, role: 'member', name: 'Maria'),
];

const _three = [..._two, Member(userId: 'u3', role: 'member', name: 'Ivan')];

/// Saturday 19 Dec.
final _saturday = DateTime(2026, 12, 19);

void main() {
  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  BuildContext host(WidgetTester tester) =>
      tester.element(find.byType(TodayScreen));

  /// Opens the Repeat screen over Today and returns its result.
  Future<Future<RepeatSetting?>> open(
    WidgetTester tester, {
    DateTime? start,
    RepeatRule? rule,
    String? assigneeId,
    String? turnWithId,
    List<Member> members = const [],
    double width = 1280,
    DateTime Function()? now,
  }) async {
    final h = await Harness.create(now: now);
    await h.pump(tester, width: width, height: 900);
    final result = showRepeatSheet(
      host(tester),
      start: start ?? _saturday,
      rule: rule,
      assigneeId: assigneeId,
      turnWithId: turnWithId,
      members: members,
    );
    await tester.pumpAndSettle();
    return result;
  }

  Future<void> pick(WidgetTester tester, String key, String option) async {
    await tapAndSettle(tester, find.byKey(ValueKey(key)));
    await tapAndSettle(tester, find.text(option).last);
  }

  testWidgets('a task with no repeat starts on fixed days, every 1 week', (
    tester,
  ) async {
    final result = await open(tester);
    expect(find.bySemanticsLabel('Fixed days'), findsOneWidget);
    expect(find.bySemanticsLabel('After done'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Every\W+1$')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Unit\W+week$')), findsOneWidget);
    final saturday = tester.getSemantics(find.bySemanticsLabel('Saturday'));
    expect(saturday, isSemantics(isSelected: true));
    await tapAndSettle(tester, find.bySemanticsLabel('Set repeat'));
    final r = await result;
    expect(
      r?.rule,
      const RepeatRule(
        mode: RepeatMode.fixed,
        unit: RepeatUnit.week,
        weekdays: {DateTime.saturday},
      ),
    );
    expect(r?.turnWithId, isNull);
  });

  testWidgets('the weekday buttons show only for weeks', (tester) async {
    final result = await open(tester);
    expect(find.bySemanticsLabel('Monday'), findsOneWidget);
    await pick(tester, 'repeat-every', '2');
    await pick(tester, 'repeat-unit', 'days');
    expect(find.bySemanticsLabel('Monday'), findsNothing);
    await tapAndSettle(tester, find.bySemanticsLabel('Set repeat'));
    expect(
      (await result)?.rule,
      const RepeatRule(mode: RepeatMode.fixed, unit: RepeatUnit.day, every: 2),
    );
  });

  testWidgets('a month uses the day of the task date', (tester) async {
    final result = await open(tester);
    await pick(tester, 'repeat-unit', 'month');
    await tapAndSettle(tester, find.bySemanticsLabel('Set repeat'));
    expect(
      (await result)?.rule,
      const RepeatRule(
        mode: RepeatMode.fixed,
        unit: RepeatUnit.month,
        monthDay: 19,
      ),
    );
  });

  testWidgets('after done waits and names the next date', (tester) async {
    final result = await open(
      tester,
      start: DateTime(2026, 12, 22),
      now: () => DateTime(2026, 12, 22, 10),
    );
    await tapAndSettle(tester, find.bySemanticsLabel('After done'));
    expect(find.text('Wait'), findsOneWidget);
    expect(find.text('Every'), findsNothing);
    await pick(tester, 'repeat-every', '3');
    await pick(tester, 'repeat-unit', 'months');
    expect(
      find.text('If you finish it today, the next date is Mon 22 Mar.'),
      findsOneWidget,
    );
    await tapAndSettle(tester, find.bySemanticsLabel('Set repeat'));
    expect(
      (await result)?.rule,
      const RepeatRule(
        mode: RepeatMode.afterDone,
        unit: RepeatUnit.month,
        every: 3,
      ),
    );
  });

  testWidgets('Ends takes a date, and No date means Never', (tester) async {
    final result = await open(tester);
    expect(find.bySemanticsLabel('Ends: Never'), findsOneWidget);
    await tapAndSettle(tester, find.bySemanticsLabel('Ends: Never'));
    await tapAndSettle(tester, find.text('31'));
    await tapAndSettle(tester, find.bySemanticsLabel('Done: pick date'));
    expect(find.bySemanticsLabel('Ends: Thu 31 Dec'), findsOneWidget);
    await tapAndSettle(tester, find.bySemanticsLabel('Ends: Thu 31 Dec'));
    await tapAndSettle(tester, find.bySemanticsLabel('Remove date'));
    expect(find.bySemanticsLabel('Ends: Never'), findsOneWidget);
    await tapAndSettle(tester, find.bySemanticsLabel('Ends: Never'));
    await tapAndSettle(tester, find.text('31'));
    await tapAndSettle(tester, find.bySemanticsLabel('Done: pick date'));
    await tapAndSettle(tester, find.bySemanticsLabel('Set repeat'));
    expect((await result)?.rule.endDate, DateTime(2026, 12, 31));
  });

  testWidgets('an end before the first date is an error', (tester) async {
    var closed = false;
    final result = await open(tester);
    result.then((_) => closed = true);
    await tapAndSettle(tester, find.bySemanticsLabel('Ends: Never'));
    await tapAndSettle(tester, find.text('11'));
    await tapAndSettle(tester, find.bySemanticsLabel('Done: pick date'));
    expect(find.text('Choose a date after the first date'), findsOneWidget);
    await tapAndSettle(tester, find.bySemanticsLabel('Set repeat'));
    expect(closed, isFalse);
    expect(find.text('Repeat'), findsOneWidget);
  });

  testWidgets('turns show only for a shared list and start off', (
    tester,
  ) async {
    await open(tester, members: _two.sublist(0, 1));
    expect(find.bySemanticsLabel('Take turns'), findsNothing);
  });

  testWidgets('turns with two members name the user first', (tester) async {
    final result = await open(tester, members: _two);
    final turns = tester.getSemantics(find.bySemanticsLabel('Take turns'));
    expect(turns, isSemantics(hasToggledState: true, isToggled: false));
    expect(find.text('First'), findsNothing);
    await tapAndSettle(tester, find.bySemanticsLabel('Take turns'));
    expect(find.bySemanticsLabel(RegExp(r'^First\W+You$')), findsOneWidget);
    expect(find.text('Then'), findsNothing);
    // The next dates name the person of each one.
    expect(find.text('Sat 26 Dec'), findsOneWidget);
    expect(find.text('Sat 2 Jan'), findsOneWidget);
    expect(find.text('Sat 9 Jan'), findsOneWidget);
    expect(find.text('Maria'), findsNWidgets(2));
    await tapAndSettle(tester, find.bySemanticsLabel('Set repeat'));
    final r = await result;
    expect(r?.assigneeId, me);
    expect(r?.turnWithId, partner);
  });

  testWidgets('turns start with the assignee', (tester) async {
    await open(
      tester,
      members: _two,
      assigneeId: partner,
      rule: const RepeatRule(
        mode: RepeatMode.fixed,
        unit: RepeatUnit.week,
        weekdays: {DateTime.saturday},
      ),
    );
    await tapAndSettle(tester, find.bySemanticsLabel('Take turns'));
    expect(find.bySemanticsLabel(RegExp(r'^First\W+Maria$')), findsOneWidget);
  });

  testWidgets('Then shows for three members', (tester) async {
    final result = await open(tester, members: _three);
    await tapAndSettle(tester, find.bySemanticsLabel('Take turns'));
    expect(find.text('Then'), findsOneWidget);
    await pick(tester, 'repeat-then', 'Ivan');
    await tapAndSettle(tester, find.bySemanticsLabel('Set repeat'));
    final r = await result;
    expect(r?.assigneeId, me);
    expect(r?.turnWithId, 'u3');
  });

  testWidgets('Back returns null', (tester) async {
    final result = await open(tester);
    await tapAndSettle(tester, find.bySemanticsLabel('Back'));
    expect(await result, isNull);
  });

  testWidgets('the change question returns the choice', (tester) async {
    await Harness.create().then((h) => h.pump(tester));
    for (final (button, choice) in [
      ('Only 19 Dec', ChangeScope.only),
      ('19 Dec and later', ChangeScope.later),
      ('Cancel', null),
    ]) {
      final result = askChangeScope(
        host(tester),
        date: '2026-12-19',
        title: 'Vacuum the flat',
        words: 'every Saturday',
      );
      await tester.pumpAndSettle();
      expect(find.text('Which dates do you want to change?'), findsOneWidget);
      expect(
        find.text('Vacuum the flat repeats every Saturday.'),
        findsOneWidget,
      );
      await tapAndSettle(tester, find.text(button));
      expect(await result, choice);
    }
  });

  testWidgets('the skip question returns the choice', (tester) async {
    await Harness.create().then((h) => h.pump(tester));
    for (final (button, choice) in [
      ('Skip 19 Dec', SkipOrStop.skip),
      ('Stop the repeat', SkipOrStop.stop),
      ('Cancel', null),
    ]) {
      final result = askSkipOrStop(host(tester), date: '2026-12-19');
      await tester.pumpAndSettle();
      expect(find.text('Skip this date or stop the repeat?'), findsOneWidget);
      expect(
        find.text(
          'If you stop it, all open dates go away. The dates that you '
          'finished stay.',
        ),
        findsOneWidget,
      );
      await tapAndSettle(tester, find.text(button));
      expect(await result, choice);
    }
  });

  testWidgets('nothing overflows on a phone', (tester) async {
    await open(tester, members: _three, width: 390);
    await tapAndSettle(tester, find.bySemanticsLabel('Take turns'));
    expect(tester.takeException(), isNull);
    await tapAndSettle(tester, find.bySemanticsLabel('After done'));
    expect(tester.takeException(), isNull);
  });
}
