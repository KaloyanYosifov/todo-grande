import 'repeat.dart';

/// A list that quick add can name with `#name`.
class ListRef {
  const ListRef({required this.id, required this.name, this.isInbox = false});

  final String id;
  final String name;
  final bool isInbox;
}

/// The result of quick add. Dates are `YYYY-MM-DD` and times `HH:MM`.
class QuickAdd {
  const QuickAdd({
    required this.title,
    required this.listId,
    this.date,
    this.time,
    this.durationMin,
    this.reminderMin,
    this.repeat,
    this.repeatReminderMin,
  });

  final String title;
  final String? listId;
  final String? date;
  final String? time;
  final int? durationMin;
  final int? reminderMin;
  final RepeatRule? repeat;

  /// The reminder of the later tasks of [repeat].
  final int? repeatReminderMin;
}

const _weekdays = {
  'mon': 1,
  'tue': 2,
  'tues': 2,
  'wed': 3,
  'weds': 3,
  'thu': 4,
  'thur': 4,
  'thurs': 4,
  'fri': 5,
  'sat': 6,
  'sun': 7,
  'monday': 1,
  'tuesday': 2,
  'wednesday': 3,
  'thursday': 4,
  'friday': 5,
  'saturday': 6,
  'sunday': 7,
};

const _months = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'sept': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
  'january': 1,
  'february': 2,
  'march': 3,
  'april': 4,
  'june': 6,
  'july': 7,
  'august': 8,
  'september': 9,
  'october': 10,
  'november': 11,
  'december': 12,
};

const _hours = {
  'one': 1,
  'two': 2,
  'three': 3,
  'four': 4,
  'five': 5,
  'six': 6,
  'seven': 7,
  'eight': 8,
  'nine': 9,
  'ten': 10,
  'eleven': 11,
  'twelve': 12,
};

const _numbers = {'a': 1, 'an': 1, ..._hours};

const _cardinals = {
  ..._hours,
  'thirteen': 13,
  'fourteen': 14,
  'fifteen': 15,
  'sixteen': 16,
  'seventeen': 17,
  'eighteen': 18,
  'nineteen': 19,
};

const _ordinals = {
  'first': 1,
  'second': 2,
  'third': 3,
  'fourth': 4,
  'fifth': 5,
  'sixth': 6,
  'seventh': 7,
  'eighth': 8,
  'ninth': 9,
  'tenth': 10,
  'eleventh': 11,
  'twelfth': 12,
  'thirteenth': 13,
  'fourteenth': 14,
  'fifteenth': 15,
  'sixteenth': 16,
  'seventeenth': 17,
  'eighteenth': 18,
  'nineteenth': 19,
  'twentieth': 20,
  'thirtieth': 30,
};

const _decades = {
  'twenty': 20,
  'thirty': 30,
  'forty': 40,
  'fifty': 50,
  'sixty': 60,
  'seventy': 70,
  'eighty': 80,
  'ninety': 90,
};

const _units = {
  'm': 'minute',
  'min': 'minute',
  'mins': 'minute',
  'minute': 'minute',
  'minutes': 'minute',
  'h': 'hour',
  'hr': 'hour',
  'hrs': 'hour',
  'hour': 'hour',
  'hours': 'hour',
  'day': 'day',
  'days': 'day',
  'week': 'week',
  'fortnight': 'fortnight',
  'weeks': 'week',
  'month': 'month',
  'months': 'month',
  'year': 'year',
  'years': 'year',
};

/// [n] with a leading zero, for example `07`.
String twoDigits(int n) => n.toString().padLeft(2, '0');

String formatDate(DateTime d) =>
    '${d.year}-${twoDigits(d.month)}-${twoDigits(d.day)}';

/// The HH:MM of [d].
String hhmm(DateTime d) => '${twoDigits(d.hour)}:${twoDigits(d.minute)}';

/// The day [n] calendar days after the day of [d]. A [Duration] of one day
/// is not one calendar day when the clock changes.
DateTime addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

/// The number of calendar days from the day of [from] to the day of [to].
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

final _yearFirst = RegExp(r'^(\d{4})([-/.])(\d{1,2})\2(\d{1,2})$');
final _yearLast = RegExp(r'^(\d{1,2})([-/.])(\d{1,2})\2(\d{4}|\d{2})$');
final _noYear = RegExp(r'^(\d{1,2})([-/.])(\d{1,2})$');
final _dayName = RegExp(
  r'^(\d{1,2})(st|nd|rd|th)?[-/]?([a-z]{3,9})(?:[-/](\d{4}|\d{2}))?$',
);
final _minutes = RegExp(r'^(\d{1,5})(m|h)$');

/// The minutes of a word such as "15m" or "1h", or null outside
/// [min] to [max]. The limits are those of the task schema.
int? _minutesOf(String word, int min, int max) {
  final m = _minutes.firstMatch(word);
  if (m == null) return null;
  final minutes = int.parse(m[1]!) * (m[2] == 'h' ? 60 : 1);
  return minutes < min || minutes > max ? null : minutes;
}

DateTime? _validDate(int y, int m, int d) {
  final date = DateTime(y, m, d);
  return date.month == m && date.day == d ? date : null;
}

/// Day [day] of the month that is [months] after the month of [d].
DateTime? _dayInMonth(DateTime d, int months, int day) {
  final first = DateTime(d.year, d.month + months);
  return _validDate(first.year, first.month, day);
}

final _number = RegExp(r'^\d{1,4}$');
final _numberUnit = RegExp(r'^(\d{1,4})([a-z]+)$');
final _ordinal = RegExp(r'^(\d{1,2})(st|nd|rd|th)?$');

final _punctuation = RegExp(r'[.,;:!?)]+$');
final _abbreviation = RegExp(
  r'[ap]\.m\.$|^\(?(jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec|mon|tues?|'
  r'weds?|thu|thurs?|fri|sat|sun)\.$',
  caseSensitive: false,
);

/// Word [j] in lower case with no punctuation at its end. Null if punctuation
/// ends the phrase that starts at word [start] before word [j].
String? _wordAt(List<String> words, int start, int j) {
  if (j >= words.length) return null;
  for (var k = start; k < j; k++) {
    if (_punctuation.hasMatch(words[k]) && !_abbreviation.hasMatch(words[k])) {
      return null;
    }
  }
  final word = words[j].toLowerCase().replaceFirst(_punctuation, '');
  return word.startsWith('(') ? word.substring(1) : word;
}

