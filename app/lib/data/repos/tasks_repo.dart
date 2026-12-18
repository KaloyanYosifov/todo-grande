import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../domain/quick_add.dart' show addDays, formatDate;
import '../db/app_database.dart';

/// The fields of a new task.
class TaskDraft {
  const TaskDraft({
    required this.listId,
    required this.title,
    this.date,
    this.time,
    this.durationMin,
    this.reminderMin,
    this.assigneeId,
    this.noteId,
    this.bodyMd,
  });

  final String listId;
  final String title;
  final String? date;
  final String? time;
  final int? durationMin;
  final int? reminderMin;
  final String? assigneeId;
  final String? noteId;
  final String? bodyMd;
}

/// The rows of the Today screen.
class TodayTasks {
  const TodayTasks({
    required this.overdue,
    required this.today,
    required this.done,
    this.upcoming = const [],
    this.noDate = const [],
  });

  final List<TaskRow> overdue;
  final List<TaskRow> today;
  final List<TaskRow> done;

  /// Open tasks after today, the nearest first.
  final List<TaskRow> upcoming;

  /// Open tasks with no date.
  final List<TaskRow> noDate;

  int get total => overdue.length + today.length + done.length;
}

String nowIso(DateTime now) => now.toUtc().toIso8601String();

/// Splits tasks into overdue, today, done today, upcoming and no date.
TodayTasks splitToday(Iterable<TaskRow> rows, DateTime now) {
  final today = formatDate(now);
  final dayStart = DateTime(now.year, now.month, now.day);
  final dayEnd = addDays(dayStart, 1);
  bool doneToday(TaskRow r) {
    final at = DateTime.tryParse(r.doneAt ?? '')?.toLocal();
    return at != null && !at.isBefore(dayStart) && at.isBefore(dayEnd);
  }

  final live = [
    for (final r in rows)
      if (r.deletedAt == null) r,
  ];
  return TodayTasks(
    overdue: [
      for (final r in live)
        if (r.doneAt == null && r.date != null && r.date!.compareTo(today) < 0)
          r,
    ],
    today: [
      for (final r in live)
        if (r.doneAt == null && r.date == today) r,
    ],
    done: [
      for (final r in live)
        if (doneToday(r)) r,
    ],
    upcoming: [
      for (final r in live)
        if (r.doneAt == null && r.date != null && r.date!.compareTo(today) > 0)
          r,
    ],
    noDate: [
      for (final r in live)
        if (r.doneAt == null && r.date == null) r,
    ],
  );
}

class TasksRepo {
  TasksRepo(this.db, {required this.userId, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AppDatabase db;
  final String? Function() userId;
  final DateTime Function() _now;

  $TasksTableTable get _t => db.tasksTable;

  /// The open tasks by day, and the tasks done on [day] (default today). See
  /// [splitToday].
  Stream<TodayTasks> watchToday({DateTime? day}) {
    final now = day ?? _now();
    final query = db.select(_t)
      ..where((t) => t.deletedAt.isNull())
      ..orderBy([
        (t) => OrderingTerm(expression: t.date),
        (t) => OrderingTerm(expression: t.time),
        (t) => OrderingTerm(expression: t.sortKey),
      ]);
    return query.watch().map((rows) => splitToday(rows, now));
  }

  Stream<TaskRow?> watchTask(String id) =>
      (db.select(_t)..where((t) => t.id.equals(id))).watchSingleOrNull();

  Stream<List<TaskRow>> watchByNote(String noteId) => (db.select(
    _t,
  )..where((t) => t.noteId.equals(noteId) & t.deletedAt.isNull())).watch();

  Future<List<TaskRow>> byNote(String noteId) => (db.select(
    _t,
  )..where((t) => t.noteId.equals(noteId) & t.deletedAt.isNull())).get();

  Stream<List<TaskEventRow>> watchEvents(String taskId) => (db.select(
    db.taskEventsTable,
  )..where((e) => e.taskId.equals(taskId))).watch();

  Future<String> _nextSortKey(String listId) async {
    final max = _t.sortKey.max();
    final row =
        await (db.selectOnly(_t)
              ..addColumns([max])
              ..where(_t.listId.equals(listId)))
            .getSingleOrNull();
    final last = int.tryParse(row?.read(max) ?? '') ?? 0;
    return (last + 1024).toString().padLeft(12, '0');
  }

  /// Creates a task and returns its id.
  Future<String> create(TaskDraft d, {String? id}) async {
    final newId = id ?? const Uuid().v4();
    final now = nowIso(_now());
    await db
        .into(_t)
        .insert(
          TasksTableCompanion.insert(
            id: newId,
            listId: d.listId,
            title: d.title,
            date: Value(d.date),
            time: Value(d.time),
            durationMin: Value(d.durationMin),
            reminderMin: Value(d.reminderMin),
            assigneeId: Value(d.assigneeId),
            noteId: Value(d.noteId),
            bodyMd: Value(d.bodyMd),
            createdBy: userId() ?? '',
            sortKey: Value(await _nextSortKey(d.listId)),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    return newId;
  }

  /// Writes the changed fields of a task.
  Future<void> update(String id, TasksTableCompanion changes) =>
      (db.update(_t)..where((t) => t.id.equals(id))).write(
        changes.copyWith(updatedAt: Value(nowIso(_now()))),
      );

  Future<void> setDone(String id, bool done) => update(
    id,
    TasksTableCompanion(doneAt: Value(done ? nowIso(_now()) : null)),
  );

  Future<void> toggleDone(String id) async {
    final row = await (db.select(
      _t,
    )..where((t) => t.id.equals(id))).getSingle();
    await setDone(id, row.doneAt == null);
  }

  Future<void> delete(String id) =>
      (db.delete(_t)..where((t) => t.id.equals(id))).go();
}
