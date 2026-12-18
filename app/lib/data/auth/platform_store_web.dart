import 'package:http/browser_client.dart';
import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'session.dart';

/// The web store keeps no token, so it holds only the last user id. The auth
/// client keeps the tokens in memory.
SecureStore platformStore() => const LocalStorageStore();

http.Client platformHttpClient() => BrowserClient();

class LocalStorageStore implements SecureStore {
  const LocalStorageStore();

  static bool _allowed(String key) => key.endsWith('.userId');

  @override
  Future<String?> read(String key) async =>
      _allowed(key) ? web.window.localStorage.getItem(key) : null;

  @override
  Future<void> write(String key, String value) async {
    if (_allowed(key)) web.window.localStorage.setItem(key, value);
  }

  @override
  Future<void> delete(String key) async =>
      web.window.localStorage.removeItem(key);
}
