import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/domain/quick_add.dart';

const _months = [
  'january', 'february', 'march', 'april', 'may', 'june', 'july', 'august', //
  'september', 'october', 'november', 'december',
];
const _weekdays = [
  'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', //
  'sunday',
];
const _ones = [
  '', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', //
  'nine', 'ten', 'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen',
  'sixteen', 'seventeen', 'eighteen', 'nineteen',
];
const _tens = [
  '', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', //
  'seventy', 'eighty', 'ninety',
];
const _ordinals = [
  '', 'first', 'second', 'third', 'fourth', 'fifth', 'sixth', 'seventh', //
  'eighth', 'ninth', 'tenth', 'eleventh', 'twelfth', 'thirteenth',
  'fourteenth', 'fifteenth', 'sixteenth', 'seventeenth', 'eighteenth',
  'nineteenth',
];

String _cardinal(int n, [String join = ' ']) => n < 20
    ? _ones[n]
    : n % 10 == 0
    ? _tens[n ~/ 10]
    : '${_tens[n ~/ 10]}$join${_ones[n % 10]}';

String _spokenOrdinal(int n, [String join = ' ']) => n < 20
    ? _ordinals[n]
    : n % 10 == 0
    ? '${_tens[n ~/ 10].replaceFirst('y', 'ie')}th'
    : '${_tens[n ~/ 10]}$join${_ordinals[n % 10]}';

String _ordinal(int n) {
  final ending = n ~/ 10 == 1
      ? 'th'
      : switch (n % 10) {
          1 => 'st',
          2 => 'nd',
          3 => 'rd',
          _ => 'th',
        };
  return '$n$ending';
}

const _lists = [ListRef(id: 'inbox', name: 'Inbox', isInbox: true)];

/// Texts that have no date, no time and no number.
const _titles = [
  'call mom',
  'buy milk',
  'check scalable capital to remove the savings plan',
  'I would like to pay the rent so that it does not fail',
  'renew passport',
  'book a table with Ana and Ivan',
  'talk about the plan at home',
  'put toys in a box',
];

class _Gen {
  _Gen(int seed) : _random = Random(seed);
  final Random _random;

  int number(int from, int to) => from + _random.nextInt(to - from + 1);
  T pick<T>(List<T> values) => values[_random.nextInt(values.length)];
  bool chance() => _random.nextBool();

  DateTime now() => DateTime(
    number(2026, 2032),
    number(1, 12),
    number(1, 28),
    number(0, 23),
    number(0, 59),
  );

  String casing(String s) => switch (number(0, 3)) {
    0 => s.toUpperCase(),
    1 =>
      s
          .split(' ')
          .map((w) {
            return w.isEmpty ? w : w[0].toUpperCase() + w.substring(1);
          })
          .join(' '),
    _ => s,
  };

  /// The phrase before, after or inside a title, and that title.
  (String, String) sentence(String phrase) {
    final title = pick(_titles);
    switch (number(0, 5)) {
      case 0:
        return ('$phrase, $title', title);
      case 3:
        return ('$title, $phrase', title);
      case 4:
        return ('$title ($phrase)', title);
      case 1:
        return ('$title $phrase${pick(['', '.', '!', ',', ' '])}', title);
      case 2:
        final rest = pick(['then rest', 'with Bob', 'please']);
        return ('$title $phrase, $rest', '$title $rest');
      default:
        return ('$title $phrase #inbox', title);
    }
  }
}

/// More seeds: `flutter test --dart-define=SEEDS=3000`.
const _seeds = int.fromEnvironment('SEEDS', defaultValue: 30);

final _failures = <String>[];

/// Runs [body] with many seeds. The seed is in the text of a failure.
void _forAll(String name, void Function(_Gen g, String seed) body) {
  test(name, () {
    for (var seed = 0; seed < _seeds; seed++) {
      body(_Gen(seed), 'seed $seed');
    }
  });
}

String _pad(int n) => n.toString().padLeft(2, '0');

