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

  group('repeats on Today', () {
    final doneToday = DateTime(2026, 12, 6, 9).toUtc().toIso8601String();
    final doneBefore = DateTime(2026, 11, 29, 9).toUtc().toIso8601String();

    Future<void> repeat({
      String id = 'r1',
      String mode = 'fixed',
      String? deletedAt,
      String? endDate,
      String? replacesId,
      String? replacesFrom,
    }) => ps.execute(
      'INSERT INTO repeats (id, list_id, mode, unit, every, weekdays, start_date, title, created_by, deleted_at, '
      'end_date, replaces_id, replaces_from) '
      "VALUES (?, 'inbox', ?, 'week', 1, ?, '2026-11-22', 'Bins', 'u1', ?, ?, ?, ?)",
      [
        id,
        mode,
        mode == 'fixed' ? 64 : null,
        deletedAt,
        endDate,
        replacesId,
        replacesFrom,
      ],
    );

    // A task of the repeat r1 on [repeatDate], moved to [date] if given.
    Future<void> occurrence(
      String repeatDate, {
      String? date,
      String? doneAt,
      String repeatId = 'r1',
    }) => ps.execute(
      'INSERT INTO tasks (id, list_id, title, date, done_at, created_by, sort_key, repeat_id, repeat_date) '
      "VALUES (?, 'inbox', 'Bins', ?, ?, 'u1', ?, ?, ?)",
      [
        '$repeatId-$repeatDate',
        date ?? repeatDate,
        doneAt,
        repeatDate,
        repeatId,
        repeatDate,
      ],
    );

    List<String?> dates(List<TaskRow> rows) => [
      for (final r in rows) r.repeatDate,
    ];

    test('only the latest due date shows, with the missed count', () async {
      await repeat();
      for (final d in [
        '2026-11-22',
        '2026-11-29',
        '2026-12-13',
        '2026-12-20',
      ]) {
        await occurrence(d);
      }
      final today = await repo.watchToday().first;
      expect(dates(today.overdue), ['2026-11-29']);
      expect(today.missed['r1-2026-11-29'], 1);
      expect(today.repeats['r1-2026-11-29']?.id, 'r1');
      expect(today.today, isEmpty);
      expect(today.upcoming, isEmpty);
    });

    test('a due date after a finished one has no missed date', () async {
      await repeat();
      await occurrence('2026-11-29', doneAt: doneBefore);
      await occurrence('2026-12-06');
      await occurrence('2026-12-13');
      final today = await repo.watchToday().first;
      expect(dates(today.today), ['2026-12-06']);
      expect(today.missed['r1-2026-12-06'] ?? 0, 0);
      expect(today.overdue, isEmpty);
      expect(today.upcoming, isEmpty);
    });

    test(
      'a date finished today shows only in Done, with the next date',
      () async {
        await repeat();
        await occurrence('2026-11-29');
        await occurrence('2026-12-06', doneAt: doneToday);
        await occurrence('2026-12-13');
        final today = await repo.watchToday().first;
        expect(dates(today.done), ['2026-12-06']);
        expect(today.nextTasks['r1-2026-12-06']?.date, '2026-12-13');
        expect(today.overdue, isEmpty);
        expect(today.today, isEmpty);
        expect(today.upcoming, isEmpty);
      },
    );

    test('Upcoming has only the nearest date of a repeat', () async {
      await repeat();
      await occurrence('2026-12-13');
      await occurrence('2026-12-20');
      final today = await repo.watchToday().first;
      expect(dates(today.upcoming), ['2026-12-13']);
    });

    test(
      'a stopped repeat hides its open tasks, not the finished ones',
      () async {
        await repeat(deletedAt: doneToday);
        await occurrence('2026-11-29');
        await occurrence('2026-12-13');
        await occurrence('2026-12-06', doneAt: doneToday);
        final today = await repo.watchToday().first;
        expect(today.overdue, isEmpty);
        expect(today.upcoming, isEmpty);
        expect(dates(today.done), ['2026-12-06']);
      },
    );

    test('a replaced repeat keeps its dates before the change', () async {
      await repeat();
      await occurrence('2026-11-29');
      await occurrence('2026-12-13');
      await occurrence('2026-12-20');
      await repeat(id: 'r2', replacesId: 'r1', replacesFrom: '2026-12-13');
      await occurrence('2026-12-14', repeatId: 'r2');
      final today = await repo.watchToday().first;
      expect(dates(today.overdue), ['2026-11-29']);
      expect(dates(today.upcoming), ['2026-12-14']);
      final day = await repo.watchToday(day: DateTime(2026, 12, 13)).first;
      expect(dates(day.today), isEmpty);
    });

    test('a change of the due date hides the older missed dates', () async {
      await repeat();
      await occurrence('2026-11-22');
      await repeat(id: 'r2', replacesId: 'r1', replacesFrom: '2026-11-29');
      await occurrence('2026-11-29', repeatId: 'r2');
      final today = await repo.watchToday().first;
      expect(dates(today.overdue), ['2026-11-29']);
    });

    test(
      'dates after the end are gone before the server removes them',
      () async {
        await repeat(endDate: '2026-12-12');
        await occurrence('2026-12-13');
        await repeat(id: 'r2', replacesId: 'r1', replacesFrom: '2026-12-13');
        final today = await repo.watchToday().first;
        expect(today.upcoming, isEmpty);
      },
    );

    test('the earliest of two changes counts', () async {
      await repeat();
      await occurrence('2026-12-13');
      await repeat(id: 'r2', replacesId: 'r1', replacesFrom: '2026-12-08');
      await repeat(id: 'r3', replacesId: 'r1', replacesFrom: '2026-12-20');
      final today = await repo.watchToday().first;
      expect(today.upcoming, isEmpty);
    });

    test('dates before the change stay after the sync', () async {
      await repeat(endDate: '2026-11-29');
      await occurrence('2026-11-29');
      await repeat(id: 'r2', replacesId: 'r1', replacesFrom: '2026-11-30');
      await occurrence('2026-12-13', repeatId: 'r2');
      final today = await repo.watchToday().first;
      expect(dates(today.overdue), ['2026-11-29']);
      expect(dates(today.upcoming), ['2026-12-13']);
    });

    test('another day shows each open task of that day', () async {
      await repeat();
      await occurrence('2026-11-29');
      await occurrence('2026-12-13');
      await occurrence('2026-12-20', repeatId: 'r2');
      await repeat(id: 'r2', deletedAt: doneToday);
      final day = await repo.watchToday(day: DateTime(2026, 12, 13)).first;
      expect(dates(day.today), ['2026-12-13']);
      expect(dates(day.overdue), ['2026-11-29']);
      expect(day.upcoming, isEmpty);
    });

    test('an after done repeat shows each due task', () async {
      await repeat(mode: 'after_done');
      await occurrence('2026-11-29');
      await occurrence('2026-12-01');
      final today = await repo.watchToday().first;
      expect(dates(today.overdue), ['2026-11-29', '2026-12-01']);
    });

    test('a moved task counts by its date and is not missed', () async {
      await repeat();
      await occurrence('2026-11-29', date: '2026-12-08');
      await occurrence('2026-12-13');
      final today = await repo.watchToday().first;
      expect(dates(today.upcoming), ['2026-11-29']);
      expect(today.overdue, isEmpty);
      expect(today.missed.values.where((n) => n > 0), isEmpty);
    });

    test('Today follows a stop of the repeat', () async {
      await repeat();
      await occurrence('2026-12-06');
      final seen = expectLater(
        repo.watchToday().map((t) => t.today.length),
        emitsInOrder([1, emitsThrough(0)]),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await ps.execute("UPDATE repeats SET deleted_at = 'x' WHERE id = 'r1'");
      await seen;
    });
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
