import 'dart:convert';

import 'package:http/http.dart' as http;

export 'config_io.dart'
    if (dart.library.js_interop) 'config_web.dart'
    show loadConfig;

/// The server URLs of the app. An empty [apiUrl] means the same origin as the
/// page, which is the case of the web build behind the nginx proxy.
class AppConfig {
  const AppConfig({
    required this.apiUrl,
    required this.powersyncUrl,
    required this.authUrl,
  });

  /// The native builds get the URLs from `--dart-define=API_URL=...`,
  /// `--dart-define=POWERSYNC_URL=...` and `--dart-define=AUTH_URL=...`.
  /// Tests pass [defines].
  factory AppConfig.fromDefines([Map<String, String>? defines]) {
    String read(String name, String compiled) =>
        defines == null ? compiled : (defines[name] ?? '');
    return AppConfig(
      apiUrl: _trimSlash(
        read('API_URL', const String.fromEnvironment('API_URL')),
      ),
      powersyncUrl: _trimSlash(
        read('POWERSYNC_URL', const String.fromEnvironment('POWERSYNC_URL')),
      ),
      authUrl: _trimSlash(
        read('AUTH_URL', const String.fromEnvironment('AUTH_URL')),
      ),
    );
  }

  factory AppConfig.fromJson(Map<String, dynamic> json) => AppConfig(
    apiUrl: _trimSlash(json['apiUrl'] as String? ?? ''),
    powersyncUrl: _trimSlash(json['powersyncUrl'] as String? ?? ''),
    authUrl: _trimSlash(json['authUrl'] as String? ?? ''),
  );

  final String apiUrl;
  final String powersyncUrl;
  final String authUrl;

  /// The URL of an api path, for example `/api/sync/upload`.
  Uri api(String path) => Uri.parse('$apiUrl$path');

  /// The URL of an auth host path, for example `/oauth/token`.
  Uri auth(String path) => Uri.parse('$authUrl$path');

  static String _trimSlash(String s) =>
      s.endsWith('/') ? s.substring(0, s.length - 1) : s;
}

/// Reads `/config.json` from the origin of the page. The web image serves it
/// from the environment of the container.
Future<AppConfig> loadWebConfig(http.Client client, Uri origin) async {
  final res = await client.get(origin.resolve('/config.json'));
  if (res.statusCode != 200) {
    throw StateError('config.json: status ${res.statusCode}');
  }
  return AppConfig.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
}