List<String> _years(int y) => [
  '$y',
  'two thousand and ${_cardinal(y - 2000)}',
  'two thousand ${_cardinal(y - 2000)}',
  'two thousand and ${_cardinal(y - 2000, '-')}',
  'twenty ${_cardinal(y - 2000)}',
  'twenty ${_cardinal(y - 2000, '-')}',
  'twenty-${_cardinal(y - 2000, '-')}',
  '2000 and ${y - 2000}',
];

/// Day and month in words, all with a sign that this is a date.
List<String> _dayMonths(DateTime d) {
  final names = [
    _months[d.month - 1],
    _months[d.month - 1].substring(0, 3),
    if (d.month == 9) 'sept',
  ];
  return [
    for (final m in names) ...[
      for (final day in [
        '${d.day}',
        _ordinal(d.day),
        _spokenOrdinal(d.day),
        _spokenOrdinal(d.day, '-'),
        _cardinal(d.day),
      ]) ...[
        'on $day $m',
        'on the $day of $m',
        'on the $day $m',
        'by the $day of $m',
        'on $m $day',
        'by $m $day',
        'due on $m $day',
        'on $m the $day',
      ],
      'the ${_ordinal(d.day)} of $m',
      'the ${_spokenOrdinal(d.day)} of $m',
      '${_ordinal(d.day)} $m',
      '$m ${_ordinal(d.day)}',
      '$m ${d.day}',
      '${d.day} $m',
      '${d.day}$m',
      '${d.day}-$m',
    ],
  ];
}

List<String> _fullDates(DateTime d, _Gen g) {
  final weekday = _weekdays[d.weekday - 1];
  final numeric = [
    formatDate(d),
    '${d.year}/${_pad(d.month)}/${_pad(d.day)}',
    '${d.day}.${d.month}.${d.year}',
    '${_pad(d.day)}.${_pad(d.month)}.${d.year}',
    '${d.day}/${d.month}/${d.year}',
    '${_pad(d.day)}-${_pad(d.month)}-${d.year}',
    '${d.day}.${d.month}.${d.year - 2000}',
    if (d.day > 12) '${d.month}/${d.day}/${d.year}',
  ];
  final words = [
    for (final text in _dayMonths(d))
      '$text${g.pick([' ', ', ', ' , ', ' of '])}${g.pick(_years(d.year))}',
  ];
  return [
    ...words,
    for (final n in numeric) ...[n, 'on $n', 'by $n', '$weekday $n'],
    for (final w in words)
      if (!w.startsWith(RegExp('by|due|on')))
        'on $weekday${g.pick([' ', ', '])}$w',
  ];
}

/// The time phrases of a minute of the day.
List<String> _times(int hour, int minute) {
  final h12 = hour % 12 == 0 ? 12 : hour % 12;
  final half = hour < 12 ? 'am' : 'pm';
  final dots = hour < 12 ? 'a.m.' : 'p.m.';
  final part = hour < 12
      ? 'in the morning'
      : hour < 18
      ? 'in the afternoon'
      : 'in the evening';
  final word = _cardinal(h12);
  final next = _cardinal(h12 % 12 + 1);
  final m = _pad(minute);
  // The hour after midnight and after noon has its own words.
  final nextSame = hour % 12 != 11;
  return [
    '$hour:$m',
    'at $hour:$m',
    'at ${_pad(hour)}:$m',
    'at $h12:$m $half',
    '$h12:$m$half',
    '$h12:$m $dots',
    'at $h12.$m $half',
    'by $h12:$m $half',
    'around $hour:$m',
    'at $h12:$m $part',
    '@ $h12:$m $half',
    if (minute == 0) ...[
      'at $h12 $half',
      '$h12$half',
      '$h12 $dots',
      'at $word $half',
      '$word $half',
      'at $h12 $part',
      'at $word $part',
      "at $word o'clock $part",
      "at $word o'clock $half",
      'at $word o clock $half',
      'by $h12 $half',
      if (hour > 12) 'at ${_cardinal(hour)}',
      if (hour > 12) 'at ${_cardinal(hour)} hundred',
      if (hour == 12) ...['at noon', 'at 12 noon', 'by midday'],
    ],
    if (minute == 15) ...[
      'at quarter past $word $part',
      'at a quarter past $h12 $half',
      'quarter past $word $half',
      'at quarter after $word $half',
    ],
    if (minute == 30) ...[
      'at half past $word $part',
      'half past $h12 $half',
      'by half past $word $half',
    ],
    if (minute == 45 && nextSame) ...[
      'at quarter to $next $part',
      'quarter to $next $half',
    ],
    if (minute > 0 && minute < 10) 'at $word oh ${_cardinal(minute)} $half',
    if (minute > 0 && minute < 30) ...[
      'at ${_cardinal(minute)} past $word $half',
      'at ${_cardinal(minute)} minutes past $word $part',
    ],
    if (minute > 30 && nextSame)
      'at ${_cardinal(60 - minute)} minutes to $next $half',
    if (minute > 9) ...[
      'at $word ${_cardinal(minute)} $half',
      'at $word ${_cardinal(minute, '-')} $part',
      '$word ${_cardinal(minute)} $half',
      if (hour > 12 && hour != 20) 'at ${_cardinal(hour)} ${_cardinal(minute)}',
    ],
  ];
}