/// The number below 100 from word [j] on, for example "seven", "twenty seven"
/// or "twenty-seventh".
({int value, bool ordinal, int end})? _spokenNumber(List<String> words, int j) {
  String? at(int k) => _wordAt(words, j, k);
  final word = at(j);
  if (word == null) return null;
  final small = _cardinals[word] ?? _ordinals[word];
  if (small != null) {
    return (value: small, ordinal: _ordinals.containsKey(word), end: j + 1);
  }
  final parts = word.split('-');
  final tens = _decades[parts.first];
  if (tens == null || parts.length > 2) return null;
  final joined = parts.length == 2;
  final last = joined ? parts[1] : at(j + 1);
  final ones = _cardinals[last] ?? _ordinals[last];
  // "april twenty, two thousand thirty" is often text with no comma.
  final isYear = !joined && ones == 2 && at(j + 2) == 'thousand';
  if (ones != null && ones < 10 && !isYear) {
    return (
      value: tens + ones,
      ordinal: _ordinals.containsKey(last),
      end: joined ? j + 1 : j + 2,
    );
  }
  return joined ? null : (value: tens, ordinal: false, end: j + 1);
}

final _shortYear = RegExp(r"^['’](\d{2})$");

/// The year from word [j] on, as "2027", "two thousand and twenty seven" or
/// "twenty twenty seven". Only [from] to 2099, so that "2000 euros" is no year.
({int year, int end})? _year(List<String> words, int j, int from) {
  String? at(int k) => _wordAt(words, j, k);
  if (const {'of', 'in'}.contains(at(j)) && at(j + 1) != null) {
    final named = at(j + 1) == 'the' && at(j + 2) == 'year';
    return _year(words, named ? j + 3 : j + 1, from);
  }
  final word = at(j) ?? '';
  final short = _shortYear.firstMatch(word);
  int? year;
  var end = j + 1;
  if (short != null) {
    year = 2000 + int.parse(short[1]!);
  } else if (_number.hasMatch(word) && word != '2000') {
    year = int.parse(word);
  } else if (word.startsWith('twenty-')) {
    final rest = _spokenNumber([word.substring(7), ...words.skip(j + 1)], 0);
    if (rest != null) {
      year = 2000 + rest.value;
      end = j + rest.end;
    }
  } else {
    var k = j;
    if (word == '2000') k++;
    if (const {'two', '2'}.contains(word) && at(j + 1) == 'thousand') k += 2;
    if (k > j && at(k) == 'and') k++;
    if (k == j && word == 'twenty') k++;
    if (k == j || at(k) == null) return null;
    final rest = _spokenNumber(words, k);
    if (RegExp(r'^\d{2}$').hasMatch(at(k)!)) {
      year = 2000 + int.parse(at(k)!);
      end = k + 1;
    } else if (rest != null && !rest.ordinal) {
      year = 2000 + rest.value;
      end = rest.end;
    }
  }
  return year == null || year < from || year > 2099
      ? null
      : (year: year, end: end);
}

/// The day [n] months after [d]. A day that the target month does not have
/// becomes its last day.
DateTime _addMonths(DateTime d, int n) {
  final first = DateTime(d.year, d.month + n);
  final last = DateTime(first.year, first.month + 1, 0).day;
  return DateTime(first.year, first.month, d.day > last ? last : d.day);
}

int? _count(String word) {
  if (_number.hasMatch(word)) {
    final n = int.parse(word);
    return n > 0 ? n : null;
  }
  return _numbers[word];
}

/// The count from word [j] on, as "5", "an", "twenty five" or "a couple of".
({int value, int end})? _countAt(List<String> words, int j) {
  String? at(int k) => _wordAt(words, j, k);
  final word = at(j);
  if (word == null) return null;
  if (word == 'a' && at(j + 1) == 'couple') {
    return (value: 2, end: at(j + 2) == 'of' ? j + 3 : j + 2);
  }
  final count = _count(word);
  if (count != null) return (value: count, end: j + 1);
  final spoken = _spokenNumber(words, j);
  if (spoken == null || spoken.ordinal) return null;
  return (value: spoken.value, end: spoken.end);
}

const _afterPhrase = {
  'at',
  '@',
  'in',
  'by',
  'about',
  'with',
  'to',
  'so',
  'because',
  'if',
  'when', //
  'on',
  'due',
  'today',
  'tomorrow',
  'tonight',
  'from',
  'for',
  'until',
  'then',
  'please',
  'remind',
  'every',
  'each',
  'i', //
  "i'd", "i'll", "i'm", 'i’d', 'i’ll', 'i’m', 'we', "we'll", 'we’ll',
};

/// True if a phrase can end before word [end]: at the end of the text, after
/// punctuation, or before a word that does not belong to a noun.
bool _phraseEnds(List<String> words, int end) {
  if (_wordAt(words, end - 1, end) == null) return true;
  final next = words[end].toLowerCase();
  return next.startsWith('#') ||
      _afterPhrase.contains(next) ||
      _minutesOf(next, 1, 1440) != null ||
      (_clockWord.hasMatch(next) && !_number.hasMatch(next));
}

const _visits = {'stop', 'drop', 'come', 'pass', 'swing', 'go'};

/// True if word [i] is a "by" of a deadline, not of "stop by".
bool _isDeadline(List<String> words, int i) =>
    _wordAt(words, i, i) == 'by' &&
    (i == 0 || !_visits.contains(words[i - 1].toLowerCase()));

/// The date, the time or null, and the number of words of a date phrase.
typedef _DatePhrase = ({DateTime date, String? time, int length});

/// A day and the index of the first word after its phrase.
typedef _Day = ({DateTime date, int end});

/// The date phrase that starts at word [i] of [words], or null.
_DatePhrase? _datePhrase(List<String> words, int i, DateTime now) {
  final relative = _relativePhrase(words, i, now);
  if (relative != null) return relative;
  final today = DateTime(now.year, now.month, now.day);
  String? at(int j) => _wordAt(words, i, j);
  var start = at(i) == 'due' ? i + 1 : i;
  final word = at(start);
  final edge = const {'at', 'over'}.contains(word);
  if (edge || word == 'on' || word == 'for' || _isDeadline(words, start)) {
    start++;
  }
  if (at(start) == null) return null;
  final day = edge
      ? _edgeDay(words, start, true, today)
      : _day(words, start, start > i, today);
  if (day == null) return null;
  // "groceries for sunday lunch" keeps its "for".
  if (word == 'for' && !_phraseEnds(words, day.end)) return null;
  return (date: day.date, time: null, length: day.end - i);
}

const _tomorrow = {
  'tomorrow', 'tomorow', 'tommorow', 'tommorrow', 'tmrw', 'tmr', //
};

