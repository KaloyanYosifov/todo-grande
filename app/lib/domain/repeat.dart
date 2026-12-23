import 'quick_add.dart';

enum RepeatMode {
  fixed('fixed'),
  afterDone('after_done');

  const RepeatMode(this.value);

  /// The value in the `mode` column.
  final String value;

  static RepeatMode parse(String value) =>
      values.firstWhere((m) => m.value == value);
}

/// The name of each unit is its value in the `unit` column.
enum RepeatUnit { day, week, month, year }

const _dayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

const _monthNames = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// The `weekdays` column of [days]: 1 for Monday to 64 for Sunday.
int weekdayBits(Set<int> days) =>
    days.fold(0, (sum, d) => sum | (1 << (d - 1)));

/// The [DateTime] weekdays of the `weekdays` column.
Set<int> weekdaysOfBits(int bits) => {
  for (var d = DateTime.monday; d <= DateTime.sunday; d++)
    if (bits & (1 << (d - 1)) != 0) d,
};

/// Day [day] of the month of [first], or its last day.
DateTime _dayOfMonth(DateTime first, int day) {
  final last = DateTime(first.year, first.month + 1, 0).day;
  return DateTime(first.year, first.month, day > last ? last : day);
}

/// [d] plus the wait. Months and years keep the day, or use the last day of
/// a shorter month.
DateTime addWait(DateTime d, RepeatUnit unit, int every) => switch (unit) {
  RepeatUnit.day => addDays(d, every),
  RepeatUnit.week => addDays(d, 7 * every),
  RepeatUnit.month => _dayOfMonth(DateTime(d.year, d.month + every), d.day),
  RepeatUnit.year => _dayOfMonth(DateTime(d.year, d.month + 12 * every), d.day),
};

/// The person of occurrence [n]. The first task is occurrence 0.
String? repeatAssignee(int n, String? assigneeId, String? turnWithId) =>
    turnWithId != null && n.isOdd ? turnWithId : assigneeId;

String _ordinal(int n) {
  if (n % 100 >= 11 && n % 100 <= 13) return '${n}th';
  return switch (n % 10) {
    1 => '${n}st',
    2 => '${n}nd',
    3 => '${n}rd',
    _ => '${n}th',
  };
}

String _join(List<String> words) => words.length <= 1
    ? words.join()
    : '${words.sublist(0, words.length - 1).join(', ')} and ${words.last}';

/// A repeat rule. Dates are local days at midnight.
class RepeatRule {
  const RepeatRule({
    required this.mode,
    required this.unit,
    this.every = 1,
    this.weekdays = const {},
    this.monthDay,
    this.endDate,
  });

  final RepeatMode mode;
  final RepeatUnit unit;
  final int every;

  /// [DateTime] weekdays, for fixed weeks.
  final Set<int> weekdays;

  /// The day of the month, for fixed months and years.
  final int? monthDay;
  final DateTime? endDate;

  /// The dates of a fixed rule after [start], up to [endDate].
  Iterable<DateTime> datesAfter(DateTime start) sync* {
    start = DateTime(start.year, start.month, start.day);
    if (every < 1) return;
    final dates = switch (unit) {
      RepeatUnit.day => _days(start),
      RepeatUnit.week => _weeks(start),
      RepeatUnit.month || RepeatUnit.year => _months(start),
    };
    for (final d in dates) {
      if (!d.isAfter(start)) continue;
      if (endDate != null && d.isAfter(endDate!)) return;
      yield d;
    }
  }

  Iterable<DateTime> _days(DateTime start) sync* {
    for (var k = 1; ; k++) {
      yield addDays(start, k * every);
    }
  }

  Iterable<DateTime> _weeks(DateTime start) sync* {
    if (weekdays.isEmpty) return;
    final monday = addDays(start, -(start.weekday - DateTime.monday));
    for (var w = 0; ; w += every) {
      for (var d = DateTime.monday; d <= DateTime.sunday; d++) {
        if (weekdays.contains(d)) yield addDays(monday, w * 7 + d - 1);
      }
    }
  }

  Iterable<DateTime> _months(DateTime start) sync* {
    final step = unit == RepeatUnit.year ? every * 12 : every;
    for (var k = 0; ; k += step) {
      yield _dayOfMonth(
        DateTime(start.year, start.month + k),
        monthDay ?? start.day,
      );
    }
  }

  /// The rule in words, for example "every Monday and Thursday". A year rule
  /// takes its month from [start].
  String words(DateTime start) {
    if (mode == RepeatMode.afterDone) {
      return '$every ${unit.name}${every == 1 ? '' : 's'} after done';
    }
    final unitName = every == 1 ? unit.name : '$every ${unit.name}s';
    final days = _join([
      for (var d = DateTime.monday; d <= DateTime.sunday; d++)
        if (weekdays.contains(d)) _dayNames[d - 1],
    ]);
    return switch (unit) {
      RepeatUnit.day => 'every $unitName',
      RepeatUnit.week when weekdays.isEmpty => 'every $unitName',
      RepeatUnit.week
          when every == 1 &&
              weekdays.length == 5 &&
              !weekdays.contains(DateTime.saturday) &&
              !weekdays.contains(DateTime.sunday) =>
        'every weekday',
      RepeatUnit.week when every == 1 => 'every $days',
      RepeatUnit.week => 'every $unitName on $days',
      RepeatUnit.month =>
        'every $unitName on the ${_ordinal(monthDay ?? start.day)}',
      RepeatUnit.year =>
        'every $unitName on ${monthDay ?? start.day} '
            '${_monthNames[start.month - 1]}',
    };
  }

  /// The rule after a move of the first date from [from] to [to]. Only a
  /// rule with one weekday or a day of the month follows the move.
  RepeatRule shifted(DateTime from, DateTime to) {
    if (mode != RepeatMode.fixed) return this;
    if (unit == RepeatUnit.week &&
        weekdays.length == 1 &&
        weekdays.first == from.weekday) {
      return _copy(weekdays: {to.weekday});
    }
    if ((unit == RepeatUnit.month || unit == RepeatUnit.year) &&
        monthDay == from.day) {
      return _copy(monthDay: to.day);
    }
    return this;
  }

  RepeatRule _copy({Set<int>? weekdays, int? monthDay}) => RepeatRule(
    mode: mode,
    unit: unit,
    every: every,
    weekdays: weekdays ?? this.weekdays,
    monthDay: monthDay ?? this.monthDay,
    endDate: endDate,
  );

  @override
  bool operator ==(Object other) =>
      other is RepeatRule &&
      other.mode == mode &&
      other.unit == unit &&
      other.every == every &&
      weekdayBits(other.weekdays) == weekdayBits(weekdays) &&
      other.monthDay == monthDay &&
      other.endDate == endDate;

  @override
  int get hashCode =>
      Object.hash(mode, unit, every, weekdayBits(weekdays), monthDay, endDate);
}
