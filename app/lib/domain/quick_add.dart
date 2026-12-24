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
  'wed': 3,
  'thu': 4,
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

final _iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
final _dayMonth = RegExp(r'^(\d{1,2})\.(\d{1,2})\.?$');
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

final _number = RegExp(r'^\d{1,4}$');
final _numberUnit = RegExp(r'^(\d{1,4})([a-z]+)$');
final _ordinal = RegExp(r'^(\d{1,2})(st|nd|rd|th)?$');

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

/// The date, the time or null, and the number of words of a date phrase.
typedef _DatePhrase = ({DateTime date, String? time, int length});

/// The date phrase that starts at word [i] of [words], or null.
_DatePhrase? _datePhrase(List<String> words, int i, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  String? at(int j) => j < words.length ? words[j].toLowerCase() : null;
  final first = at(i)!;

  if (first == 'in') return _inPhrase(words, i, now);
  if (first == 'today') return (date: today, time: null, length: 1);
  if (first == 'tomorrow') {
    return (date: addDays(today, 1), time: null, length: 1);
  }
  if (first == 'next') {
    final next = at(i + 1);
    if (next == 'week') return (date: addDays(today, 7), time: null, length: 2);
    if (next == 'month') {
      return (date: _addMonths(today, 1), time: null, length: 2);
    }
    final weekday = _weekdays[next];
    if (weekday == null) return null;
    final days = (weekday - today.weekday) % 7;
    return (date: addDays(today, days == 0 ? 7 : days), time: null, length: 2);
  }

  final on = first == 'on';
  final start = on ? i + 1 : i;
  final word = at(start);
  if (word == null) return null;
  final weekday = _weekdays[word];
  if (weekday != null) {
    final date = addDays(today, (weekday - today.weekday) % 7);
    return (date: date, time: null, length: start - i + 1);
  }
  final iso = _iso.firstMatch(word);
  if (iso != null) {
    final date = _validDate(
      int.parse(iso[1]!),
      int.parse(iso[2]!),
      int.parse(iso[3]!),
    );
    if (date == null) return null;
    return (date: date, time: null, length: start - i + 1);
  }
  final dm = _dayMonth.firstMatch(word);
  if (dm != null) {
    final date = _nextDate(today, int.parse(dm[2]!), int.parse(dm[1]!));
    if (date == null) return null;
    return (date: date, time: null, length: start - i + 1);
  }
  return _dayOfMonth(words, i, start, on, today);
}

/// "in" with a number and a unit, for example "in 5 minutes" or "in 2 weeks".
_DatePhrase? _inPhrase(List<String> words, int i, DateTime now) {
  String? at(int j) => j < words.length ? words[j].toLowerCase() : null;
  int? count;
  String? unit;
  var length = 0;
  final joined = _numberUnit.firstMatch(at(i + 1) ?? '');
  if (at(i + 1) == 'half' && at(i + 2) == 'an' && at(i + 3) == 'hour') {
    count = 30;
    unit = 'minute';
    length = 4;
  } else if (joined != null) {
    count = _count(joined[1]!);
    unit = _units[joined[2]!];
    length = 2;
  } else if (at(i + 1) != null && at(i + 2) != null) {
    count = _count(at(i + 1)!);
    unit = _units[at(i + 2)!];
    length = 3;
  }
  if (count == null || unit == null) return null;

  final today = DateTime(now.year, now.month, now.day);
  switch (unit) {
    case 'minute':
    case 'hour':
      // Real elapsed time, rounded to the nearest minute.
      final t = now.add(
        Duration(minutes: unit == 'hour' ? count * 60 : count, seconds: 30),
      );
      final start = DateTime(t.year, t.month, t.day, t.hour, t.minute);
      return (date: start, time: hhmm(start), length: length);
    case 'day':
      return (date: addDays(today, count), time: null, length: length);
    case 'week':
      return (date: addDays(today, count * 7), time: null, length: length);
    case 'month':
      return (date: _addMonths(today, count), time: null, length: length);
    default:
      final date = _addMonths(today, count * 12);
      // A task date has a year with four digits.
      return date.year > 9999 ? null : (date: date, time: null, length: length);
  }
}

/// Day [day] of month [month] on or after [today], or null if it does not
/// exist.
DateTime? _nextDate(DateTime today, int month, int day) {
  final date = _validDate(today.year, month, day);
  if (date == null || !date.isBefore(today)) return date;
  return _validDate(today.year + 1, month, day);
}

/// "on the 5th of may", "5th may" or "on 11 dec". It needs "on" or an
/// ordinal ending, so that "buy 5 may flowers" stays a title.
_DatePhrase? _dayOfMonth(
  List<String> words,
  int i,
  int start,
  bool on,
  DateTime today,
) {
  String? at(int j) => j < words.length ? words[j].toLowerCase() : null;
  var j = start;
  if (at(j) == 'the') j++;
  final ordinal = _ordinal.firstMatch(at(j) ?? '');
  if (ordinal == null || (!on && ordinal[2] == null)) return null;
  j++;
  if (at(j) == 'of') j++;
  final month = _months[at(j)];
  if (month == null) return null;
  final date = _nextDate(today, month, int.parse(ordinal[1]!));
  if (date == null) return null;
  return (date: date, time: null, length: j - i + 1);
}