/// The day that starts at word [start]. [lead] is true after "on" or "by".
_Day? _day(List<String> words, int start, bool lead, DateTime today) {
  String? at(int j) => _wordAt(words, start, j);
  final first = at(start);
  if (first == 'today') return (date: today, end: start + 1);
  if (first == 'later' && at(start + 1) == 'today') {
    return (date: today, end: start + 2);
  }
  if (_tomorrow.contains(first)) {
    return (date: addDays(today, 1), end: start + 1);
  }
  final edge = _edgeDay(words, start, lead, today);
  if (edge != null) return edge;

  final the = first == 'the' ? start + 1 : start;
  if (at(the + 1) == 'after') {
    if (at(the) == 'week' && at(the + 2) == 'next') {
      return (date: addDays(today, 14), end: the + 3);
    }
    final day = at(the) == 'day' && at(the + 2) != null
        ? _day(words, the + 2, true, today)
        : null;
    if (day != null) return (date: addDays(day.date, 1), end: day.end);
  }

  final monday = addDays(today, 1 - today.weekday);
  final next = first == 'next';
  var k = start;
  if (next) {
    k++;
    if (at(k) == 'week') {
      final j = at(k + 1) == 'on' ? k + 2 : k + 1;
      final weekday = _weekdays[at(j)];
      return weekday == null
          ? (date: addDays(today, 7), end: k + 1)
          : (date: addDays(monday, 6 + weekday), end: j + 1);
    }
    if (at(k) == 'month') {
      var j = at(k + 1) == 'on' ? k + 2 : k + 1;
      if (at(j) == 'the') j++;
      final day = at(j) == null ? null : _dayNumber(words, j);
      final date = day == null || !day.ending
          ? null
          : _dayInMonth(today, 1, day.day);
      return date == null
          ? (date: _addMonths(today, 1), end: k + 1)
          : (date: date, end: day!.end);
    }
    if (at(k) == 'year') return (date: _addMonths(today, 12), end: k + 1);
  } else {
    if (first == 'this') k++;
    if (at(the) == 'coming') k = the;
    if (at(k) == 'coming') k++;
  }

  final weekday = _weekdays[at(k)];
  if (weekday == null) {
    if (k > start) return null;
    return _calendarDate(words, start, lead, today) ??
        _dayOnly(words, start, lead, today);
  }
  final end = k + 1;
  // "wednesday, the 28th of april"
  final named = _calendarDate(words, end, true, today);
  if (named != null &&
      (named.date.weekday == weekday ||
          _calendarDate(words, end, lead, today) != null)) {
    return named;
  }
  final j = at(end) == 'of' ? end + 1 : end;
  if (at(j) == 'next' && at(j + 1) == 'week') {
    return (date: addDays(monday, 6 + weekday), end: j + 2);
  }
  final days = (weekday - today.weekday) % 7;
  final date = addDays(today, next && days == 0 ? 7 : days);
  // "friday the 13th"
  final hasThe = _wordAt(words, end, end) == 'the';
  final number = hasThe && _wordAt(words, end, end + 1) == null
      ? null
      : _dayNumber(words, hasThe ? end + 1 : end);
  if (number != null &&
      number.ending &&
      (!number.spoken || number.day > 12 || _phraseEnds(words, number.end))) {
    for (var n = 0; n < (hasThe ? 60 : 1); n++) {
      final d = addDays(date, 7 * n);
      if (d.day == number.day) return (date: d, end: number.end);
    }
  }
  return (date: date, end: end);
}

/// "this weekend" or "the end of the month". A weekend is its Saturday.
_Day? _edgeDay(List<String> words, int start, bool lead, DateTime today) {
  String? at(int j) => _wordAt(words, start, j);
  var j = start;
  final the = at(j) == 'the';
  if (the) j++;
  final which = at(j);
  if (which == 'this' || which == 'next') j++;
  if (at(j) == 'weekend' && (lead || j > start + (the ? 1 : 0))) {
    final saturday = addDays(today, 6 - today.weekday);
    final date = which == 'next'
        ? addDays(saturday, 7)
        : (today.weekday == 7 ? today : saturday);
    return (date: date, end: j + 1);
  }
  if (which != 'end' || at(j + 1) != 'of') return null;
  j += 2;
  final next = at(j) == 'next';
  final named = next || at(j) == 'the' || at(j) == 'this';
  if (named) j++;
  if (!lead && !the && !named && !_phraseEnds(words, j + 1)) return null;
  return switch (at(j)) {
    'month' => (
      date: DateTime(today.year, today.month + (next ? 2 : 1), 0),
      end: j + 1,
    ),
    'year' => (date: DateTime(today.year + (next ? 1 : 0), 12, 31), end: j + 1),
    _ => null,
  };
}

/// A length of time from word [j] on: "5 minutes", "an hour and a half",
/// "1h30m" or "two hours and 15 minutes".
({int count, String unit, int end})? _span(List<String> words, int j) {
  String? at(int k) => _wordAt(words, j, k);
  String? unitAt(int k) => _units[at(k)?.replaceFirst(RegExp("['’]s?\$"), '')];
  bool half(int k) => at(k) == 'and' && at(k + 1) == 'a' && at(k + 2) == 'half';
  final word = at(j);
  if (word == null) return null;
  if (word == 'half' &&
      const {'a', 'an'}.contains(at(j + 1)) &&
      at(j + 2) == 'hour') {
    return (count: 30, unit: 'minute', end: j + 3);
  }
  final both = RegExp(r'^(\d{1,2})h(\d{1,2})(?:m|min)?$').firstMatch(word);
  if (both != null) {
    final minutes = int.parse(both[1]!) * 60 + int.parse(both[2]!);
    return (count: minutes, unit: 'minute', end: j + 1);
  }
  final decimal = RegExp(r'^(\d{1,2})[.,]5([a-z]*)$').firstMatch(word);
  if (decimal != null) {
    final joined = decimal[2]!.isNotEmpty;
    final unit = joined ? _units[decimal[2]] : unitAt(j + 1);
    if (unit != 'hour') return null;
    return (
      count: int.parse(decimal[1]!) * 60 + 30,
      unit: 'minute',
      end: joined ? j + 1 : j + 2,
    );
  }
  final joined = _numberUnit.firstMatch(word);
  if (joined != null) {
    final count = _count(joined[1]!);
    final unit = _units[joined[2]!];
    if (count == null || unit == null) return null;
    return (count: count, unit: unit, end: j + 1);
  }

  final count = _countAt(words, j);
  if (count == null) return null;
  final halfFirst = half(count.end);
  var k = halfFirst ? count.end + 3 : count.end;
  final unit = unitAt(k);
  if (unit == null) return null;
  k++;
  if (halfFirst || half(k)) {
    final end = halfFirst ? k : k + 3;
    return switch (unit) {
      'hour' => (count: count.value * 60 + 30, unit: 'minute', end: end),
      'year' => (count: count.value * 12 + 6, unit: 'month', end: end),
      _ => null,
    };
  }
  if (unit == 'hour') {
    final m = at(k) == 'and' ? k + 1 : k;
    final minutes = at(m) == null ? null : _countAt(words, m);
    if (minutes != null && unitAt(minutes.end) == 'minute') {
      return (
        count: count.value * 60 + minutes.value,
        unit: 'minute',
        end: minutes.end + 1,
      );
    }
  }
  return (count: count.value, unit: unit, end: k);
}

