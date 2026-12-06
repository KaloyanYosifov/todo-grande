import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart';
import 'package:todo_grande/data/db/app_database.dart';
import 'package:todo_grande/data/sync/database.dart';

/// Opens a PowerSync database in a temp folder, with the drift view on it.
Future<(PowerSyncDatabase, AppDatabase)> openTestDb() async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final dir = await Directory.systemTemp.createTemp('todo_grande_test');
  final ps = await openDatabase(path: '${dir.path}/test.db');
  final db = AppDatabase(ps);
  addTearDown(() async {
    await db.close();
    await ps.close();
    await dir.delete(recursive: true);
  });
  return (ps, db);
}
