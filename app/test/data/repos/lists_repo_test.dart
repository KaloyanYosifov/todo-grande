import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart';
import 'package:todo_grande/data/db/app_database.dart';
import 'package:todo_grande/data/repos/lists_repo.dart';

import 'test_db.dart';

void main() {
  test('watchLists shows only the Inbox of the user', () async {
    final (ps, AppDatabase db) = await openTestDb();
    final repo = ListsRepo(db, userId: () => 'u2');
    for (final (id, owner, name, inbox) in [
      ('old-inbox', 'u1', 'Inbox', 1),
      ('my-inbox', 'u2', 'Inbox', 1),
      ('trip', 'u1', 'Trip', 0),
    ]) {
      await ps.execute(
        'INSERT INTO lists (id, owner_id, name, is_inbox) VALUES (?, ?, ?, ?)',
        [id, owner, name, inbox],
      );
    }
    final lists = await repo.watchLists().first;
    expect(lists.map((l) => l.id), ['my-inbox', 'trip']);
  });

  test(
    'delete removes the tasks and notes of the list first, in one transaction',
    () async {
      final (ps, AppDatabase db) = await openTestDb();
      final repo = ListsRepo(db, userId: () => 'u1');
      await ps.execute(
        "INSERT INTO lists (id, owner_id, name, is_inbox) VALUES ('trip', 'u1', 'Trip', 0)",
      );
      await ps.execute(
        "INSERT INTO tasks (id, list_id, title, created_by) VALUES ('t1', 'trip', 'Pack', 'u1')",
      );
      await ps.execute(
        "INSERT INTO notes (id, list_id, title, body_md, version) VALUES ('n1', 'trip', 'Plan', '', 1)",
      );
      await ps.execute(
        "INSERT INTO tasks (id, list_id, title, created_by) VALUES ('t2', 'inbox', 'Other', 'u1')",
      );
      // Clear the upload queue of the seed.
      for (
        var tx = await ps.getNextCrudTransaction();
        tx != null;
        tx = await ps.getNextCrudTransaction()
      ) {
        await tx.complete();
      }

      await repo.delete('trip');

      expect((await ps.getAll('SELECT id FROM tasks')).map((r) => r['id']), [
        't2',
      ]);
      expect(await ps.getAll('SELECT id FROM notes'), isEmpty);
      final tx = await ps.getNextCrudTransaction();
      expect(
        [for (final e in tx!.crud) '${e.op.json} ${e.table} ${e.id}'],
        ['DELETE tasks t1', 'DELETE notes n1', 'DELETE lists trip'],
      );
    },
  );

  test(
    'delete of a big list uploads in parts, with the list in the last one',
    () async {
      final (ps, AppDatabase db) = await openTestDb();
      final repo = ListsRepo(db, userId: () => 'u1');
      await ps.execute(
        "INSERT INTO lists (id, owner_id, name, is_inbox) VALUES ('trip', 'u1', 'Trip', 0)",
      );
      for (var i = 0; i < 230; i++) {
        await ps.execute(
          "INSERT INTO tasks (id, list_id, title, created_by) VALUES (?, 'trip', 'Pack', 'u1')",
          ['t$i'],
        );
      }
      for (
        var tx = await ps.getNextCrudTransaction();
        tx != null;
        tx = await ps.getNextCrudTransaction()
      ) {
        await tx.complete();
      }

      await repo.delete('trip');

      final sizes = <int>[];
      late CrudTransaction last;
      for (
        var tx = await ps.getNextCrudTransaction();
        tx != null;
        tx = await ps.getNextCrudTransaction()
      ) {
        sizes.add(tx.crud.length);
        last = tx;
        await tx.complete();
      }
      expect(sizes, [100, 100, 31]);
      expect('${last.crud.last.table} ${last.crud.last.id}', 'lists trip');
      expect(await ps.getAll('SELECT id FROM tasks'), isEmpty);
    },
  );
}
