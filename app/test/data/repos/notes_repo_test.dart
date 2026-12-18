import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/db/app_database.dart';
import 'package:todo_grande/data/repos/notes_repo.dart';

import 'test_db.dart';

void main() {
  // "Gift list" is in Inbox and in Us. The server links a title in the same
  // list only, and the app does the same.
  Future<NotesRepo> seeded() async {
    final (ps, AppDatabase db) = await openTestDb();
    for (final (id, list, title, body) in [
      ('gift-inbox', 'inbox', 'Gift list', ''),
      ('gift-us', 'us', 'Gift list', ''),
      ('plan-us', 'us', 'Plan', 'Buy from [[Gift list]]'),
    ]) {
      await ps.execute(
        'INSERT INTO notes (id, list_id, title, body_md, version) VALUES (?, ?, ?, ?, 1)',
        [id, list, title, body],
      );
    }
    await ps.execute(
      "INSERT INTO note_links (id, note_id, list_id, to_title, to_note_id) VALUES ('l1', 'plan-us', 'us', 'Gift list', 'gift-us')",
    );
    return NotesRepo(db);
  }

  test('byTitle finds the note in the given list', () async {
    final repo = await seeded();
    expect((await repo.byTitle('Gift list', listId: 'us'))?.id, 'gift-us');
    expect(
      (await repo.byTitle('Gift list', listId: 'inbox'))?.id,
      'gift-inbox',
    );
    expect(await repo.byTitle('Gift list', listId: 'trip'), isNull);
  });

  test('backlinks come only from the list of the note', () async {
    final repo = await seeded();
    final us = (await repo.byTitle('Gift list', listId: 'us'))!;
    final inbox = (await repo.byTitle('Gift list', listId: 'inbox'))!;
    expect((await repo.watchBacklinks(us).first).map((b) => b.noteId), [
      'plan-us',
    ]);
    expect(await repo.watchBacklinks(inbox).first, isEmpty);
  });
}
