import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/domain/quick_add.dart';
import 'package:todo_grande/domain/repeat.dart';

DateTime _day(String s) {
  final d = DateTime.parse(s);
  return DateTime(d.year, d.month, d.day);
}

void main() {
  group('the shared date cases', () {
    final cases = jsonDecode(
      File('../schema/testdata/repeat_dates.json').readAsStringSync(),
    ) as Map<String, dynamic>;

    for (final c in (cases['fixed'] as List).cast<Map<String, dynamic>>()) {
      test(c['name'] as String, () {
        final r = c['rule'] as Map<String, dynamic>;
        final rule = RepeatRule(
          mode: RepeatMode.parse(r['mode'] as String),
          unit: RepeatUnit.values.byName(r['unit'] as String),
          every: r['every'] as int,
          weekdays: weekdaysOfBits(r['weekdays'] as int? ?? 0),
          monthDay: r['month_day'] as int?,
          endDate: r['end_date'] == null ? null : _day(r['end_date'] as String),
        );
        final want = (c['dates'] as List).cast<String>();
        // One more than the cases, to see the end of a rule with all its dates.
        final got = rule
            .datesAfter(_day(r['start_date'] as String))
            .take(want.length + 1)
            .map(formatDate)
            .toList();
        if (c['all'] == true) {
          expect(got, want);
        } else {
          expect(got.take(want.length), want);
        }
      });
    }

    for (final c in (cases['after'] as List).cast<Map<String, dynamic>>()) {
      test('${c['every']} ${c['unit']} after ${c['date']}', () {
        final d = addWait(
          _day(c['date'] as String),
          RepeatUnit.values.byName(c['unit'] as String),
          c['every'] as int,
        );
        expect(formatDate(d), c['result']);
      });
    }
  });

  test('the words of a rule', () {
    const fixed = RepeatMode.fixed;
    final rows = <(RepeatRule, String)>[
      (const RepeatRule(mode: fixed, unit: RepeatUnit.day), 'every day'),
      (
        const RepeatRule(mode: fixed, unit: RepeatUnit.day, every: 3),
        'every 3 days',
      ),
      (
        const RepeatRule(
          mode: fixed,
          unit: RepeatUnit.week,
          weekdays: {DateTime.tuesday},
        ),
        'every Tuesday',
      ),
      (
        const RepeatRule(
          mode: fixed,
          unit: RepeatUnit.week,
          weekdays: {DateTime.thursday, DateTime.monday},
        ),
        'every Monday and Thursday',
      ),
      (
        const RepeatRule(
          mode: fixed,
          unit: RepeatUnit.week,
          weekdays: {DateTime.monday, DateTime.wednesday, DateTime.friday},
        ),
        'every Monday, Wednesday and Friday',
      ),
      (
        const RepeatRule(
          mode: fixed,
          unit: RepeatUnit.week,
          weekdays: {1, 2, 3, 4, 5},
        ),
        'every weekday',
      ),
      (
        const RepeatRule(
          mode: fixed,
          unit: RepeatUnit.week,
          every: 2,
          weekdays: {DateTime.tuesday},
        ),
        'every 2 weeks on Tuesday',
      ),
      (
        const RepeatRule(mode: fixed, unit: RepeatUnit.month, monthDay: 1),
        'every month on the 1st',
      ),
      (
        const RepeatRule(
          mode: fixed,
          unit: RepeatUnit.month,
          every: 3,
          monthDay: 22,
        ),
        'every 3 months on the 22nd',
      ),
      (
        const RepeatRule(mode: fixed, unit: RepeatUnit.year, monthDay: 5),
        'every year on 5 May',
      ),
      (
        const RepeatRule(
          mode: RepeatMode.afterDone,
          unit: RepeatUnit.month,
          every: 3,
        ),
        '3 months after done',
      ),
      (
        const RepeatRule(mode: RepeatMode.afterDone, unit: RepeatUnit.day),
        '1 day after done',
      ),
    ];
    for (final (rule, words) in rows) {
      expect(rule.words(DateTime(2027, 5, 5)), words);
    }
  });

  test('a move of the first date changes only a clear rule', () {
    const sat = RepeatRule(
      mode: RepeatMode.fixed,
      unit: RepeatUnit.week,
      weekdays: {DateTime.saturday},
    );
    expect(
      sat.shifted(DateTime(2026, 12, 19), DateTime(2026, 12, 20)),
      const RepeatRule(
        mode: RepeatMode.fixed,
        unit: RepeatUnit.week,
        weekdays: {DateTime.sunday},
      ),
    );

    const first = RepeatRule(
      mode: RepeatMode.fixed,
      unit: RepeatUnit.month,
      monthDay: 1,
    );
    expect(
      first.shifted(DateTime(2027, 1, 1), DateTime(2027, 1, 3)),
      const RepeatRule(
        mode: RepeatMode.fixed,
        unit: RepeatUnit.month,
        monthDay: 3,
      ),
    );

    const two = RepeatRule(
      mode: RepeatMode.fixed,
      unit: RepeatUnit.week,
      weekdays: {DateTime.monday, DateTime.thursday},
    );
    expect(two.shifted(DateTime(2026, 12, 21), DateTime(2026, 12, 22)), two);

    const days = RepeatRule(
      mode: RepeatMode.fixed,
      unit: RepeatUnit.day,
      every: 3,
    );
    expect(days.shifted(DateTime(2026, 12, 21), DateTime(2026, 12, 22)), days);
  });

  test('the weekday number in both directions', () {
    expect(weekdayBits({DateTime.monday, DateTime.thursday}), 9);
    expect(weekdayBits({DateTime.sunday}), 64);
    expect(weekdaysOfBits(31), {1, 2, 3, 4, 5});
    expect(weekdaysOfBits(0), isEmpty);
  });

  test('turns give the later dates to the other person', () {
    expect(
      [for (var n = 1; n <= 3; n++) repeatAssignee(n, 'A', 'B')],
      ['B', 'A', 'B'],
    );
    expect(repeatAssignee(1, 'A', null), 'A');
  });
}
