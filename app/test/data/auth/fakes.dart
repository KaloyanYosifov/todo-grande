import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:todo_grande/data/auth/session.dart';

/// A store in memory.
class MemoryStore implements SecureStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

http.Response reply(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> tokens({
  String access = 'at1',
  int expiresIn = 900,
  String? refresh,
  List<String>? codes,
}) => {
  'access_token': access,
  'expires_in': expiresIn,
  'user_id': 'u1',
  'session_id': 's1',
  'refresh_token': ?refresh,
  'recovery_codes': ?codes,
};
