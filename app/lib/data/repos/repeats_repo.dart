import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../domain/quick_add.dart' show formatDate;
import '../../domain/repeat.dart';
import '../db/app_database.dart';
import 'tasks_repo.dart';

/// The rule of a repeat row.
RepeatRule repeatRuleOf(RepeatRow r) => RepeatRule(
  mode: RepeatMode.parse(r.mode),
  unit: RepeatUnit.values.byName(r.unit),
  every: r.every,
  weekdays: weekdaysOfBits(r.weekdays ?? 0),
  monthDay: r.monthDay,
  endDate: r.endDate == null ? null : DateTime.parse(r.endDate!),
);

/// Tells which open tasks no longer belong to their repeat, before the server
/// removes them: all tasks of a stopped repeat, and the dates that a newer
/// repeat took over.
class RepeatIndex {
  RepeatIndex(Iterable<RepeatRow> rows)
    : byId = {for (final r in rows) r.id: r} {
    for (final r in rows) {
      final (old, from) = (r.replacesId, r.replacesFrom);
      if (old == null || from == null) continue;
      final earliest = _replacedFrom[old];
      if (earliest == null || from.compareTo(earliest) < 0) {
        _replacedFrom[old] = from;
      }
    }
  }

  final Map<String, RepeatRow> byId;
  final _replacedFrom = <String, String>{};

  /// With [today], a change from a due date also takes the older due dates.
  bool isGone(TaskRow t, {String? today}) {
    final repeat = byId[t.repeatId];
    if (repeat == null || t.doneAt != null) return false;
    if (repeat.deletedAt != null) return true;
    final original = t.repeatDate ?? t.date ?? '';
    final end = repeat.endDate;
    if (end != null && original.compareTo(end) > 0) return true;
    final from = _replacedFrom[repeat.id];
    if (from == null) return false;
    // The server ended the old repeat already, so what is left stays.
    if (end != null && end.compareTo(from) < 0) return false;
    return original.compareTo(from) >= 0 ||
        (today != null && from.compareTo(today) <= 0);
  }
}

/// Inserts the repeat of [d], with [start] or else [TaskDraft.date] as its
/// first date, and returns its id. The caller runs it in the transaction of
/// the first task.
Future<String> insertRepeat(
  AppDatabase db,
  TaskDraft d, {
  required String createdBy,
  String? start,
  String? replacesId,
  String? replacesFrom,
}) async {
  final rule = d.repeat!;
  final id = const Uuid().v4();
  // The server rejects an end before the start. A move past the end of the
  // rule leaves the new repeat with its first date only.
  final first = DateTime.parse(start ?? d.date!);
  final end = rule.endDate == null || !rule.endDate!.isBefore(first)
      ? rule.endDate
      : first;
  await db
      .into(db.repeatsTable)
      .insert(
        RepeatsTableCompanion.insert(
          id: id,
          listId: d.listId,
          mode: rule.mode.value,
          unit: rule.unit.name,
          every: rule.every,
          weekdays: Value(
            rule.weekdays.isEmpty ? null : weekdayBits(rule.weekdays),
          ),
          monthDay: Value(rule.monthDay),
          startDate: formatDate(first),
          endDate: Value(end == null ? null : formatDate(end)),
          title: d.title,
          bodyMd: Value(d.bodyMd),
          time: Value(d.time),
          durationMin: Value(d.durationMin),
          reminderMin: Value(d.repeatReminderMin),
          assigneeId: Value(d.assigneeId),
          turnWithId: Value(d.turnWithId),
          replacesId: Value(replacesId),
          replacesFrom: Value(replacesFrom),
          createdBy: createdBy,
        ),
      );
  return id;
}

class RepeatsRepo {
  RepeatsRepo(this.db, {required this.userId, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AppDatabase db;
  final String? Function() userId;
  final DateTime Function() _now;

  $RepeatsTableTable get _r => db.repeatsTable;

  /// The repeat, or null when it is stopped or not synced.
  Stream<RepeatRow?> watchRepeat(String id) => (db.select(
    _r,
  )..where((r) => r.id.equals(id) & r.deletedAt.isNull())).watchSingleOrNull();

  /// Stops the repeat and the parts before and after it that changes of "this
  /// and later" made. The server removes their open tasks. It accepts no other
  /// change of a repeat, so this writes only deleted_at.
  Future<void> stop(String id) => db.transaction(() async {
    final all = await db.select(_r).get();
    final parts = {id};
    for (var size = 0; size != parts.length;) {
      size = parts.length;
      for (final r in all) {
        final old = r.replacesId;
        if (old == null) continue;
        if (parts.contains(old)) parts.add(r.id);
        if (parts.contains(r.id)) parts.add(old);
      }
    }
    await (db.update(_r)..where((r) => r.id.isIn(parts) & r.deletedAt.isNull()))
        .write(RepeatsTableCompanion(deletedAt: Value(nowIso(_now()))));
  });

  /// Gives [task] the fields and the rule of [d]. A saved rule never
  /// changes, so a new repeat starts on [d]'s date. It names the old one, and
  /// the server ends the old one only if it accepts the new one. With
  /// [start], a task that moved alone keeps its original date, so the later
  /// dates do not follow the move.
  /// Returns the id of the new repeat.
  Future<String> change(TaskRow task, TaskDraft d, {String? start}) =>
      db.transaction(() async {
        final old = task.repeatId;
        final id = await insertRepeat(
          db,
          d,
          createdBy: userId() ?? '',
          start: start,
          replacesId: old,
          replacesFrom: old == null ? null : task.repeatDate,
        );
        await (db.update(
          db.tasksTable,
        )..where((t) => t.id.equals(task.id))).write(
          TasksTableCompanion(
            listId: Value(d.listId),
            title: Value(d.title),
            date: Value(d.date),
            time: Value(d.time),
            durationMin: Value(d.durationMin),
            reminderMin: Value(d.reminderMin),
            assigneeId: Value(d.assigneeId),
            bodyMd: Value(d.bodyMd),
            repeatId: Value(id),
            repeatDate: Value(start ?? d.date),
            updatedAt: Value(nowIso(_now())),
          ),
        );
        return id;
      });
}
