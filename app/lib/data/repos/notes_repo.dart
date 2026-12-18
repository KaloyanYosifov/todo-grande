import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import 'tasks_repo.dart' show nowIso;

/// A note that links to another note, with the line of the link.
/// The title of a new note until the user gives one.
const untitledNote = 'Untitled';

class Backlink {
  const Backlink({
    required this.noteId,
    required this.title,
    required this.quote,
  });

  final String noteId;
  final String title;
  final String quote;
}

class NotesRepo {
  NotesRepo(this.db, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final AppDatabase db;
  final DateTime Function() _now;

  $NotesTableTable get _n => db.notesTable;

  Stream<List<NoteRow>> watchNotes() =>
      (db.select(_n)
            ..where((n) => n.deletedAt.isNull())
            ..orderBy([(n) => OrderingTerm.desc(n.updatedAt)]))
          .watch();

  Stream<NoteRow?> watchNote(String id) =>
      (db.select(_n)..where((n) => n.id.equals(id))).watchSingleOrNull();

  /// The note with [title] in [listId]. A link resolves in its own list only,
  /// as on the server.
  Future<NoteRow?> byTitle(String title, {required String listId}) =>
      (db.select(_n)
            ..where(
              (n) =>
                  n.title.equals(title) &
                  n.listId.equals(listId) &
                  n.deletedAt.isNull(),
            )
            ..orderBy([(n) => OrderingTerm(expression: n.createdAt)])
            ..limit(1))
          .getSingleOrNull();

  Stream<List<NoteRow>> watchTag(String tag) {
    final t = db.noteTagsTable;
    final query = db.select(_n).join([innerJoin(t, t.noteId.equalsExp(_n.id))])
      ..where(t.tag.equals(tag) & _n.deletedAt.isNull());
    return query.watch().map((rows) => [for (final r in rows) r.readTable(_n)]);
  }

  Stream<List<NoteConflictRow>> watchConflicts(String noteId) => (db.select(
    db.noteConflictsTable,
  )..where((c) => c.noteId.equals(noteId))).watch();

  /// The notes that link to the note, with the line of the link.
  Stream<List<Backlink>> watchBacklinks(NoteRow note) {
    final l = db.noteLinksTable;
    final query = db.select(_n).join([innerJoin(l, l.noteId.equalsExp(_n.id))])
      ..where(
        (l.toNoteId.equals(note.id) | l.toTitle.equals(note.title)) &
            l.listId.equals(note.listId) &
            _n.deletedAt.isNull() &
            _n.id.equals(note.id).not(),
      );
    return query.watch().map((rows) {
      final seen = <String>{};
      return [
        for (final r in rows)
          if (seen.add(r.readTable(_n).id))
            Backlink(
              noteId: r.readTable(_n).id,
              title: r.readTable(_n).title,
              quote: r
                  .readTable(_n)
                  .bodyMd
                  .split('\n')
                  .firstWhere(
                    (line) => line.contains('[[${note.title}]]'),
                    orElse: () => '',
                  )
                  .trim(),
            ),
      ];
    });
  }

  Future<String> create({
    required String listId,
    required String title,
    String body = '',
    String? dailyDate,
  }) async {
    final id = const Uuid().v4();
    final now = nowIso(_now());
    await db
        .into(_n)
        .insert(
          NotesTableCompanion.insert(
            id: id,
            listId: listId,
            title: title,
            bodyMd: body,
            // The first server write of a note makes version 1.
            version: const Value(1),
            dailyDate: Value(dailyDate),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    return id;
  }

  /// Saves the body with the version that the edit started from. The server
  /// turns an edit from an old version into a conflict copy.
  Future<void> save(
    String id, {
    required String body,
    required int? baseVersion,
    String? title,
  }) => (db.update(_n)..where((n) => n.id.equals(id))).write(
    NotesTableCompanion(
      bodyMd: Value(body),
      baseVersion: Value(baseVersion),
      // The server owns the version. The local copy moves on, so that the
      // next save offline starts from this one and is no conflict.
      version: baseVersion == null
          ? const Value.absent()
          : Value(baseVersion + 1),
      title: title == null ? const Value.absent() : Value(title),
      updatedAt: Value(nowIso(_now())),
    ),
  );

  /// Opens or creates the daily note of [date] in the Inbox list.
  Future<String> dailyNote(String date, String inboxId) async {
    final existing =
        await (db.select(_n)
              ..where((n) => n.dailyDate.equals(date) & n.deletedAt.isNull())
              ..limit(1))
            .getSingleOrNull();
    if (existing != null) return existing.id;
    return create(listId: inboxId, title: 'Daily: $date', dailyDate: date);
  }

  Future<void> delete(String id) =>
      (db.delete(_n)..where((n) => n.id.equals(id))).go();
}
