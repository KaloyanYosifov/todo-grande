import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../domain/quick_add.dart' show addDays, formatDate;
import '../../domain/repeat.dart';
import '../db/app_database.dart';
import 'repeats_repo.dart';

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
    this.repeat,
    this.turnWithId,
    this.repeatReminderMin,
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

  /// The rule of a new repeat with this task as its first date.
  final RepeatRule? repeat;
  final String? turnWithId;

  /// The reminder of the later tasks of [repeat].
  final int? repeatReminderMin;
}

/// The rows of the Today screen.
class TodayTasks {
  const TodayTasks({
    required this.overdue,
    required this.today,
    required this.done,
    this.upcoming = const [],
    this.noDate = const [],
    this.repeats = const {},
    this.missed = const {},
    this.nextTasks = const {},
  });

  final List<TaskRow> overdue;
  final List<TaskRow> today;
  final List<TaskRow> done;

  /// Open tasks after today, the nearest first.
  final List<TaskRow> upcoming;

  /// Open tasks with no date.
  final List<TaskRow> noDate;

  /// The repeat of each task of a repeat, by task id.
  final Map<String, RepeatRow> repeats;

  /// The number of hidden due dates of a row, by task id.
  final Map<String, int> missed;

  /// The nearest open later task of the repeat of a finished row, by task id.
  final Map<String, TaskRow> nextTasks;

  int get total => overdue.length + today.length + done.length;
}

String nowIso(DateTime now) => now.toUtc().toIso8601String();

/// Splits tasks into overdue, today, done today, upcoming and no date. The
/// open tasks that [RepeatIndex.isGone] names never show. On the [current] day, a repeat
/// shows at most one open row: its latest due date, or else its nearest later
/// date if nothing of it was finished today.
TodayTasks splitToday(
  Iterable<TaskRow> rows,
  DateTime now, {
  Iterable<RepeatRow> repeats = const [],
  bool current = true,
}) {
  final today = formatDate(now);
  final dayStart = DateTime(now.year, now.month, now.day);
  final dayEnd = addDays(dayStart, 1);
  bool doneToday(TaskRow r) {
    final at = DateTime.tryParse(r.doneAt ?? '')?.toLocal();
    return at != null && !at.isBefore(dayStart) && at.isBefore(dayEnd);
  }

  String original(TaskRow r) => r.repeatDate ?? r.date ?? '';
  final index = RepeatIndex(repeats);
  var live = [
    for (final r in rows)
      if (r.deletedAt == null &&
          !index.isGone(r, today: current ? today : null))
        r,
  ];
  final byTask = <String, RepeatRow>{};
  final missed = <String, int>{};
  final nextTasks = <String, TaskRow>{};
  final hidden = <String>{};
  final groups = <String, List<TaskRow>>{};
  for (final r in live) {
    final repeat = index.byId[r.repeatId];
    if (repeat == null) continue;
    byTask[r.id] = repeat;
    groups.putIfAbsent(repeat.id, () => []).add(r);
  }
  if (current) {
    for (final group in groups.values) {
      final fixed = byTask[group.first.id]!.mode == RepeatMode.fixed.value;
      final open = [
        for (final r in group)
          if (r.doneAt == null) r,
      ];
      final due = [
        for (final r in open)
          if (r.date != null && r.date!.compareTo(today) <= 0) r,
      ];
      final later = [
        for (final r in open)
          if (r.date != null && r.date!.compareTo(today) > 0) r,
      ]..sort((a, b) => a.date!.compareTo(b.date!));
      final finished = [
        for (final r in group)
          if (r.doneAt != null) original(r),
      ]..sort();
      final latestDone = finished.lastOrNull;
      var hasDue = due.isNotEmpty;
      if (fixed && hasDue) {
        // A due date before the latest finished one is not missed.
        final missable = [
          for (final r in due)
            if (latestDone == null || original(r).compareTo(latestDone) > 0) r,
        ]..sort((a, b) => original(a).compareTo(original(b)));
        hidden.addAll(due.map((r) => r.id));
        hasDue = missable.isNotEmpty;
        if (hasDue) {
          hidden.remove(missable.last.id);
          missed[missable.last.id] = missable.length - 1;
        }
      }
      final finishedToday = group.where(doneToday).toList();
      final showLater = !hasDue && finishedToday.isEmpty;
      hidden.addAll(later.skip(showLater ? 1 : 0).map((r) => r.id));
      if (later.isNotEmpty) {
        for (final r in finishedToday) {
          nextTasks[r.id] = later.first;
        }
      }
    }
    live = [
      for (final r in live)
        if (!hidden.contains(r.id)) r,
    ];
  }
  return TodayTasks(
    repeats: byTask,
    missed: missed,
    nextTasks: nextTasks,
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
    final current = formatDate(now) == formatDate(_now());
    final query = db.select(_t)
      ..where((t) => t.deletedAt.isNull())
      ..orderBy([
        (t) => OrderingTerm(expression: t.date),
        (t) => OrderingTerm(expression: t.time),
        (t) => OrderingTerm(expression: t.sortKey),
      ]);
    final repeats = db.select(db.repeatsTable);
    // Drift shares one watch for the same SQL text and ignores readsFrom of
    // the second one, so this text differs from the trigger of watchRange.
    return db
        .customSelect("SELECT 'today'", readsFrom: {_t, db.repeatsTable})
        .watch()
        .asyncMap(
          (_) async => splitToday(
            await query.get(),
            now,
            repeats: await repeats.get(),
            current: current,
          ),
        );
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

  Stream<List<AppleTaskEventRow>> watchAppleEvents(String taskId) => (db.select(
    db.appleTaskEventsTable,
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

  /// Creates a task and returns its id. A draft with a repeat also creates
  /// the repeat, in the same upload.
  Future<String> create(TaskDraft d, {String? id}) => db.transaction(() async {
    final newId = id ?? const Uuid().v4();
    final now = nowIso(_now());
    final repeatId = d.repeat == null
        ? null
        : await insertRepeat(db, d, createdBy: userId() ?? '');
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
            repeatId: Value(repeatId),
            repeatDate: Value(repeatId == null ? null : d.date),
          ),
        );
    return newId;
  });

  /// Writes the changed fields of a task.
  Future<void> update(String id, TasksTableCompanion changes) =>
      (db.update(_t)..where((t) => t.id.equals(id))).write(
        changes.copyWith(updatedAt: Value(nowIso(_now()))),
      );

  /// An open task that [RepeatIndex.isGone] names does not show, so an undo
  /// of one makes it a plain task.
  Future<void> setDone(String id, bool done) async {
    final leaves = !done && await _undoHides(id);
    await update(
      id,
      TasksTableCompanion(
        doneAt: Value(done ? nowIso(_now()) : null),
        repeatId: leaves ? const Value(null) : const Value.absent(),
        repeatDate: leaves ? const Value(null) : const Value.absent(),
      ),
    );
  }

  Future<bool> _undoHides(String id) async {
    final row = await (db.select(
      _t,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row?.repeatId == null) return false;
    final index = RepeatIndex(await db.select(db.repeatsTable).get());
    return index.isGone(
      row!.copyWith(doneAt: const Value(null)),
      today: formatDate(_now()),
    );
  }

  Future<void> toggleDone(String id) async {
    final row = await (db.select(
      _t,
    )..where((t) => t.id.equals(id))).getSingle();
    await setDone(id, row.doneAt == null);
  }

  Future<void> delete(String id) =>
      (db.delete(_t)..where((t) => t.id.equals(id))).go();
}
