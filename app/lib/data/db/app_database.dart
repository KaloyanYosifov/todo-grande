import 'package:drift/drift.dart';
import 'package:drift_sqlite_async/drift_sqlite_async.dart';
import 'package:powersync/powersync.dart' show PowerSyncDatabase;

import '../generated/schema.g.dart';

part 'app_database.g.dart';

/// The drift view of the PowerSync database. PowerSync creates the tables,
/// so drift never runs `createAll`. Each drift write lands in the PowerSync
/// upload queue.
@DriftDatabase(
  tables: [
    AppleStatusTable,
    AppleTaskEventsTable,
    CalendarsTable,
    CalendarEventsTable,
    GoogleStatusTable,
    ListsTable,
    ListMembersTable,
    NotesTable,
    NoteConflictsTable,
    NoteLinksTable,
    NoteTagsTable,
    ProfilesTable,
    RepeatsTable,
    TasksTable,
    TaskEventsTable,
    UserSettingsTable,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(PowerSyncDatabase db) : super(SqliteAsyncDriftConnection(db));

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration =>
      MigrationStrategy(onCreate: (_) async {}, onUpgrade: (_, _, _) async {});
}
