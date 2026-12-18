import '../../data/repos/calendar_repo.dart';
import '../../domain/quick_add.dart' show addDays, daysBetween;

/// The grid math of the calendar views. The views place the kit components
/// with these numbers.

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// The first day of the week that holds [d]. [weekStart] uses the
/// DateTime.weekday numbers (1 is Monday, 7 is Sunday).
DateTime weekStartDay(DateTime d, int weekStart) {
  final day = dayOf(d);
  return DateTime(day.year, day.month, day.day - (day.weekday - weekStart) % 7);
}

class PlacedItem {
  const PlacedItem(this.item, this.column, this.columns);

  final CalendarItem item;
  final int column;
  final int columns;
}

/// Gives each timed item of one day a column. Items that overlap share the
/// width of their group.
List<PlacedItem> layoutDay(List<CalendarItem> timed) {
  final items = [...timed]
    ..sort((a, b) {
      final s = a.start.compareTo(b.start);
      return s != 0 ? s : b.end.compareTo(a.end);
    });
  final out = <PlacedItem>[];
  var group = <(CalendarItem, int)>[];
  var groupEnd = DateTime(0);
  void flush() {
    final columns = group.isEmpty
        ? 1
        : group.map((g) => g.$2).reduce((a, b) => a > b ? a : b) + 1;
    for (final (item, column) in group) {
      out.add(PlacedItem(item, column, columns));
    }
    group = [];
  }

  final columnEnds = <DateTime>[];
  for (final item in items) {
    if (group.isNotEmpty && !item.start.isBefore(groupEnd)) {
      flush();
      columnEnds.clear();
    }
    var column = columnEnds.indexWhere((end) => !item.start.isBefore(end));
    if (column < 0) {
      column = columnEnds.length;
      columnEnds.add(item.end);
    } else {
      columnEnds[column] = item.end;
    }
    group.add((item, column));
    if (item.end.isAfter(groupEnd) || group.length == 1) {
      groupEnd = item.end.isAfter(groupEnd) ? item.end : groupEnd;
    }
  }
  flush();
  return out;
}

class VerticalBox {
  const VerticalBox(this.top, this.height);

  final double top;
  final double height;
}

/// The top and height of a timed item on a day column.
VerticalBox verticalBox(
  DateTime start,
  DateTime end, {
  required double hourHeight,
  int startHour = 0,
}) {
  final day = dayOf(start);
  // The wall clock, so that a day with a clock change still has 24 rows.
  double hours(DateTime t) => dayOf(t) == day ? t.hour + t.minute / 60 : 24.0;
  final top = (hours(start) - startHour) * hourHeight;
  final endHours = hours(end);
  final height = (endHours - hours(start)) * hourHeight;
  return VerticalBox(top, height < hourHeight / 4 ? hourHeight / 4 : height);
}

/// The 1-based columns (first and last) that an all-day item covers in the
/// week from [weekStart], or null when it is outside the week.
({int first, int last})? weekSpan(CalendarItem item, DateTime weekStart) {
  final weekEnd = addDays(weekStart, 7);
  if (!item.end.isAfter(weekStart) || !item.start.isBefore(weekEnd)) {
    return null;
  }
  final start = item.start.isBefore(weekStart) ? weekStart : dayOf(item.start);
  final lastDay = dayOf(item.end.subtract(const Duration(minutes: 1)));
  final end = lastDay.isBefore(weekEnd) ? lastDay : addDays(weekEnd, -1);
  int column(DateTime d) => daysBetween(weekStart, d) + 1;
  return (first: column(start), last: column(end));
}

typedef SpannedItem = ({CalendarItem item, int first, int last});

/// Puts the all-day items of a week of [days] days into rows. Items whose
/// columns do not overlap share a row.
List<List<SpannedItem>> allDayLanes(
  List<CalendarItem> allDay,
  DateTime weekStart,
  int days,
) {
  final lanes = <List<SpannedItem>>[];
  for (final item in allDay) {
    final span = weekSpan(item, weekStart);
    if (span == null || span.first > days) continue;
    final placed = (
      item: item,
      first: span.first,
      last: span.last > days ? days : span.last,
    );
    final lane = lanes.where(
      (l) => l.every((o) => o.last < placed.first || o.first > placed.last),
    );
    if (lane.isEmpty) {
      lanes.add([placed]);
    } else {
      lane.first.add(placed);
    }
  }
  for (final l in lanes) {
    l.sort((a, b) => a.first.compareTo(b.first));
  }
  return lanes;
}

/// The weeks of the month grid. Each row has 7 days, from the week start
/// before the first of the month to the end of the week of the last day.
List<List<DateTime>> monthGrid(int year, int month, int weekStart) {
  final first = weekStartDay(DateTime(year, month), weekStart);
  final last = DateTime(year, month + 1, 0);
  final rows = <List<DateTime>>[];
  for (
    var d = first;
    !d.isAfter(last);
    d = DateTime(d.year, d.month, d.day + 7)
  ) {
    rows.add([
      for (var i = 0; i < 7; i++) DateTime(d.year, d.month, d.day + i),
    ]);
  }
  return rows;
}

class CellContent {
  const CellContent(this.shown, this.more);

  final List<CalendarItem> shown;
  final int more;
}

/// The chips of a month cell, and the count of the rest.
CellContent cellContent(List<CalendarItem> items, {int maxChips = 2}) =>
    items.length <= maxChips
    ? CellContent(items, 0)
    : CellContent(items.sublist(0, maxChips), items.length - maxChips);

/// The items of [day]: all-day items that cover it and timed items that start
/// on it.
List<CalendarItem> itemsOnDay(CalendarRange range, DateTime day) {
  final next = addDays(day, 1);
  return [
    for (final i in range.allDay)
      if (i.start.isBefore(next) && i.end.isAfter(day)) i,
    for (final i in range.timed)
      if (!i.start.isBefore(day) && i.start.isBefore(next)) i,
  ];
}