/// "in 5 minutes", "in 2 weeks", "a week from now" or "two days after friday".
_DatePhrase? _relativePhrase(List<String> words, int i, DateTime now) {
  String? at(int j) => _wordAt(words, i, j);
  final hasIn = at(i) == 'in';
  if (hasIn && at(i + 1) == null) return null;
  final span = _span(words, hasIn ? i + 1 : i);
  if (span == null) return null;
  final (:count, :unit, end: spanEnd) = span;
  final clock = unit == 'minute' || unit == 'hour';
  var end = spanEnd;
  var from = DateTime(now.year, now.month, now.day);
  final link = at(end);
  final next = at(end + 1);
  if (link == 'from' && (next == 'now' || next == 'today')) {
    end += 2;
  } else if ((link == 'from' || link == 'after') && !clock && next != null) {
    final day = _day(words, end + 1, true, from);
    if (day == null && !hasIn) return null;
    from = day?.date ?? from;
    end = day?.end ?? end;
  } else if (!hasIn) {
    return null;
  } else if (link == 'time' && _phraseEnds(words, end + 1)) {
    end++;
  } else if (unit == 'week') {
    // "in two weeks on friday"
    final j = link == 'on' ? end + 1 : end;
    final weekday = _weekdays[at(j)];
    if (weekday != null) {
      from = addDays(from, weekday - from.weekday);
      end = j + 1;
    }
  }

  if (clock) {
    // Real elapsed time, rounded to the nearest minute.
    final t = now.add(
      Duration(minutes: unit == 'hour' ? count * 60 : count, seconds: 30),
    );
    final start = DateTime(t.year, t.month, t.day, t.hour, t.minute);
    return (date: start, time: hhmm(start), length: end - i);
  }
  final date = switch (unit) {
    'day' => addDays(from, count),
    'week' => addDays(from, count * 7),
    'fortnight' => addDays(from, count * 14),
    'month' => _addMonths(from, count),
    _ => _addMonths(from, count * 12),
  };
  // A task date has a year with four digits.
  return date.year > 9999 ? null : (date: date, time: null, length: end - i);
}

/// The next day [day] of month [month] from [today] on, or null if it does
/// not exist. 29 February can be eight years away.
DateTime? _nextDate(DateTime today, int month, int day) {
  for (var n = 0; n <= 8; n++) {
    final date = _validDate(today.year + n, month, day);
    if (date != null && !date.isBefore(today)) return date;
  }
  return null;
}

/// The day of a month at word [j], as "28", "28th", "twenty eighth" or
/// "twenty eight". [ending] is true for "28th" and "twenty eighth".
({int day, bool ending, bool spoken, int end})? _dayNumber(
  List<String> words,
  int j,
) {
  final ordinal = _ordinal.firstMatch(_wordAt(words, j, j) ?? '');
  if (ordinal != null) {
    return (
      day: int.parse(ordinal[1]!),
      ending: ordinal[2] != null,
      spoken: false,
      end: j + 1,
    );
  }
  final number = _spokenNumber(words, j);
  if (number == null) return null;
  return (
    day: number.value,
    ending: number.ordinal,
    spoken: true,
    end: number.end,
  );
}

/// A date with a day and a month, with or without a year and its weekday.
_Day? _calendarDate(List<String> words, int start, bool lead, DateTime today) {
  final day =
      _numericDate(words, start, lead, today) ??
      _dayFirst(words, start, lead, today) ??
      _monthFirst(words, start, lead, today);
  if (day == null) return null;
  final weekday = _weekdays[_wordAt(words, day.end, day.end)];
  return weekday == day.date.weekday ? (date: day.date, end: day.end + 1) : day;
}

const _measures = {
  'times', 'people', 'euro', 'euros', 'eur', '€', 'leva', 'lv', 'dollars', //
  'pounds', 'percent', '%', 'kg', 'g', 'km', 'cm', 'mm', 'liters', 'litres',
};

bool _isMeasure(String? word) =>
    _units.containsKey(word) ||
    _measures.contains(word) ||
    _amPm.hasMatch(word ?? '');

/// "2027-04-28", "28.04.2027", "28/4/27" or "28.4". The day comes first,
/// unless only the other order gives a date.
_Day? _numericDate(List<String> words, int start, bool lead, DateTime today) {
  final word = _wordAt(words, start, start) ?? '';
  final iso = _yearFirst.firstMatch(word);
  if (iso != null) {
    final date = _validDate(
      int.parse(iso[1]!),
      int.parse(iso[3]!),
      int.parse(iso[4]!),
    );
    return date == null ? null : (date: date, end: start + 1);
  }
  final full = _yearLast.firstMatch(word);
  final m = full ?? _noYear.firstMatch(word);
  if (m == null) return null;
  var day = int.parse(m[1]!);
  var month = int.parse(m[3]!);
  if (month > 12 && m[2] != '.') (day, month) = (month, day);
  if (full != null) {
    final short = full[4]!.length == 2;
    final year = int.parse(full[4]!) + (short ? 2000 : 0);
    if (short && year < today.year) return null;
    final date = _validDate(year, month, day);
    return date == null ? null : (date: date, end: start + 1);
  }
  final next = _wordAt(words, start, start + 1);
  if (_isMeasure(next)) return null;
  // "1/2" is a half, and "5-6" is a range.
  final sure = switch (m[2]) {
    '.' => true,
    '/' => day > 12 && word != '24/7' && _phraseEnds(words, start + 1),
    _ => false,
  };
  if (!lead && !sure) return null;
  return _dated(words, start + 1, month, day, today);
}

/// Day [day] of [month] in the year at word [j], or the next one.
_Day? _dated(List<String> words, int j, int month, int day, DateTime today) {
  final year = _year(words, j, today.year);
  final date = year == null
      ? _nextDate(today, month, day)
      : _validDate(year.year, month, day);
  return date == null ? null : (date: date, end: year?.end ?? j);
}

/// True for "may" and "march", which are also verbs. "May" with a capital is
/// a month.
bool _canBeVerb(String word) => word.startsWith('may') || word == 'march';

