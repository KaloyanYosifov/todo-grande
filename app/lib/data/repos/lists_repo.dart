import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import 'tasks_repo.dart' show nowIso;

/// A member of a list with the name from the profile.
class Member {
  const Member({required this.userId, required this.role, required this.name});

  final String userId;
  final String role;
  final String name;

  bool get isOwner => role == 'owner';
}

class ListsRepo {
  ListsRepo(this.db, {required this.userId, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AppDatabase db;
  final String? Function() userId;
  final DateTime Function() _now;

  /// The lists, Inbox first, then by name. Only the user's own Inbox shows,
  /// so that the Inbox of a former user on this device never gets new tasks.
  Stream<List<ListRow>> watchLists() =>
      (db.select(db.listsTable)
            ..where(
              (l) =>
                  l.deletedAt.isNull() &
                  (l.isInbox.not() | l.ownerId.equals(userId() ?? '')),
            )
            ..orderBy([
              (l) => OrderingTerm.desc(l.isInbox),
              (l) => OrderingTerm(expression: l.name),
            ]))
          .watch();

  Stream<List<Member>> watchMembers(String listId) {
    final m = db.listMembersTable;
    final p = db.profilesTable;
    final query =
        db.select(m).join([leftOuterJoin(p, p.userId.equalsExp(m.userId))])
          ..where(m.listId.equals(listId))
          ..orderBy([OrderingTerm.desc(m.role)]);
    return query.watch().map(
      (rows) => [
        for (final r in rows)
          Member(
            userId: r.readTable(m).userId,
            role: r.readTable(m).role,
            name: r.readTableOrNull(p)?.displayName ?? 'Someone',
          ),
      ],
    );
  }

  Future<String> create(String name) async {
    final id = const Uuid().v4();
    final now = nowIso(_now());
    await db
        .into(db.listsTable)
        .insert(
          ListsTableCompanion.insert(
            id: id,
            ownerId: userId() ?? '',
            name: name,
            isInbox: false,
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    return id;
  }

  Future<void> rename(String id, String name) =>
      (db.update(db.listsTable)..where((l) => l.id.equals(id))).write(
        ListsTableCompanion(
          name: Value(name),
          updatedAt: Value(nowIso(_now())),
        ),
      );

  /// Deletes the list with its tasks and notes, as the server does. The
  /// tasks and notes go first, while the user is still a member of the list.
  Future<void> delete(String id) => db.transaction(() async {
    await (db.delete(db.tasksTable)..where((t) => t.listId.equals(id))).go();
    await (db.delete(db.notesTable)..where((n) => n.listId.equals(id))).go();
    await (db.delete(db.listsTable)..where((l) => l.id.equals(id))).go();
  });
}
