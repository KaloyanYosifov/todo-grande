import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'config.dart';

/// The web build reads `/config.json` from the page origin.
Future<AppConfig> loadConfig() async {
  final client = http.Client();
  try {
    return await loadWebConfig(client, Uri.parse(web.window.location.origin));
  } finally {
    client.close();
  }
}