/// "on the 5th of may", "5th may", "5 april" or "28-apr-2027". With "may" and
/// "march" it needs a sign of a date, so that "buy 5 may flowers" and "the
/// second may fail" stay in the title.
_Day? _dayFirst(List<String> words, int start, bool lead, DateTime today) {
  String? at(int j) => _wordAt(words, start, j);
  final the = at(start) == 'the';
  var j = the ? start + 1 : start;
  if (at(j) == null) return null;

  final joined = _dayName.firstMatch(at(j)!);
  final joinedMonth = _months[joined?[3]];
  if (joinedMonth != null) {
    final day = int.parse(joined![1]!);
    if (joined[4] == null) return _dated(words, j + 1, joinedMonth, day, today);
    final year = int.parse(joined[4]!);
    final date = _validDate(year < 100 ? 2000 + year : year, joinedMonth, day);
    return date == null ? null : (date: date, end: j + 1);
  }

  final number = _dayNumber(words, j);
  if (number == null) return null;
  // "28. april"
  final base = RegExp(r'^\d{1,2}\.$').hasMatch(words[j]) ? number.end : start;
  String? after(int k) => _wordAt(words, base, k);
  j = number.end;
  if (after(j) == 'day' && after(j + 1) == 'of') j++;
  final of = after(j) == 'of';
  if (of) {
    j++;
    if (const {'this', 'next', 'the'}.contains(after(j)) &&
        after(j + 1) == 'month' &&
        (number.ending || lead)) {
      final months = after(j) == 'next' ? 1 : 0;
      final date = _dayInMonth(today, months, number.day);
      return date == null ? null : (date: date, end: j + 2);
    }
  }
  final word = after(j);
  final month = _months[word];
  if (month == null) return null;
  final day = _dated(words, j + 1, month, number.day, today);
  if (day == null) return null;
  final sure = lead || day.end > j + 1;
  final bool isDate;
  if (number.spoken && !number.ending) {
    isDate = sure || the;
  } else {
    isDate =
        sure ||
        of ||
        !_canBeVerb(words[j]) ||
        (number.ending && !number.spoken) ||
        _phraseEnds(words, j + 1);
  }
  return isDate ? day : null;
}

/// "april 28th", "april the 28th, 2027" or "may twenty eighth".
_Day? _monthFirst(List<String> words, int start, bool lead, DateTime today) {
  String? at(int j) => _wordAt(words, start, j);
  final month = _months[at(start)];
  if (month == null) return null;
  final j = at(start + 1) == 'the' ? start + 2 : start + 1;
  // "april twenty twenty seven" has no day.
  if (at(j) == null || _year(words, j, today.year) != null) return null;
  final number = _dayNumber(words, j);
  if (number == null) return null;
  if (!number.ending && _isMeasure(at(number.end))) return null;
  final day = _dated(words, number.end, month, number.day, today);
  if (day == null) return null;
  final verb = _canBeVerb(words[start]);
  final isDate =
      lead ||
      day.end > number.end ||
      _phraseEnds(words, number.end) ||
      (number.spoken
          ? (number.ending
                ? !verb || number.day > 12
                : !verb && number.day > 12)
          : number.ending || !verb || start == 0);
  return isDate ? day : null;
}

const _places = {'floor', 'street', 'avenue', 'level', 'page', 'row', 'day'};

/// "on the 28th" with no month: the next day with this number.
_Day? _dayOnly(List<String> words, int start, bool lead, DateTime today) {
  final the = _wordAt(words, start, start) == 'the';
  final j = the ? start + 1 : start;
  if (_wordAt(words, start, j) == null) return null;
  final number = _dayNumber(words, j);
  if (number == null || !number.ending || number.day < 1 || number.day > 31) {
    return null;
  }
  final ends = _phraseEnds(words, number.end);
  final next = _wordAt(words, j, number.end);
  // "on the first floor", "be the first"
  final isDate = number.spoken && number.day <= 12
      ? lead && ends
      : lead
      ? ends || (start == 1 && next != 'of' && !_places.contains(next))
      : the && ends && !number.spoken;
  if (!isDate) return null;
  for (var n = 0; ; n++) {
    final date = DateTime(today.year, today.month + n, number.day);
    if (date.day == number.day && !date.isBefore(today)) {
      return (date: date, end: number.end);
    }
  }
}

enum _DayPart { am, pm, night }

const _dayParts = {
  'morning': _DayPart.am,
  'afternoon': _DayPart.pm,
  'evening': _DayPart.pm,
  'night': _DayPart.night,
};

final _clockWord = RegExp(
  r'^([01]?\d|2[0-3])(?:[:.]([0-5]\d))?(?:([ap])\.?m\.?)?[.,]?$',
);
final _amPm = RegExp(r'^([ap])\.?m\.?,?$');
final _twoDigits = RegExp(r'^[0-5]\d$');
final _oClock = RegExp(r"^o['’]?clock$");

/// The hour from 0 to 23 of [hour] in [part] of the day.
int _hour24(int hour, _DayPart? part) => switch (part) {
  _DayPart.am => hour == 12 ? 0 : hour,
  _DayPart.pm => hour < 12 ? hour + 12 : hour,
  _DayPart.night when hour == 12 => 0,
  _DayPart.night when hour >= 5 && hour < 12 => hour + 12,
  _ => hour,
};

/// A day part from word [j] on, for example "in the evening" or "tonight".
/// [today] is true for "tonight" and "this evening".
({_DayPart part, bool today, int end})? _dayPart(List<String> words, int j) {
  String? at(int k) => _wordAt(words, j, k);
  if (at(j) == 'tonight') {
    return (part: _DayPart.night, today: true, end: j + 1);
  }
  if (at(j) == 'at' && at(j + 1) == 'night') {
    return (part: _DayPart.night, today: false, end: j + 2);
  }
  final isThis = at(j) == 'this';
  if (!isThis && !(at(j) == 'in' && at(j + 1) == 'the')) return null;
  final k = isThis ? j + 1 : j + 2;
  final part = _dayParts[at(k)];
  return part == null ? null : (part: part, today: isThis, end: k + 1);
}

/// The minutes from word [j] on, as "30", "thirty" or "forty five".
({int minutes, int end})? _spokenMinutes(List<String> words, int j) {
  String? at(int k) => _wordAt(words, j, k);
  final word = at(j) ?? '';
  if (_twoDigits.hasMatch(word)) return (minutes: int.parse(word), end: j + 1);
  final zero = const {'oh', 'o'}.contains(word) && at(j + 1) != null;
  final number = _spokenNumber(words, zero ? j + 1 : j);
  if (number == null || number.ordinal) return null;
  if (number.value > (zero ? 9 : 59)) return null;
  return (minutes: number.value, end: number.end);
}

/// The "a" or "p" of "am" or "pm" at word [j].
({String half, int end})? _halfOfDay(List<String> words, int j) {
  final word = _wordAt(words, j, j) ?? '';
  final half = _amPm.firstMatch(word)?[1];
  if (half != null) return (half: half, end: j + 1);
  return const {'a', 'p'}.contains(word) && _wordAt(words, j, j + 1) == 'm'
      ? (half: word, end: j + 2)
      : null;
}

const _middays = {'noon', 'midday', 'midnight'};

/// A time phrase. [today] is true for "tonight". [nextDay] is true for an
/// hour after midnight that belongs to the night of the named day.
/// [partStart] and [partEnd] are the words of a day part that comes after the
/// date, as in "at 8 tomorrow evening".
typedef _TimePhrase = ({
  String time,
  bool today,
  bool nextDay,
  int length,
  int? partStart,
  int? partEnd,
});

