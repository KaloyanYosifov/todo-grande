import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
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

/// The invite that `make e2e-macos` and `make e2e-ios` make for this run.
const inviteToken = String.fromEnvironment('INVITE_TOKEN');
const inviteEmail = String.fromEnvironment(
  'INVITE_EMAIL',
  defaultValue: 'you@example.com',
);
const password = 'e2e password 1234';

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

Uint8List _base32(String s) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  final bits = StringBuffer();
  for (final c in s.toUpperCase().replaceAll('=', '').split('')) {
    bits.write(alphabet.indexOf(c).toRadixString(2).padLeft(5, '0'));
  }
  final str = bits.toString();
  return Uint8List.fromList([
    for (var i = 0; i + 8 <= str.length; i += 8)
      int.parse(str.substring(i, i + 8), radix: 2),
  ]);
}

/// The TOTP code (RFC 6238, SHA-1, 6 digits, 30 s) of [secret] at [at].
String totp(String secret, DateTime at) {
  final step = at.millisecondsSinceEpoch ~/ 1000 ~/ 30;
  final msg = ByteData(8)..setUint64(0, step);
  final hash = Hmac(
    sha1,
    _base32(secret),
  ).convert(msg.buffer.asUint8List()).bytes;
  final o = hash.last & 0x0f;
  final n =
      ((hash[o] & 0x7f) << 24) |
      (hash[o + 1] << 16) |
      (hash[o + 2] << 8) |
      hash[o + 3];
  return (n % 1000000).toString().padLeft(6, '0');
}

/// Waits for the next TOTP step. The server takes each step only once.
Future<void> nextStep() async {
  final now = DateTime.now().millisecondsSinceEpoch;
  await Future<void>.delayed(Duration(milliseconds: 30000 - now % 30000 + 500));
}

Future<Map<String, dynamic>> _post(
  String path,
  Map<String, Object?> body,
) async {
  final res = await http.post(
    Uri.parse('$apiUrl$path'),
    headers: {'Content-Type': 'application/json', 'X-Client': 'native'},
    body: jsonEncode(body),
  );
  expect(res.statusCode, 200, reason: '$path: ${res.body}');
  return jsonDecode(res.body) as Map<String, dynamic>;
}

/// Finishes the seeded invite and returns the TOTP secret.
Future<String> acceptInvite() async {
  expect(
    inviteToken,
    isNotEmpty,
    reason: 'run the test with make e2e-macos or make e2e-ios',
  );
  final setup = await _post('/api/auth/invite/accept', {
    'token': inviteToken,
    'password': password,
  });
  final secret = setup['secret'] as String;
  await _post('/api/auth/invite/confirm', {
    'token': inviteToken,
    'code': totp(secret, DateTime.now()),
  });
  return secret;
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
