import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart';
import 'package:todo_grande/data/auth/session.dart';
import 'package:todo_grande/data/sync/database.dart';

/// The api and PowerSync of the e2e stack (`make e2e-stack-up`).
const apiUrl = String.fromEnvironment(
  'API_URL',
  defaultValue: 'http://localhost:28080',
);
const powersyncUrl = String.fromEnvironment(
  'POWERSYNC_URL',
  defaultValue: 'http://localhost:28081',
);

/// The user that `make e2e-macos` and `make e2e-ios` make for this run, and
/// its refresh token from `e2e/scripts/token.mjs`.
const refreshToken = String.fromEnvironment('E2E_REFRESH_TOKEN');
const email = String.fromEnvironment('E2E_EMAIL');
const userId = String.fromEnvironment('E2E_USER_ID');

/// A store in memory. A new debug build of the macOS app has a new
/// signature, and the keychain then asks for a password that nobody types.
class MemoryStore implements SecureStore {
  final _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> delete(String key) async => _values.remove(key);
}

/// Pumps real time until [done] is true, and fails after [timeout].
Future<void> waitFor(
  WidgetTester tester,
  String what,
  FutureOr<bool> Function() done, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final end = DateTime.now().add(timeout);
  while (!await done()) {
    if (DateTime.now().isAfter(end)) {
      final texts = find
          .byType(Text)
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .whereType<String>()
          .join(' | ');
      fail('Timed out after ${timeout.inSeconds} s: $what. Texts: $texts');
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await tester.pump();
  }
}

class _TokenConnector extends PowerSyncBackendConnector {
  _TokenConnector(this.token);

  final String token;

  @override
  Future<PowerSyncCredentials?> fetchCredentials() async =>
      PowerSyncCredentials(endpoint: powersyncUrl, token: token);

  @override
  Future<void> uploadData(PowerSyncDatabase database) async {}
}

/// Checks on the server that a task exists: a second, empty database syncs
/// as the same user and waits for the row. The sandboxed macOS app and the
/// iOS simulator cannot run psql in the db container.
Future<bool> serverHasTask(
  String accessToken,
  String title,
  String folder,
) async {
  final db = await openDatabase(
    path: '$folder/check-${DateTime.now().microsecondsSinceEpoch}.db',
  );
  try {
    await db.connect(connector: _TokenConnector(accessToken));
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(end)) {
      final rows = await db.getAll('SELECT id FROM tasks WHERE title = ?', [
        title,
      ]);
      if (rows.isNotEmpty) return true;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  } finally {
    await db.disconnectAndClear();
    await db.close();
  }
}