/// The time phrase that starts at word [i] of [words], or null: "18:00",
/// "8 pm", "at eight in the evening" or "tonight at half past eight". A bare
/// hour needs "at" and a phrase or an end of the text next to it, so that
/// "look at 5 houses" stays a title. [afterDate] is true if a date phrase
/// ends before word [i], and [first] if the title has no word yet.
_TimePhrase? _timePhrase(
  List<String> words,
  int i,
  DateTime now, {
  required bool afterDate,
  required bool first,
}) {
  // A comma can come after the day part, as in "tonight, at 8".
  var start = i;
  String? at(int j) => _wordAt(words, start, j);
  final today = DateTime(now.year, now.month, now.day);
  var j = i;
  _DayPart? part;
  var isToday = false;
  // The part belongs to a named day, as in "tonight" or "friday night".
  var ofDay = false;

  // "tonight at", "in the evening at", or "evening at" after "tomorrow".
  final lead = _dayPart(words, i);
  if (lead != null) {
    part = lead.part;
    isToday = ofDay = lead.today;
    j = lead.end;
  } else if (afterDate && _dayParts[at(i)] != null) {
    part = _dayParts[at(i)];
    ofDay = true;
    j = i + 1;
  }
  start = j;
  // "by 5" can be a number, so "by" and "around" need a clear time.
  final near = at(j) == 'around' || _isDeadline(words, j);
  final hasAt = near || at(j) == 'at' || at(j) == '@';
  if (part != null && !hasAt) return null;
  if (hasAt) j++;

  final twelve =
      (at(j) == '12' || at(j) == 'twelve') && _middays.contains(at(j + 1));
  if (twelve) j++;
  if ((hasAt || afterDate || twelve) && _middays.contains(at(j))) {
    final midnight = at(j) == 'midnight';
    final tail = _dayPart(words, j + 1);
    final end = tail != null && tail.today ? tail.end : j + 1;
    return (
      time: midnight ? '00:00' : '12:00',
      today: isToday || end > j + 1,
      nextDay: midnight,
      length: end - i,
      partStart: null,
      partEnd: null,
    );
  }

  // The minutes that "half past", "quarter to" or "ten past" add.
  int? shift;
  final k = at(j) == 'a' ? j + 1 : j;
  final fraction = at(k) == 'half' || at(k) == 'quarter';
  if (at(k) != null) {
    final spoken = switch (at(k)) {
      'half' => (minutes: 30, end: k + 1),
      'quarter' => (minutes: 15, end: k + 1),
      '5' => (minutes: 5, end: k + 1),
      _ => _spokenMinutes(words, k),
    };
    if (spoken != null) {
      final named = const {'minutes', 'mins', 'min'}.contains(at(spoken.end));
      final end = named ? spoken.end + 1 : spoken.end;
      final direction = at(end);
      if (direction == 'past' ||
          (direction == 'after' && (hasAt || fraction))) {
        shift = spoken.minutes;
      } else if (direction == 'to' && at(k) != 'half' && (hasAt || fraction)) {
        // "at 8 to 10" is a range of hours.
        if (named || spoken.minutes % 5 == 0) shift = -spoken.minutes;
      }
      if (shift != null) j = end + 1;
    }
  }
  if (at(j) == null) return null;

  final clock = _clockWord.firstMatch(at(j)!);
  final spokenHour = clock == null ? _spokenNumber(words, j) : null;
  if (clock == null && (spokenHour == null || spokenHour.ordinal)) return null;
  final hour = spokenHour?.value ?? int.parse(clock![1]!);
  if (hour > 23) return null;
  // "8.30" can be a price or a version.
  final dotted = clock?[2] != null && !at(j)!.contains(':');
  j = spokenHour?.end ?? j + 1;
  if (dotted && !hasAt && clock![3] == null && _halfOfDay(words, j) == null) {
    return null;
  }
  var minute = shift ?? int.parse(clock?[2] ?? '0');
  var clear = shift != null || clock?[2] != null;
  if (!clear && at(j) != null) {
    final spoken = _spokenMinutes(words, j);
    if (spoken != null && !_units.containsKey(at(spoken.end))) {
      final n = spoken.minutes;
      final half = _halfOfDay(words, spoken.end) != null;
      // "at eight two people come"
      final sure =
          spoken.end > j + 1 ||
          _twoDigits.hasMatch(at(j)!) ||
          n > 20 ||
          n % 5 == 0 ||
          (n > 9 && _phraseEnds(words, spoken.end));
      if (half || (hasAt && sure)) {
        minute = n;
        clear = true;
        j = spoken.end;
      }
    }
  }
  if (hasAt && !clear && at(j) == 'hundred') {
    clear = true;
    j = at(j + 1) == 'hours' ? j + 2 : j + 1;
  }
  final split = at(j) == 'o' && at(j + 1) == 'clock';
  if (split || _oClock.hasMatch(at(j) ?? '')) {
    clear = true;
    j += split ? 2 : 1;
  }
  var half = clock?[3];
  if (half == null && at(j) != null) {
    final word = _halfOfDay(words, j);
    half = word?.half;
    j = word?.end ?? j;
  }
  final tail = _dayPart(words, j);
  final inPart = at(j) == 'in' && afterDate;
  if (tail != null && (clear || hasAt || half != null || inPart)) {
    clear = true;
    part = tail.part;
    isToday = isToday || tail.today;
    ofDay = ofDay || tail.today;
    j = tail.end;
  }

  // "at 8 tomorrow evening": the date stays for the caller.
  int? partStart, partEnd;
  final dateLength = j < words.length && (clear || hasAt || half != null)
      ? _datePhrase(words, j, now)?.length ??
            _repeatPhrase(words, j, today)?.length
      : null;
  if (dateLength != null) {
    // "every morning" has the part in its phrase.
    final last = j + dateLength - 1;
    final k = _dayParts[_wordAt(words, last, last)] == null ? last + 1 : last;
    final word = _dayParts[_wordAt(words, j, k)];
    final phrase = word == null
        ? _dayPart(words, k)
        : (part: word, today: false, end: k + 1);
    if (phrase != null) {
      part = phrase.part;
      ofDay = true;
      partStart = k;
      partEnd = phrase.end;
    }
  }

  final night = ofDay && part == _DayPart.night;
  if (half != null) {
    clear = true;
    part = half == 'a' ? _DayPart.am : _DayPart.pm;
  }
  if (!clear && (!hasAt || near && !afterDate && dateLength == null)) {
    return null;
  }
  final beside = _wordAt(words, j - 1, j);
  if (!clear && part == null && beside != null && dateLength == null) {
    final next = beside;
    final phrase =
        next == 'remind' ||
        next.startsWith('#') ||
        _minutesOf(next, 1, 1440) != null;
    if (!phrase) {
      final number = _number.hasMatch(next) || _hours.containsKey(next);
      final range =
          const {'of', 'past'}.contains(next) ||
          (next == 'to' &&
              (_clockWord.hasMatch(_wordAt(words, j, j + 1) ?? '') ||
                  _hours.containsKey(_wordAt(words, j, j + 1))));
      // "at 12 Main Street" is a place.
      final name = words[j] != words[j].toLowerCase() && !(afterDate && first);
      if (!(first || afterDate) || number || range || name) return null;
    }
  }

  final minutes = (_hour24(hour, part) * 60 + minute) % 1440;
  final h = minutes ~/ 60;
  return (
    time: '${twoDigits(h)}:${twoDigits(minutes % 60)}',
    today: isToday,
    nextDay: night && h < 5,
    length: j - i,
    partStart: partStart,
    partEnd: partEnd,
  );
}

