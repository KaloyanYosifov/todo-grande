import 'package:drift/drift.dart';

import '../../domain/quick_add.dart' show formatDate;
import '../db/app_database.dart';

enum CalendarItemKind { task, event }

/// A task with a date or a Google event, in local time. An all-day item ends
/// at the start of the day after its last day.
class CalendarItem {
  const CalendarItem({
    required this.kind,
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    required this.allDay,
    required this.colorKey,
    this.done = false,
    this.calendarName,
    this.location,
    this.movedAt,
  });

  final CalendarItemKind kind;
  final String id;
  final String title;
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final String colorKey;
  final bool done;
  final String? calendarName;
  final String? location;

  /// When Google last changed the task, for the dashed border.
  final DateTime? movedAt;
}

class CalendarRange {
  const CalendarRange({required this.allDay, required this.timed});

  final List<CalendarItem> allDay;
  final List<CalendarItem> timed;
}

DateTime? _parseDay(String? s) {
  if (s == null || s.isEmpty) return null;
  final d = DateTime.tryParse(s);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

/// A task as a calendar item. A task with no time is all day.
CalendarItem? taskItem(TaskRow t, {DateTime? movedAt}) {
  final day = _parseDay(t.date);
  if (day == null) return null;
  // Only a Google change newer than the last local edit counts as a move.
  final edited = DateTime.tryParse(t.updatedAt ?? '');
  if (movedAt != null && edited != null && !movedAt.isAfter(edited))
    movedAt = null;
  final time = t.time;
  if (time == null || !time.contains(':')) {
    return CalendarItem(
      kind: CalendarItemKind.task,
      id: t.id,
      title: t.title,
      start: day,
      end: day.add(const Duration(days: 1)),
      allDay: true,
      colorKey: 'task',
      done: t.doneAt != null,
      movedAt: movedAt,
    );
  }
  final parts = time.split(':');
  final start = day.add(
    Duration(hours: int.parse(parts[0]), minutes: int.parse(parts[1])),
  );
  return CalendarItem(
    kind: CalendarItemKind.task,
    id: t.id,
    title: t.title,
    start: start,
    end: start.add(Duration(minutes: t.durationMin ?? 30)),
    allDay: false,
    colorKey: 'task',
    done: t.doneAt != null,
    movedAt: movedAt,
  );
}

CalendarItem eventItem(CalendarEventRow e, CalendarRow c) {
  final allDay = e.allDay;
  DateTime read(String s) =>
      allDay ? _parseDay(s)! : DateTime.parse(s).toLocal();
  return CalendarItem(
    kind: CalendarItemKind.event,
    id: e.id,
    title: e.title,
    start: read(e.startAt),
    end: read(e.endAt),
    allDay: allDay,
    colorKey: c.color ?? 'personal',
    calendarName: c.name,
    location: e.location,
  );
}

class CalendarRepo {
  CalendarRepo(this.db);

  final AppDatabase db;

  Stream<List<CalendarRow>> watchCalendars() => (db.select(
    db.calendarsTable,
  )..orderBy([(c) => OrderingTerm(expression: c.name)])).watch();

  Future<void> setShown(String id, bool shown) =>
      (db.update(db.calendarsTable)..where((c) => c.id.equals(id))).write(
        CalendarsTableCompanion(shown: Value(shown)),
      );

  /// The dated tasks and the events of shown calendars from [start] to [end].
  Stream<CalendarRange> watchRange(DateTime start, DateTime end) {
    final t = db.tasksTable;
    final te = db.taskEventsTable;
    final tasks = (db.select(t)
      ..where(
        (r) =>
            r.deletedAt.isNull() &
            r.date.isBiggerOrEqualValue(formatDate(start)) &
            r.date.isSmallerThanValue(formatDate(end)),
      ));
    final moved = db.select(te);
    final e = db.calendarEventsTable;
    final c = db.calendarsTable;
    // A wide text filter. The exact overlap check runs on the parsed times.
    final events =
        (db.select(e).join([innerJoin(c, c.id.equalsExp(e.calendarId))])..where(
          c.shown.equals(true) &
              e.startAt.isSmallerThanValue(
                formatDate(end.add(const Duration(days: 1))),
              ) &
              e.endAt.isBiggerOrEqualValue(
                formatDate(start.subtract(const Duration(days: 1))),
              ),
        ));
    // One watch on the four tables. Each change runs the three queries.
    final trigger = db
        .customSelect('SELECT 1', readsFrom: {t, te, e, c})
        .watch();
    return trigger.asyncMap((_) async {
      final taskRows = await tasks.get();
      final taskEvents = await moved.get();
      final eventRows = await events.get();
      final movedAt = <String, DateTime>{};
      for (final m in taskEvents) {
        final at = DateTime.tryParse(m.updatedAt ?? '');
        if (at != null && (movedAt[m.taskId]?.isBefore(at) ?? true))
          movedAt[m.taskId] = at;
      }
      final items =
          <CalendarItem>[
                for (final r in eventRows)
                  eventItem(r.readTable(e), r.readTable(c)),
                for (final r in taskRows) ?taskItem(r, movedAt: movedAt[r.id]),
              ]
              .where((i) => i.end.isAfter(start) && i.start.isBefore(end))
              .toList()
            ..sort((a, b) => a.start.compareTo(b.start));
      return CalendarRange(
        allDay: [
          for (final i in items)
            if (i.allDay) i,
        ],
        timed: [
          for (final i in items)
            if (!i.allDay) i,
        ],
      );
    });
  }
}
