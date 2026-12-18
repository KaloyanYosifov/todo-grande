import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:powersync/powersync.dart';
import 'package:todo_grande/app/config.dart';
import 'package:todo_grande/data/auth/auth_client.dart';
import 'package:todo_grande/data/auth/oidc.dart';
import 'package:todo_grande/data/auth/session.dart';
import 'package:todo_grande/data/generated/schema.g.dart';
import 'package:todo_grande/data/sync/connector.dart';
import 'package:todo_grande/data/sync/upload_problems.dart';

import '../auth/fakes.dart';

class FakeProblems implements ProblemSink {
  final added = <UploadProblem>[];

  @override
  Future<void> add(UploadProblem p) async => added.add(p);
}

void main() {
  const config = AppConfig(
    apiUrl: 'http://api.test',
    powersyncUrl: 'http://ps.test',
    authUrl: 'http://auth.test',
  );
  late List<http.Request> requests;
  late FakeProblems problems;
  late ValueNotifier<bool> updateRequired;
  late int completed;
  final at1 = jwt('u1', sig: 'at1');

  Future<ApiConnector> connector(
    Future<http.Response> Function(http.Request) upload,
  ) async {
    requests = [];
    problems = FakeProblems();
    updateRequired = ValueNotifier(false);
    completed = 0;
    final session = Session(MemoryStore());
    await session.load();
    final auth = AuthClient(
      client: MockClient((r) async {
        if (r.url.path == '/oauth/token') {
          return reply(tokens(access: at1, refresh: 'rt1'));
        }
        requests.add(r);
        return upload(r);
      }),
      config: config,
      session: session,
      oidc: FakeOidcFlow(
        const OidcResult(
          code: 'c1',
          verifier: 'v1',
          redirectUri: nativeRedirectUri,
        ),
      ),
      isWeb: false,
    );
    await auth.login();
    return ApiConnector(
      auth: auth,
      config: config,
      problems: problems,
      updateRequired: updateRequired,
    );
  }

  CrudTransaction tx() => CrudTransaction(
    transactionId: 1,
    complete: ({String? writeCheckpoint}) async => completed++,
    crud: [
      CrudEntry(1, UpdateType.put, 'tasks', 't1', 1, {
        'title': 'Buy milk',
        'list_id': 'l1',
      }),
      CrudEntry(2, UpdateType.patch, 'tasks', 't2', 1, {
        'done_at': '2026-12-06T10:00:00Z',
      }),
      CrudEntry(3, UpdateType.delete, 'notes', 'n1', 1, null),
    ],
  );

  test(
    'a transaction is one upload with schema_version, then complete',
    () async {
      final c = await connector((_) async => reply({'rejected': []}));
      await c.uploadTransaction(tx());
      final r = requests.single;
      expect(r.method, 'POST');
      expect(r.url.toString(), 'http://api.test/api/sync/upload');
      expect(r.headers['Authorization'], 'Bearer $at1');
      expect(jsonDecode(r.body), {
        'schema_version': kSchemaVersion,
        'ops': [
          {
            'op': 'PUT',
            'table': 'tasks',
            'id': 't1',
            'data': {'title': 'Buy milk', 'list_id': 'l1'},
          },
          {
            'op': 'PATCH',
            'table': 'tasks',
            'id': 't2',
            'data': {'done_at': '2026-12-06T10:00:00Z'},
          },
          {'op': 'DELETE', 'table': 'notes', 'id': 'n1'},
        ],
      });
      expect(completed, 1);
      expect(problems.added, isEmpty);
    },
  );

  test('boolean columns go up as JSON booleans', () async {
    final c = await connector((_) async => reply({'rejected': []}));
    await c.uploadTransaction(
      CrudTransaction(
        transactionId: 2,
        complete: ({String? writeCheckpoint}) async => completed++,
        crud: [
          CrudEntry(1, UpdateType.put, 'lists', 'l1', 1, {
            'name': 'Trip',
            'is_inbox': 0,
            'color': null,
          }),
          CrudEntry(2, UpdateType.patch, 'calendars', 'c1', 1, {'shown': 1}),
        ],
      ),
    );
    final ops = (jsonDecode(requests.single.body) as Map)['ops'] as List;
    expect((ops[0] as Map)['data'], {
      'name': 'Trip',
      'is_inbox': false,
      'color': null,
    });
    expect((ops[1] as Map)['data'], {'shown': true});
  });

  test('rejected ops become upload problems, then complete', () async {
    final c = await connector(
      (_) async => reply({
        'rejected': [
          {
            'index': 1,
            'code': 'forbidden',
            'message': 'the user is not a member of the list',
          },
        ],
      }),
    );
    await c.uploadTransaction(tx());
    expect(completed, 1);
    final p = problems.added.single;
    expect(p.tableName, 'tasks');
    expect(p.rowId, 't2');
    expect(p.op, 'PATCH');
    expect(jsonDecode(p.data), {'done_at': '2026-12-06T10:00:00Z'});
    expect(p.code, 'forbidden');
    expect(p.message, 'the user is not a member of the list');
  });

  test('a network error throws, so PowerSync retries', () async {
    final c = await connector((_) async => throw const SocketException('down'));
    await expectLater(c.uploadTransaction(tx()), throwsA(anything));
    expect(completed, 0);
  });

  test('a 503 throws', () async {
    final c = await connector(
      (_) async => reply({'error': 'unavailable'}, 503),
    );
    await expectLater(c.uploadTransaction(tx()), throwsA(anything));
    expect(completed, 0);
  });

  test('a 426 sets updateRequired and throws', () async {
    final c = await connector(
      (_) async => reply({'error': 'upgrade_required'}, 426),
    );
    await expectLater(c.uploadTransaction(tx()), throwsA(anything));
    expect(updateRequired.value, isTrue);
    expect(completed, 0);
  });

  test(
    'fetchCredentials returns the access token and the PowerSync URL',
    () async {
      final c = await connector((_) async => reply({}));
      final creds = await c.fetchCredentials();
      expect(creds!.token, at1);
      expect(creds.endpoint, 'http://ps.test');
    },
  );

  test(
    'fetchCredentials calls POST /api/me once, so the api seeds the Inbox',
    () async {
      final c = await connector((_) async => http.Response('', 204));
      await c.fetchCredentials();
      await c.fetchCredentials();
      expect(
        [for (final r in requests) '${r.method} ${r.url.path}'],
        ['POST /api/me'],
      );
    },
  );

  test(
    'fetchCredentials throws while /api/me fails, so PowerSync retries',
    () async {
      var status = 503;
      final c = await connector((_) async => http.Response('', status));
      await expectLater(
        c.fetchCredentials(),
        throwsA(isA<UploadRetryException>()),
      );
      status = 204;
      expect(await c.fetchCredentials(), isNotNull);
    },
  );
}
