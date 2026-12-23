import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart';
import 'package:todo_grande/data/db/app_database.dart';
import 'package:todo_grande/data/repos/repeats_repo.dart';
import 'package:todo_grande/data/repos/tasks_repo.dart';
import 'package:todo_grande/domain/repeat.dart';

import 'test_db.dart';

void main() {
  late PowerSyncDatabase ps;
  late AppDatabase db;
  late TasksRepo tasks;
  late RepeatsRepo repeats;
  final now = DateTime(2026, 12, 6, 10);

  const weekly = RepeatRule(
    mode: RepeatMode.fixed,
    unit: RepeatUnit.week,
    weekdays: {DateTime.tuesday},
  );
  const draft = TaskDraft(
    listId: 'us',
    title: 'Take out the bins',
    date: '2026-12-08',
    time: '20:00',
    durationMin: 15,
    reminderMin: 0,
    assigneeId: 'u1',
    bodyMd: 'Both bins',
    repeat: weekly,
    turnWithId: 'u2',
    repeatReminderMin: 15,
  );

  setUp(() async {
    final (p, d) = await openTestDb();
    ps = p;
    db = d;
    tasks = TasksRepo(db, userId: () => 'u1', now: () => now);
    repeats = RepeatsRepo(db, userId: () => 'u1', now: () => now);
  });

  Future<void> clearQueue() async {
    for (
      var tx = await ps.getNextCrudTransaction();
      tx != null;
      tx = await ps.getNextCrudTransaction()
    ) {
      await tx.complete();
    }
  }

  test('create writes the repeat and its first task in one upload', () async {
    final id = await tasks.create(draft);

    final repeat = await ps.get('SELECT * FROM repeats');
    expect(repeat['list_id'], 'us');
    expect(repeat['mode'], 'fixed');
    expect(repeat['unit'], 'week');
    expect(repeat['every'], 1);
    expect(repeat['weekdays'], 2);
    expect(repeat['month_day'], isNull);
    expect(repeat['start_date'], '2026-12-08');
    expect(repeat['end_date'], isNull);
    expect(repeat['title'], 'Take out the bins');
    expect(repeat['body_md'], 'Both bins');
    expect(repeat['time'], '20:00');
    expect(repeat['duration_min'], 15);
    expect(repeat['reminder_min'], 15);
    expect(repeat['assignee_id'], 'u1');
    expect(repeat['turn_with_id'], 'u2');
    expect(repeat['created_by'], 'u1');

    final task = await ps.get('SELECT * FROM tasks WHERE id = ?', [id]);
    expect(task['repeat_id'], repeat['id']);
    expect(task['repeat_date'], '2026-12-08');
    expect(task['reminder_min'], 0);

    final tx = await ps.getNextCrudTransaction();
    expect(
      [for (final e in tx!.crud) '${e.op.json} ${e.table}'],
      ['PUT repeats', 'PUT tasks'],
    );
  });

  test('stop writes only deleted_at', () async {
    await tasks.create(draft);
    final repeatId = (await ps.get('SELECT id FROM repeats'))['id'] as String;
    await clearQueue();

    await repeats.stop(repeatId);

    final tx = await ps.getNextCrudTransaction();
    expect(tx!.crud, hasLength(1));
    expect(tx.crud.single.op, UpdateType.patch);
    expect(tx.crud.single.opData!.keys, ['deleted_at']);
  });

  test(
    'change on a repeat task starts a repeat that replaces the old one',
    () async {
      final id = await tasks.create(draft);
      final oldId = (await ps.get('SELECT id FROM repeats'))['id'] as String;
      await clearQueue();
      final row = await (db.select(
        db.tasksTable,
      )..where((t) => t.id.equals(id))).getSingle();

      final newId = await repeats.change(
        row,
        const TaskDraft(
          listId: 'us',
          title: 'Bins and paper',
          date: '2026-12-09',
          time: '19:00',
          repeat: RepeatRule(
            mode: RepeatMode.fixed,
            unit: RepeatUnit.week,
            weekdays: {DateTime.wednesday},
          ),
        ),
      );

      expect(newId, isNot(oldId));
      final task = await ps.get('SELECT * FROM tasks WHERE id = ?', [id]);
      expect(task['title'], 'Bins and paper');
      expect(task['date'], '2026-12-09');
      expect(task['time'], '19:00');
      expect(task['repeat_id'], newId);
      expect(task['repeat_date'], '2026-12-09');
      final added = await ps.get('SELECT * FROM repeats WHERE id = ?', [newId]);
      expect(added['weekdays'], 4);
      expect(added['start_date'], '2026-12-09');
      expect(added['title'], 'Bins and paper');
      expect(added['replaces_id'], oldId);
      expect(added['replaces_from'], '2026-12-08');

      final tx = await ps.getNextCrudTransaction();
      expect(
        [for (final e in tx!.crud) '${e.op.json} ${e.table} ${e.id}'],
        ['PUT repeats $newId', 'PATCH tasks $id'],
      );
      await tx.complete();
      expect(await ps.getNextCrudTransaction(), isNull);
    },
  );

  test('change on a task with no repeat starts one', () async {
    final id = await tasks.create(
      const TaskDraft(listId: 'us', title: 'Bins', date: '2026-12-08'),
    );
    await clearQueue();
    final row = await (db.select(
      db.tasksTable,
    )..where((t) => t.id.equals(id))).getSingle();

    final newId = await repeats.change(row, draft);

    final task = await ps.get('SELECT * FROM tasks WHERE id = ?', [id]);
    expect(task['repeat_id'], newId);
    expect(task['repeat_date'], '2026-12-08');
    final tx = await ps.getNextCrudTransaction();
    expect(
      [for (final e in tx!.crud) '${e.op.json} ${e.table}'],
      ['PUT repeats', 'PATCH tasks'],
    );
  });

  test('change past the end date ends the new repeat on its start', () async {
    final id = await tasks.create(
      TaskDraft(
        listId: 'us',
        title: 'Bins',
        date: '2026-12-08',
        repeat: RepeatRule(
          mode: RepeatMode.fixed,
          unit: RepeatUnit.week,
          weekdays: {DateTime.tuesday},
          endDate: DateTime(2026, 12, 8),
        ),
      ),
    );
    final row = await (db.select(
      db.tasksTable,
    )..where((t) => t.id.equals(id))).getSingle();

    final newId = await repeats.change(
      row,
      TaskDraft(
        listId: 'us',
        title: 'Bins',
        date: '2026-12-09',
        repeat: RepeatRule(
          mode: RepeatMode.fixed,
          unit: RepeatUnit.week,
          weekdays: {DateTime.wednesday},
          endDate: DateTime(2026, 12, 8),
        ),
      ),
    );

    final added = await ps.get('SELECT * FROM repeats WHERE id = ?', [newId]);
    expect(added['start_date'], '2026-12-09');
    expect(added['end_date'], '2026-12-09');
  });

  Future<TaskRow> rowOf(String id) =>
      (db.select(db.tasksTable)..where((t) => t.id.equals(id))).getSingle();

  test('change with a start keeps the original date of a moved task', () async {
    final id = await tasks.create(draft);
    await tasks.update(
      id,
      const TasksTableCompanion(date: Value('2026-12-10')),
    );
    final newId = await repeats.change(
      await rowOf(id),
      const TaskDraft(
        listId: 'us',
        title: 'Bins',
        date: '2026-12-10',
        repeat: weekly,
      ),
      start: '2026-12-08',
    );
    final task = await rowOf(id);
    expect((task.date, task.repeatDate), ('2026-12-10', '2026-12-08'));
    final added = await ps.get('SELECT * FROM repeats WHERE id = ?', [newId]);
    expect(added['start_date'], '2026-12-08');
  });

  test('stop also stops the parts before and after', () async {
    final id = await tasks.create(draft);
    final other = await tasks.create(draft);
    final first = (await rowOf(id)).repeatId!;
    final second = await repeats.change(await rowOf(id), draft);
    final third = await repeats.change(await rowOf(id), draft);
    await repeats.stop(second);
    final stopped = await ps.getAll(
      'SELECT id FROM repeats WHERE deleted_at IS NOT NULL',
    );
    expect(stopped.map((r) => r['id']).toSet(), {first, second, third});
    expect((await rowOf(other)).repeatId, isNot(anyOf(first, second, third)));
  });

  test('undo of a task that a newer repeat hides keeps the task', () async {
    final past = await tasks.create(draft);
    final repeatId = (await rowOf(past)).repeatId!;
    await tasks.setDone(past, true);
    await ps.execute(
      'INSERT INTO repeats (id, list_id, mode, unit, every, weekdays, start_date, title, created_by, replaces_id, replaces_from) '
      "VALUES ('new', 'us', 'fixed', 'week', 1, 2, '2026-12-01', 'Bins', 'u1', ?, '2026-12-01')",
      [repeatId],
    );
    await tasks.setDone(past, false);
    expect((await rowOf(past)).repeatId, isNull);
    expect((await tasks.watchToday().first).upcoming.single.id, past);
  });

  test('undo of a finished task of a stopped repeat keeps the task', () async {
    final id = await tasks.create(draft);
    final repeatId = (await ps.get('SELECT id FROM repeats'))['id'] as String;
    await tasks.setDone(id, true);
    await tasks.setDone(id, false);
    Future<Map<String, Object?>> row() =>
        ps.get('SELECT * FROM tasks WHERE id = ?', [id]);
    expect((await row())['repeat_id'], repeatId);

    await tasks.setDone(id, true);
    await repeats.stop(repeatId);
    await tasks.setDone(id, false);
    expect((await row())['repeat_id'], isNull);
    expect((await row())['repeat_date'], isNull);
    expect((await tasks.watchToday().first).upcoming.single.id, id);
  });

  test('watchRepeat gives the row, and null for a stopped repeat', () async {
    await tasks.create(draft);
    final repeatId = (await ps.get('SELECT id FROM repeats'))['id'] as String;
    expect(
      (await repeats.watchRepeat(repeatId).first)?.title,
      'Take out the bins',
    );
    await repeats.stop(repeatId);
    expect(await repeats.watchRepeat(repeatId).first, isNull);
  });

  test('repeatRuleOf reads the rule of a row', () async {
    await tasks.create(draft);
    final row = await db.select(db.repeatsTable).getSingle();
    expect(repeatRuleOf(row), weekly);
  });
}