const _tens = {
  'five': 5,
  'ten': 10,
  'fifteen': 15,
  'twenty': 20,
  'thirty': 30,
  'forty': 40,
  'fifty': 50,
};

enum _DayPart { am, pm, night }

const _dayParts = {
  'morning': _DayPart.am,
  'afternoon': _DayPart.pm,
  'evening': _DayPart.pm,
  'night': _DayPart.night,
};

final _clockWord = RegExp(
  r'^([01]?\d|2[0-3])(?::([0-5]\d))?(?:([ap])\.?m\.?)?[.,]?$',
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
  String? at(int k) => k < words.length ? words[k].toLowerCase() : null;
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
  String? at(int k) => k < words.length ? words[k].toLowerCase() : null;
  final word = at(j) ?? '';
  if (_twoDigits.hasMatch(word)) return (minutes: int.parse(word), end: j + 1);
  final tens = _tens[word];
  if (tens == null) return null;
  return tens >= 20 && at(j + 1) == 'five'
      ? (minutes: tens + 5, end: j + 2)
      : (minutes: tens, end: j + 1);
}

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
  String? at(int j) => j < words.length ? words[j].toLowerCase() : null;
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
  final hasAt = at(j) == 'at';
  if (part != null && !hasAt) return null;
  if (hasAt) j++;

  if (hasAt && (at(j) == 'noon' || at(j) == 'midnight')) {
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
  if (hasAt) {
    final k = at(j) == 'a' ? j + 1 : j;
    final spoken = switch (at(k)) {
      'half' => (minutes: 30, end: k + 1),
      'quarter' => (minutes: 15, end: k + 1),
      '5' => (minutes: 5, end: k + 1),
      _ => _spokenMinutes(words, k),
    };
    final direction = spoken == null ? null : at(spoken.end);
    if (direction == 'past') {
      shift = spoken!.minutes;
    } else if (direction == 'to' && at(k) != 'half') {
      // "at 8 to 10" is a range of hours.
      if (spoken!.minutes % 5 == 0) shift = -spoken.minutes;
    }
    if (shift != null) j = spoken!.end + 1;
  }

  final clock = _clockWord.firstMatch(at(j) ?? '');
  final hour = clock == null ? _hours[at(j)] : int.parse(clock[1]!);
  if (hour == null) return null;
  j++;
  var minute = shift ?? int.parse(clock?[2] ?? '0');
  var clear = shift != null || clock?[2] != null;
  if (hasAt && !clear) {
    final spoken = _spokenMinutes(words, j);
    if (spoken != null && !_units.containsKey(at(spoken.end))) {
      minute = spoken.minutes;
      clear = true;
      j = spoken.end;
    }
  }
  if (_oClock.hasMatch(at(j) ?? '')) {
    clear = clear || hasAt;
    j++;
  }
  var half = clock?[3];
  if (half == null) {
    half = _amPm.firstMatch(at(j) ?? '')?[1];
    if (half != null) j++;
  }
  final tail = _dayPart(words, j);
  if (tail != null && (clear || hasAt || half != null)) {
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
    final k = j + dateLength;
    final word = _dayParts[at(k)];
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
  if (!clear && !hasAt) return null;
  if (!clear && part == null && at(j) != null && dateLength == null) {
    final next = at(j)!;
    final phrase =
        next == 'remind' ||
        next.startsWith('#') ||
        _minutesOf(next, 1, 1440) != null;
    if (!phrase) {
      final number = _number.hasMatch(next) || _hours.containsKey(next);
      final range =
          const {'of', 'past'}.contains(next) ||
          (next == 'to' &&
              (_clockWord.hasMatch(at(j + 1) ?? '') ||
                  _hours.containsKey(at(j + 1))));
      // "at 12 Main Street" is a place.
      final name = words[j] != next && !(afterDate && first);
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
  String? at(int k) => k < words.length ? words[k].toLowerCase() : null;
  int? weekday(String? word) => word == null
      ? null
      : _weekdays[word.endsWith(',')
            ? word.substring(0, word.length - 1)
            : word];
  final days = <int>{};
  while (weekday(at(j)) != null) {
    days.add(weekday(at(j))!);
    final comma = at(j)!.endsWith(',');
    j++;
    if (!comma && at(j) == 'and' && weekday(at(j + 1)) != null) {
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
  String? at(int j) => j < words.length ? words[j].toLowerCase() : null;
  if (at(i) != 'every' || at(i + 1) == null) return null;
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
  final named = _weekdayList(words, j);
  if (named != null) return weekly(named.days, named.end);

  final count = _count(at(j)!);
  if (count != null) {
    if (count > 365) return null;
    j++;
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
        final ordinal = _ordinal.firstMatch(at(k) ?? '');
        final day = ordinal == null ? 0 : int.parse(ordinal[1]!);
        if (day >= 1 && day <= 31) {
          monthDay = day;
          j = k + 1;
        }
      }
    case RepeatUnit.year:
      final on = at(j) == 'on';
      final phrase = _dayOfMonth(words, j, on ? j + 1 : j, on, shown);
      if (phrase != null) {
        yearDate = phrase.date;
        monthDay = phrase.date.day;
        j += phrase.length;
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
  final words = text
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
      if (!used || !readDates) {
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
  return QuickAdd(
    title: title.join(' '),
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