const _repeatUnits = {
  'day': RepeatUnit.day,
  'days': RepeatUnit.day,
  'week': RepeatUnit.week,
  'weeks': RepeatUnit.week,
  'month': RepeatUnit.month,
  'months': RepeatUnit.month,
  'year': RepeatUnit.year,
  'years': RepeatUnit.year,
};

/// A repeat phrase. [yearDate] is the next named day of a year rule.
typedef _RepeatPhrase = ({
  RepeatMode mode,
  RepeatUnit unit,
  int every,
  Set<int> weekdays,
  int? monthDay,
  DateTime? yearDate,
  int length,
});

/// Weekdays from word [j] on, with "and" or a comma between them, and the
/// index of the first word after them.
({Set<int> days, int end})? _weekdayList(List<String> words, int j) {
  int? weekday(int k) => _weekdays[_wordAt(words, k, k)];
  final days = <int>{};
  while (weekday(j) != null) {
    days.add(weekday(j)!);
    final comma = words[j].endsWith(',');
    j++;
    if (!comma && _wordAt(words, j - 1, j) == 'and' && weekday(j + 1) != null) {
      j++;
    } else if (!comma) {
      break;
    }
  }
  return days.isEmpty ? null : (days: days, end: j);
}

/// The repeat phrase that starts at word [i] of [words], or null. A day of
/// a year rule is the next one from [shown] on.
_RepeatPhrase? _repeatPhrase(List<String> words, int i, DateTime shown) {
  String? at(int j) => _wordAt(words, i, j);
  bool every(int j) => at(j) == 'every' || at(j) == 'each';
  if (!every(i)) return _dayOfEveryMonth(words, i);
  if (at(i + 1) == null) return null;
  _RepeatPhrase weekly(Set<int> days, int end) => (
    mode: RepeatMode.fixed,
    unit: RepeatUnit.week,
    every: 1,
    weekdays: days,
    monthDay: null,
    yearDate: null,
    length: end - i,
  );

  var j = i + 1;
  if (at(j) == 'weekday') return weekly({1, 2, 3, 4, 5}, j + 1);
  if (at(j) == 'weekend') return weekly({6, 7}, j + 1);
  if (_dayParts[at(j)] != null) {
    return (
      mode: RepeatMode.fixed,
      unit: RepeatUnit.day,
      every: 1,
      weekdays: const {},
      monthDay: null,
      yearDate: null,
      // The time phrase reads the part in "every morning at 8".
      length: at(j + 1) == 'at' ? 1 : 2,
    );
  }
  final named = _weekdayList(words, j);
  if (named != null) return weekly(named.days, named.end);

  final other = at(j) == 'other' || at(j) == 'second';
  final counted = other ? null : _countAt(words, j);
  final count = other ? 2 : counted?.value;
  if (count != null) {
    if (count > 365) return null;
    j = counted?.end ?? j + 1;
  }
  final weekday = other ? _weekdays[at(j)] : null;
  if (weekday != null) {
    return (
      mode: RepeatMode.fixed,
      unit: RepeatUnit.week,
      every: 2,
      weekdays: {weekday},
      monthDay: null,
      yearDate: null,
      length: j + 1 - i,
    );
  }
  final unit = _repeatUnits[at(j)];
  if (unit == null) return null;
  j++;
  if (at(j) == 'after' && at(j + 1) == 'done') {
    return (
      mode: RepeatMode.afterDone,
      unit: unit,
      every: count ?? 1,
      weekdays: const {},
      monthDay: null,
      yearDate: null,
      length: j + 2 - i,
    );
  }

  var weekdays = <int>{};
  int? monthDay;
  DateTime? yearDate;
  switch (unit) {
    case RepeatUnit.week:
      final days = _weekdayList(words, at(j) == 'on' ? j + 1 : j);
      if (days != null) {
        weekdays = days.days;
        j = days.end;
      }
    case RepeatUnit.month:
      if (at(j) == 'on') {
        final k = at(j + 1) == 'the' ? j + 2 : j + 1;
        final day = at(k) == null ? null : _dayNumber(words, k);
        if (day != null &&
            (day.ending || !day.spoken) &&
            day.day >= 1 &&
            day.day <= 31) {
          monthDay = day.day;
          j = day.end;
        }
      }
    case RepeatUnit.year:
      final on = at(j) == 'on';
      final day = _calendarDate(words, on ? j + 1 : j, on, shown);
      if (day != null) {
        yearDate = day.date;
        monthDay = day.date.day;
        j = day.end;
      }
    case RepeatUnit.day:
      break;
  }
  return (
    mode: RepeatMode.fixed,
    unit: unit,
    every: count ?? 1,
    weekdays: weekdays,
    monthDay: monthDay,
    yearDate: yearDate,
    length: j - i,
  );
}

/// "on the 1st of every month"
_RepeatPhrase? _dayOfEveryMonth(List<String> words, int i) {
  String? at(int j) => _wordAt(words, i, j);
  var j = at(i) == 'on' ? i + 1 : i;
  if (at(j) == 'the') j++;
  final day = at(j) == null ? null : _dayNumber(words, j);
  if (day == null || !day.ending || day.day < 1 || day.day > 31) return null;
  j = day.end;
  if (at(j) != 'of' ||
      !const {'every', 'each'}.contains(at(j + 1)) ||
      at(j + 2) != 'month') {
    return null;
  }
  return (
    mode: RepeatMode.fixed,
    unit: RepeatUnit.month,
    every: 1,
    weekdays: const {},
    monthDay: day.day,
    yearDate: null,
    length: j + 3 - i,
  );
}

/// The first day of the rule of [p] from [shown] on.
DateTime _firstRepeatDate(_RepeatPhrase p, DateTime shown) {
  if (p.weekdays.isNotEmpty) {
    var d = shown;
    while (!p.weekdays.contains(d.weekday)) {
      d = addDays(d, 1);
    }
    return d;
  }
  if (p.yearDate != null) return p.yearDate!;
  final monthDay = p.monthDay;
  if (monthDay != null) {
    DateTime inMonth(int n) {
      final last = DateTime(shown.year, shown.month + n + 1, 0).day;
      return DateTime(
        shown.year,
        shown.month + n,
        monthDay > last ? last : monthDay,
      );
    }

    final date = inMonth(0);
    return date.isBefore(shown) ? inMonth(1) : date;
  }
  return shown;
}

