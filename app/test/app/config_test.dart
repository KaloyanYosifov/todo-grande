import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:todo_grande/app/config.dart';

void main() {
  test('fromDefines uses API_URL and POWERSYNC_URL', () {
    final config = AppConfig.fromDefines({
      'API_URL': 'http://localhost:28080/',
      'POWERSYNC_URL': 'http://localhost:28081',
    });
    expect(config.apiUrl, 'http://localhost:28080');
    expect(config.powersyncUrl, 'http://localhost:28081');
    expect(
      config.api('/api/sync/upload').toString(),
      'http://localhost:28080/api/sync/upload',
    );
  });

  test('fromDefines with no defines gives the same origin', () {
    final config = AppConfig.fromDefines({});
    expect(config.apiUrl, '');
    expect(config.api('/api/sync/upload').toString(), '/api/sync/upload');
  });

  test('the web loader reads /config.json from the origin', () async {
    Uri? asked;
    final client = MockClient((req) async {
      asked = req.url;
      return http.Response(
        jsonEncode({
          'apiUrl': '',
          'powersyncUrl': 'https://todo-sync.kyosifov.com',
        }),
        200,
      );
    });
    final config = await loadWebConfig(
      client,
      Uri.parse('https://todo.kyosifov.com'),
    );
    expect(asked.toString(), 'https://todo.kyosifov.com/config.json');
    expect(config.apiUrl, '');
    expect(config.powersyncUrl, 'https://todo-sync.kyosifov.com');
  });

  test('the web loader fails on an error status', () async {
    final client = MockClient((_) async => http.Response('no', 404));
    expect(
      loadWebConfig(client, Uri.parse('https://todo.kyosifov.com')),
      throwsStateError,
    );
  });
}
