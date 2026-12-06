import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:powersync/powersync.dart';

import '../generated/schema.g.dart';
import 'connector.dart';
import 'upload_problems.dart';

/// The schema of the local database: the synced tables and the local-only
/// table upload_problems.
final Schema appSchema = Schema([
  ...powerSyncSchema.tables,
  uploadProblemsTable,
]);

/// Opens the local database. The web build uses the files from
/// `dart run powersync:setup_web`. Tests pass [path].
Future<PowerSyncDatabase> openDatabase({String? path}) async {
  final file =
      path ??
      (kIsWeb
          ? 'todo_grande.db'
          : '${(await getApplicationSupportDirectory()).path}/todo_grande.db');
  final db = PowerSyncDatabase(schema: appSchema, path: file);
  await db.initialize();
  return db;
}

/// Starts the sync after a login.
Future<void> connectSync(PowerSyncDatabase db, ApiConnector connector) =>
    db.connect(connector: connector);

/// Stops the sync and deletes the local data, at logout.
Future<void> disconnectSync(PowerSyncDatabase db) =>
    db.disconnectAndClear(clearLocal: true);
