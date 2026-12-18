import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:todo_grande/data/auth/oidc.dart';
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

/// An OIDC flow that returns a set [result] and records the end-session calls.
class FakeOidcFlow implements OidcFlow {
  FakeOidcFlow([this.result, this.onEndSession]);

  OidcResult? result;
  void Function(String? idToken)? onEndSession;
  int authorizeCalls = 0;
  final endSessions = <String?>[];

  @override
  Future<OidcResult?> authorize({bool silent = false}) async {
    authorizeCalls++;
    return result;
  }

  @override
  Future<void> endSession(String? idToken) async {
    endSessions.add(idToken);
    onEndSession?.call(idToken);
  }
}

http.Response reply(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

/// An access token with the payload `{"sub": sub}`. The app does not check
/// the signature.
String jwt(String sub, {String sig = 'sig'}) {
  String part(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'RS256'})}.${part({'sub': sub})}.$sig';
}

Map<String, dynamic> tokens({
  String? access,
  int expiresIn = 900,
  String? refresh,
  String? idToken,
}) => {
  'access_token': access ?? jwt('u1'),
  'token_type': 'Bearer',
  'expires_in': expiresIn,
  'refresh_token': ?refresh,
  'id_token': ?idToken,
};
