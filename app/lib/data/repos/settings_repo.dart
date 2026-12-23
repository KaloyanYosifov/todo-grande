import 'package:drift/drift.dart';

import '../db/app_database.dart';

class SettingsRepo {
  SettingsRepo(this.db, {required this.userId});

  final AppDatabase db;
  final String? Function() userId;

  Stream<UserSettingsRow?> watchSettings() =>
      (db.select(db.userSettingsTable)
            ..where((s) => s.userId.equals(userId() ?? ''))
            ..limit(1))
          .watchSingleOrNull();

  Stream<GoogleStatusRow?> watchGoogleStatus() =>
      (db.select(db.googleStatusTable)
            ..where((s) => s.userId.equals(userId() ?? ''))
            ..limit(1))
          .watchSingleOrNull();

  Stream<AppleStatusRow?> watchAppleStatus() =>
      (db.select(db.appleStatusTable)
            ..where((s) => s.userId.equals(userId() ?? ''))
            ..limit(1))
          .watchSingleOrNull();

  Future<UserSettingsRow?> settings() =>
      (db.select(db.userSettingsTable)
            ..where((s) => s.userId.equals(userId() ?? ''))
            ..limit(1))
          .getSingleOrNull();

  /// Sets the IANA time zone of the user. The server makes the row.
  Future<void> setTimeZone(String zone) =>
      (db.update(db.userSettingsTable)
            ..where((s) => s.userId.equals(userId() ?? '')))
          .write(UserSettingsTableCompanion(timeZone: Value(zone)));
}
