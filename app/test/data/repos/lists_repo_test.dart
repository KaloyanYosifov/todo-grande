import 'package:flutter_test/flutter_test.dart';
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
}