/// The default reminder of a task at [date] and [time]: null with no time,
/// 15 minutes if the start is 15 minutes or more after [now], else 0.
int? defaultReminderMin(String? date, String? time, DateTime now) {
  if (date == null || time == null) return null;
  final d = DateTime.parse(date);
  final start = DateTime(
    d.year,
    d.month,
    d.day,
    int.parse(time.substring(0, 2)),
    int.parse(time.substring(3, 5)),
  );
  return start.difference(now) >= const Duration(minutes: 15) ? 15 : 0;
}

/// The reminder text of a task, for example "reminder 15 min before".
String describeReminder(int minutes) =>
    minutes == 0 ? 'reminder at the time' : 'reminder $minutes min before';

const _limits = {'before', 'until', 'till', 'after', 'since'};

/// Reads a date, a time, a duration, a reminder and a list from [text]. The
/// rest is the title. A list tag with no matching list stays in the title.
/// [defaultListId] is the list for a text with no list tag. Null is Inbox.
/// A time with no date goes to [day], null for today, and a past time today
/// goes to tomorrow. If [readDates] is false, the date and time words stay in
/// the title. With no "remind" phrase, the reminder is [defaultReminderMin].
/// A task with no time has no reminder. An "every" phrase gives a repeat, and
/// with no date phrase its first date is the first day of the rule from [day].
QuickAdd parseQuickAdd(
  String text,
  DateTime now,
  List<ListRef> lists, {
  String? defaultListId,
  DateTime? day,
  bool readDates = true,
}) {
  final today = DateTime(now.year, now.month, now.day);
  // "april 28 , 2027" and "april 28,2027"
  final spaced = readDates
      ? text
            .replaceAll(RegExp(r'\s+,(?=\s|$)'), ',')
            .replaceAllMapped(RegExp(r',(20\d\d)\b'), (m) => ', ${m[1]}')
      : text;
  final words = spaced
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  final title = <String>[];
  DateTime? date;
  String? time;
  int? duration;
  int? reminder;
  String? listId;
  _RepeatPhrase? repeatPhrase;
  final shown = day == null ? today : DateTime(day.year, day.month, day.day);

  // The index of the first word after the last date or repeat phrase.
  int? dateEnd;

  // The words of a day part that a time phrase before it already used.
  int? partStart, partEnd;
  var nextDay = false;

  for (var i = 0; i < words.length; i++) {
    final word = words[i];
    final lower = word.toLowerCase();

    if (i == partStart) {
      if (!readDates) title.addAll(words.sublist(i, partEnd));
      i = partEnd! - 1;
      continue;
    }

    // Before the date phrase, because "every monday" has a date word.
    if (readDates && repeatPhrase == null) {
      repeatPhrase = _repeatPhrase(words, i, shown);
      if (repeatPhrase != null) {
        i += repeatPhrase.length - 1;
        dateEnd = i + 1;
        continue;
      }
    }

    // "remind 15m before"
    if (lower == 'remind' &&
        i + 2 < words.length &&
        words[i + 2].toLowerCase() == 'before') {
      final minutes = _minutesOf(words[i + 1].toLowerCase(), 0, 40320);
      if (minutes != null) {
        reminder = minutes;
        i += 2;
        continue;
      }
    }
    if (lower.startsWith('#') && lower.length > 1) {
      final name = lower.substring(1);
      final match = lists.where(
        (l) => l.name.toLowerCase().replaceAll(' ', '') == name,
      );
      if (match.isNotEmpty) {
        listId = match.first.id;
        continue;
      }
    }
    final phrase = _datePhrase(words, i, now);
    if (phrase != null) {
      // A phrase with a time needs a text with no time yet. A phrase that
      // the parser cannot use stays in the title, so "in 5m" is no duration.
      final used = date == null && (phrase.time == null || time == null);
      if (used) {
        date = phrase.date;
        time = phrase.time ?? time;
      }
      // "before friday" has another meaning than "on friday".
      final limit =
          title.isNotEmpty && _limits.contains(title.last.toLowerCase());
      if (!used || !readDates || limit) {
        title.addAll(words.sublist(i, i + phrase.length));
      }
      i += phrase.length - 1;
      dateEnd = i + 1;
      continue;
    }
    final clock = time == null
        ? _timePhrase(
            words,
            i,
            now,
            afterDate: dateEnd == i,
            first: title.isEmpty,
          )
        : null;
    if (clock != null) {
      time = clock.time;
      if (repeatPhrase == null && clock.today) date ??= today;
      nextDay = clock.nextDay;
      partStart = clock.partStart;
      partEnd = clock.partEnd;
      if (!readDates) title.addAll(words.sublist(i, i + clock.length));
      i += clock.length - 1;
      continue;
    }
    final minutes = _minutesOf(lower, 1, 1440);
    if (duration == null && minutes != null) {
      duration = minutes;
      continue;
    }
    title.add(word);
  }

  if (!readDates) {
    date = null;
    time = null;
  }
  if (nextDay && date != null) date = addDays(date, 1);
  RepeatRule? repeat;
  final p = repeatPhrase;
  if (p != null) {
    final named = p.weekdays.isNotEmpty || p.monthDay != null;
    final fixed = p.mode == RepeatMode.fixed;
    // A fixed rule with no named day takes the day of the first date.
    RepeatRule rule(DateTime first) => RepeatRule(
      mode: p.mode,
      unit: p.unit,
      every: p.every,
      weekdays: fixed && p.unit == RepeatUnit.week && p.weekdays.isEmpty
          ? {first.weekday}
          : p.weekdays,
      monthDay:
          p.monthDay ??
          (fixed && (p.unit == RepeatUnit.month || p.unit == RepeatUnit.year)
              ? first.day
              : null),
    );
    if (date == null) {
      date = _firstRepeatDate(p, shown);
      if (date == today && time != null && time.compareTo(hhmm(now)) < 0) {
        date = named ? rule(date).datesAfter(date).first : addDays(today, 1);
      }
    }
    repeat = rule(date);
  }
  if (time != null && date == null) {
    final past = shown == today && time.compareTo(hhmm(now)) < 0;
    date = past ? addDays(today, 1) : shown;
  }
  final dateText = date == null ? null : formatDate(date);
  final inbox = lists.where((l) => l.isInbox);
  final dated = readDates && date != null;
  return QuickAdd(
    // "call mom, tomorrow" and "dinner - friday"
    title: dated
        ? title.join(' ').replaceFirst(RegExp(r'(,|\s-)+$'), '')
        : title.join(' '),
    listId: listId ?? defaultListId ?? (inbox.isEmpty ? null : inbox.first.id),
    date: dateText,
    time: time,
    durationMin: duration,
    reminderMin: time == null
        ? null
        : reminder ?? defaultReminderMin(dateText, time, now),
    repeat: repeat,
    repeatReminderMin: repeat == null || time == null ? null : reminder ?? 15,
  );
}
