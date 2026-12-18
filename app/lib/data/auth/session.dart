import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract class SecureStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureStore implements SecureStore {
  // The legacy macOS keychain needs no keychain-access-groups entitlement or provisioning profile.
  const FlutterSecureStore([
    this._storage = const FlutterSecureStorage(
      mOptions: MacOsOptions(usesDataProtectionKeychain: false),
    ),
  ]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// The stored login of the user. The access token lives only in memory, in
/// the auth client. The web build keeps the refresh token and the ID token in
/// memory only.
class Session {
  Session(this._store);

  static const _prefix = 'todo_grande.';
  static const _keys = ['userId', 'refreshToken', 'idToken'];

  final SecureStore _store;
  final _values = <String, String?>{};

  String? get userId => _values['userId'];
  String? get refreshToken => _values['refreshToken'];
  String? get idToken => _values['idToken'];

  /// The user logged in on this device before. The app opens with the local
  /// data, also while offline.
  bool get hasUser => userId != null;

  Future<void> load() async {
    for (final key in _keys) {
      _values[key] = await _store.read('$_prefix$key');
    }
  }

  /// Saves the given fields and keeps the others.
  Future<void> save({
    String? userId,
    String? refreshToken,
    String? idToken,
  }) async {
    final changes = {
      'userId': userId,
      'refreshToken': refreshToken,
      'idToken': idToken,
    };
    for (final MapEntry(:key, :value) in changes.entries) {
      if (value == null) continue;
      _values[key] = value;
      await _store.write('$_prefix$key', value);
    }
  }

  Future<void> clear() async {
    for (final key in _keys) {
      _values[key] = null;
      await _store.delete('$_prefix$key');
    }
  }
}
