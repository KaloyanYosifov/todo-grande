import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart';
import 'package:todo_grande/data/db/app_database.dart';
import 'package:todo_grande/data/repos/tasks_repo.dart';

import 'test_db.dart';

void main() {
  late PowerSyncDatabase ps;
  late TasksRepo repo;
  final now = DateTime(2026, 12, 6, 10);

  setUp(() async {
    final (p, AppDatabase db) = await openTestDb();
    ps = p;
    repo = TasksRepo(db, userId: () => 'u1', now: () => now);
  });

  Future<void> insert(
    String id,
    String title, {
    String? date,
    String? doneAt,
  }) => ps.execute(
    'INSERT INTO tasks (id, list_id, title, date, done_at, created_by, sort_key) VALUES (?, ?, ?, ?, ?, ?, ?)',
    [id, 'inbox', title, date, doneAt, 'u1', id],
  );

  test(
    'watchToday gives overdue, today, done today, upcoming and no date',
    () async {
      await insert('a', 'Old', date: '2026-12-01');
      await insert('b', 'Now', date: '2026-12-06');
      await insert(
        'c',
        'Done now',
        date: '2026-12-06',
        doneAt: DateTime(2026, 12, 6, 9).toUtc().toIso8601String(),
      );
      await insert(
        'd',
        'Done before',
        date: '2026-12-01',
        doneAt: DateTime(2026, 12, 2, 9).toUtc().toIso8601String(),
      );
      await insert('e', 'Later', date: '2026-12-09');
      await insert('f', 'Some day', date: null);
      await insert(
        'g',
        'Done later',
        date: '2026-12-09',
        doneAt: DateTime(2026, 12, 2, 9).toUtc().toIso8601String(),
      );
      final today = await repo.watchToday().first;
      expect(today.overdue.map((t) => t.title), ['Old']);
      expect(today.today.map((t) => t.title), ['Now']);
      expect(today.done.map((t) => t.title), ['Done now']);
      expect(today.upcoming.map((t) => t.title), ['Later']);
      expect(today.noDate.map((t) => t.title), ['Some day']);
    },
  );

  test('create writes created_by and a sort_key after the last one', () async {
    final first = await repo.create(
      const TaskDraft(listId: 'inbox', title: 'One'),
    );
    final second = await repo.create(
      const TaskDraft(listId: 'inbox', title: 'Two', date: '2026-12-06'),
    );
    final rows = await ps.getAll(
      'SELECT id, created_by, sort_key FROM tasks ORDER BY sort_key',
    );
    expect(rows.map((r) => r['id']), [first, second]);
    expect(rows.every((r) => r['created_by'] == 'u1'), isTrue);
    expect(
      (rows[1]['sort_key'] as String).compareTo(rows[0]['sort_key'] as String),
      greaterThan(0),
    );
    final crud = await ps.getAll('SELECT count(*) AS n FROM ps_crud');
    expect(crud.single['n'], 2);
  });

  test('create with a body is one upload', () async {
    final id = await repo.create(
      const TaskDraft(listId: 'inbox', title: 'One', bodyMd: 'Bring the form'),
    );
    final tx = await ps.getNextCrudTransaction();
    expect(tx!.crud, hasLength(1));
    expect(tx.crud.single.opData!['body_md'], 'Bring the form');
    expect(tx.crud.single.id, id);
  });

  test('toggleDone sets and clears done_at', () async {
    final id = await repo.create(
      const TaskDraft(listId: 'inbox', title: 'One'),
    );
    await repo.toggleDone(id);
    expect(
      (await ps.get('SELECT done_at FROM tasks WHERE id = ?', [id]))['done_at'],
      isNotNull,
    );
    await repo.toggleDone(id);
    expect(
      (await ps.get('SELECT done_at FROM tasks WHERE id = ?', [id]))['done_at'],
      isNull,
    );
  });
}