void main() {
  void check(
    String text,
    DateTime now,
    String title,
    String? date,
    String? time,
    String seed,
  ) {
    final q = parseQuickAdd(text, now, _lists);
    final actual = (q.title, q.date, q.time);
    if (actual != (title, date, time)) {
      _failures.add('$seed: "$text" at $now gives $actual, not $date $time');
    }
  }

  setUp(_failures.clear);
  tearDown(() {
    if (_failures.isEmpty) return;
    fail('${_failures.length} failures\n${_failures.take(30).join('\n')}');
  });

  _forAll('a full date in each form', (g, seed) {
    final now = g.now();
    final d = DateTime(
      g.number(now.year, 2099),
      g.number(1, 12),
      g.number(1, 31),
    );
    for (final form in _fullDates(d, g)) {
      final (text, title) = g.sentence(g.casing(form));
      check(text, now, title, formatDate(d), null, seed);
    }
  });

  _forAll('a date with no year is the next one', (g, seed) {
    final now = g.now();
    final d = addDays(now, g.number(0, 364));
    for (final form in [
      ..._dayMonths(d),
      '${d.day}.${d.month}',
      'on ${d.day}/${d.month}',
      'on ${_pad(d.day)}-${_pad(d.month)}',
    ]) {
      final (text, title) = g.sentence(g.casing(form));
      check(text, now, title, formatDate(d), null, seed);
    }
  });

  test('each minute of a day in each form', () {
    final g = _Gen(1);
    for (var m = 0; m < 1440; m++) {
      final now = g.now();
      final (hour, minute) = (m ~/ 60, m % 60);
      final time = '${_pad(hour)}:${_pad(minute)}';
      final date = time.compareTo(hhmm(now)) < 0 ? addDays(now, 1) : now;
      for (final form in _times(hour, minute)) {
        final (text, title) = g.sentence(g.casing(form));
        check(text, now, title, formatDate(date), time, 'minute $m');
      }
    }
  });

  _forAll('a date and a time in both orders', (g, seed) {
    final now = g.now();
    final d = DateTime(
      g.number(now.year, 2099),
      g.number(1, 12),
      g.number(1, 28),
    );
    final (hour, minute) = (g.number(0, 23), g.number(0, 59));
    final date = g.pick(_fullDates(d, g));
    final time = g.pick(_times(hour, minute));
    // "two thousand forty six thirty am" with no pause has two meanings.
    final spoken = RegExp('^[a-z]').hasMatch(time) && !time.startsWith('at ');
    final join = spoken ? ', ' : g.pick([' ', ', ']);
    for (final form in ['$date$join$time', '$time$join$date']) {
      final (text, title) = g.sentence(g.casing(form));
      check(
        text,
        now,
        title,
        formatDate(d),
        '${_pad(hour)}:${_pad(minute)}',
        seed,
      );
    }
  });

  _forAll('relative days', (g, seed) {
    final now = g.now();
    final n = g.number(1, 99);
    final w = g.number(1, 7);
    final weekday = _weekdays[w - 1];
    final short = weekday.substring(0, 3);
    final nextWeek = addDays(now, 7 - now.weekday + w);
    final coming = addDays(now, (w - now.weekday) % 7);
    final days = {
      'in $n days': addDays(now, n),
      'in ${_cardinal(n)} days': addDays(now, n),
      'in ${_cardinal(n, '-')} days': addDays(now, n),
      '$n days from now': addDays(now, n),
      '${_cardinal(n)} days from today': addDays(now, n),
      '$n days from tomorrow': addDays(now, n + 1),
      '$n weeks from now': addDays(now, 7 * n),
      'in ${_cardinal(n)} weeks': addDays(now, 7 * n),
      'in $n weeks time': addDays(now, 7 * n),
      'a week from $weekday': addDays(coming, 7),
      'two weeks after $weekday': addDays(coming, 14),
      'in a couple of days': addDays(now, 2),
      'in a fortnight': addDays(now, 14),
      'today': now,
      'later today': now,
      'by today': now,
      for (final t in ['tomorrow', 'tmrw', 'tmr', 'tommorow']) ...{
        t: addDays(now, 1),
        'by $t': addDays(now, 1),
        'the day after $t': addDays(now, 2),
        'day after $t': addDays(now, 2),
      },
      for (final name in [weekday, short]) ...{
        name: coming,
        'on $name': coming,
        'by $name': coming,
        'for $name': coming,
        'due $name': coming,
        'this $name': coming,
        'this coming $name': coming,
        'next $name': coming.day == now.day ? addDays(now, 7) : coming,
        '$name next week': nextWeek,
        'on $name of next week': nextWeek,
        'next week $name': nextWeek,
        'next week on $name': nextWeek,
      },
      'next week': addDays(now, 7),
      'by next week': addDays(now, 7),
      'at the end of the month': DateTime(now.year, now.month + 1, 0),
      'by the end of next month': DateTime(now.year, now.month + 2, 0),
      'by end of year': DateTime(now.year, 12, 31),
    };
    for (final MapEntry(key: form, value: d) in days.entries) {
      final title = g.pick(_titles);
      for (final text in [
        '${g.casing(form)}, $title',
        '$title ${g.casing(form)}.',
      ]) {
        check(text, now, title, formatDate(d), null, seed);
      }
    }
  });

  _forAll('a day with no month is the next one', (g, seed) {
    final now = g.now();
    final d = addDays(now, g.number(0, 27));
    for (final form in [
      'on the ${_ordinal(d.day)}',
      'on the ${_spokenOrdinal(d.day)}',
      'by the ${_ordinal(d.day)}',
      '${_weekdays[d.weekday - 1]} the ${_ordinal(d.day)}',
      'on ${_weekdays[d.weekday - 1]}, the ${_spokenOrdinal(d.day)}',
    ]) {
      final (text, title) = g.sentence(form);
      // A month between has no such day, or this day is nearer.
      check(text, now, title, formatDate(d), null, seed);
    }
  });

  _forAll('relative times', (g, seed) {
    final now = g.now();
    final (h, m) = (g.number(1, 23), g.number(1, 59));
    final spans = {
      'in $m minutes': m,
      'in ${m}min': m,
      'in ${_cardinal(m)} minutes': m,
      '$m minutes from now': m,
      'in $h hours': h * 60,
      'in ${h}h': h * 60,
      'in half an hour': 30,
      'in an hour and a half': 90,
      'in $h.5 hours': h * 60 + 30,
      'in ${_cardinal(h)} and a half hours': h * 60 + 30,
      'in $h hours and $m minutes': h * 60 + m,
      'in ${h}h${_pad(m)}m': h * 60 + m,
      'an hour from now': 60,
    };
    for (final MapEntry(key: form, value: minutes) in spans.entries) {
      final (text, title) = g.sentence(g.casing(form));
      final t = now.add(Duration(minutes: minutes));
      check(text, now, title, formatDate(t), hhmm(t), seed);
    }
  });

  _forAll('random words keep the rules', (g, seed) {
    const parts = [
      'on', 'the', 'of', 'in', 'at', 'by', 'for', 'and', 'a', 'an', 'to', //
      'past', 'half', 'quarter', 'next', 'this', 'every', 'each', 'other',
      'day', 'week', 'month', 'year', 'days', 'minutes', 'hour', 'after',
      'from', 'now', 'today', 'tomorrow', 'tonight', 'end', 'weekend', 'two',
      'thousand', 'twenty', 'twenty-', 'twenty-eighth', 'first', 'second',
      'eight', 'may', 'march', 'april', 'fri', 'monday,', '28', '28th', '0',
      '0th', '31st', '99', '2027', '2000', '28.', '28.04', '30.02.2027',
      '4/28', '00/00/0000', '9999-12-31', '8pm', '25:00', '8:30', 'p.m.',
      'p', 'm', 'o', "o'clock", 'clock', 'evening', 'morning', 'night',
      'noon', ',', '.', '-', '#', '#x', '@', "'27", 'remind', '15m', 'before',
      'mom', '1.5', 'oh', 'hundred', 'due', 'coming', 'done', 'couple',
      '🎉', 'ден', 'time', 'later', 'weekday', '2h30', '5-may-27',
    ];
    final now = g.now();
    final text = [for (var n = g.number(0, 12); n >= 0; n--) g.pick(parts)]
        .join(' ');
    final q = parseQuickAdd(text, now, _lists);
    final reason = '$seed: "$text" at $now';
    if (q.date != null) {
      expect(q.date, matches(r'^\d{4}-\d\d-\d\d$'), reason: reason);
      expect(formatDate(DateTime.parse(q.date!)), q.date, reason: reason);
    }
    if (q.time != null) {
      expect(q.time, matches(r'^([01]\d|2[0-3]):[0-5]\d$'), reason: reason);
      expect(q.date, isNotNull, reason: reason);
    }
    // The title has words of the text in their order.
    final title = q.title.replaceAll(' ', '').split('');
    var at = 0;
    for (final c in text.replaceAll(' ', '').split('')) {
      if (at < title.length && title[at] == c) at++;
    }
    expect(at, title.length, reason: reason);

    final literal = parseQuickAdd(text, now, _lists, readDates: false);
    expect((literal.date, literal.time), (null, null), reason: reason);
  });

  test('titles with no date stay the same', () {
    final now = DateTime(2026, 12, 6, 10);
    for (final title in [
      ..._titles,
      'Look at 5 houses',
      'Buy 5 may flowers',
      'See if the second may fail',
      'The first march was long',
      'Be the first',
      'I may first call Bob',
      'We may need 5 people',
      'Fix the lamp on the first floor',
      'Meet Bob on the 5th floor',
      'Meet at 5th avenue',
      'Buy 1/2 cup of rice',
      'Open 24/7',
      'Bring 5-6 people',
      'Walk 5 to 10 km',
      'Run 3.5 hours',
      'Buy 2 or 3 apples',
      'Pay 2000 euros',
      'Pay 2027 euros',
      'Stop by the office',
      'Divide by 5',
      'Order 12 eggs',
      'First of all call Bob',
      'One of the cafes',
      'Second half of the match',
      'Watch season one',
      'Read chapter twenty eight',
      'Version 8.30',
      'Drive around 8 blocks',
      'Wait an hour',
      'The day after the party',
      'End of story',
      'Play half of the game',
      'Pick a quarter to spend',
      'Weekend plans',
      'Plan the march',
      'Buy one of april fools',
      'Buy 3.5 kg of meat',
      'Pay 12.10 euros',
      'Call April 5 times',
      'Take 2 in the evening',
      'Prepare March 2027 budget',
      'Email the May report',
      'Do the second thing on the list',
      'Celebrate the 5th anniversary',
      'Watch 28 days later',
      'Call +359 88 123 4567',
      'Upgrade to version 3.4.1',
      'Let the cat out at night',
    ]) {
      final q = parseQuickAdd(title, now, _lists);
      expect((q.title, q.date, q.time), (title, null, null), reason: title);
    }
  });
}
