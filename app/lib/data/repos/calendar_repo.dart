import 'package:drift/drift.dart';

import '../../domain/quick_add.dart' show addDays, formatDate;
import '../db/app_database.dart';
import 'repeats_repo.dart';

enum CalendarItemKind { task, event }

/// The name of a calendar provider. A row from an older server has no value.
String providerName(String? provider) =>
    provider == 'apple' ? 'Apple' : 'Google';

/// The last change of a task from a calendar.
typedef TaskMove = ({DateTime at, String source});

/// A task with a date or a calendar event, in local time. An all-day item ends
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
    this.source,
    this.movedAt,
    this.movedIn,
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

  /// The provider name of an event.
  final String? source;

  /// When a calendar last changed the task, for the dashed border.
  final DateTime? movedAt;

  /// The provider name of that calendar.
  final String? movedIn;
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
CalendarItem? taskItem(TaskRow t, {TaskMove? move}) {
  final day = _parseDay(t.date);
  if (day == null) return null;
  // Only a calendar change newer than the last local edit counts as a move.
  final edited = DateTime.tryParse(t.updatedAt ?? '');
  if (move != null && edited != null && !move.at.isAfter(edited)) {
    move = null;
  }
  final time = t.time;
  if (time == null || !time.contains(':')) {
    return CalendarItem(
      kind: CalendarItemKind.task,
      id: t.id,
      title: t.title,
      start: day,
      end: addDays(day, 1),
      allDay: true,
      colorKey: 'task',
      done: t.doneAt != null,
      movedAt: move?.at,
      movedIn: move?.source,
    );
  }
  final parts = time.split(':');
  final start = DateTime(
    day.year,
    day.month,
    day.day,
    int.parse(parts[0]),
    int.parse(parts[1]),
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
    movedAt: move?.at,
    movedIn: move?.source,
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
    source: providerName(c.provider),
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
  /// The open tasks that [RepeatIndex.isGone] names do not show.
  Stream<CalendarRange> watchRange(DateTime start, DateTime end) {
    final t = db.tasksTable;
    final te = db.taskEventsTable;
    final ate = db.appleTaskEventsTable;
    final rp = db.repeatsTable;
    final repeats = db.select(rp);
    final tasks = (db.select(t)
      ..where(
        (r) =>
            r.deletedAt.isNull() &
            r.date.isBiggerOrEqualValue(formatDate(start)) &
            r.date.isSmallerThanValue(formatDate(end)),
      ));
    final moved = db.select(te);
    final appleMoved = db.select(ate);
    final e = db.calendarEventsTable;
    final c = db.calendarsTable;
    // A wide text filter. The exact overlap check runs on the parsed times.
    final events =
        (db.select(e).join([innerJoin(c, c.id.equalsExp(e.calendarId))])..where(
          c.shown.equals(true) &
              e.startAt.isSmallerThanValue(formatDate(addDays(end, 1))) &
              e.endAt.isBiggerOrEqualValue(formatDate(addDays(start, -1))),
        ));
    // One watch on the six tables. Each change runs the five queries.
    final trigger = db
        .customSelect('SELECT 1', readsFrom: {t, te, ate, e, c, rp})
        .watch();
    return trigger.asyncMap((_) async {
      final index = RepeatIndex(await repeats.get());
      final taskRows = [
        for (final r in await tasks.get())
          if (!index.isGone(r)) r,
      ];
      final taskEvents = await moved.get();
      final appleTaskEvents = await appleMoved.get();
      final eventRows = await events.get();
      final moves = <String, TaskMove>{};
      void addMove(String taskId, String? updatedAt, String source) {
        final at = DateTime.tryParse(updatedAt ?? '');
        if (at != null && (moves[taskId]?.at.isBefore(at) ?? true)) {
          moves[taskId] = (at: at, source: source);
        }
      }

      for (final m in taskEvents) {
        addMove(m.taskId, m.updatedAt, 'Google');
      }
      for (final m in appleTaskEvents) {
        addMove(m.taskId, m.updatedAt, 'Apple');
      }
      final items =
          <CalendarItem>[
                for (final r in eventRows)
                  eventItem(r.readTable(e), r.readTable(c)),
                for (final r in taskRows) ?taskItem(r, move: moves[r.id]),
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
