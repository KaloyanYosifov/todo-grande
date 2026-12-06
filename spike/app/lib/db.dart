import 'package:drift/drift.dart';
import 'package:drift_sqlite_async/drift_sqlite_async.dart';
import 'package:powersync/powersync.dart' as ps;

part 'db.g.dart';

/// The PowerSync schema. PowerSync makes a view `items` from it.
const schema = ps.Schema([
  ps.Table('items', [ps.Column.text('user_id'), ps.Column.text('title')]),
]);

/// The drift table reads and writes the PowerSync view `items`.
class Items extends Table {
  @override
  String get tableName => 'items';

  TextColumn get id => text()();
  TextColumn get userId => text().named('user_id').nullable()();
  TextColumn get title => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [Items])
class AppDatabase extends _$AppDatabase {
  AppDatabase(ps.PowerSyncDatabase db) : super(SqliteAsyncDriftConnection(db));

  @override
  int get schemaVersion => 1;

  // PowerSync owns the tables, so drift must not create them.
  @override
  MigrationStrategy get migration => MigrationStrategy(onCreate: (m) async {});

  Stream<List<Item>> watchItems() =>
      (select(items)..orderBy([(t) => OrderingTerm.asc(t.title)])).watch();
}
