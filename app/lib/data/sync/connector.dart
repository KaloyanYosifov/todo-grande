import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:powersync/powersync.dart';

import '../../app/config.dart';
import '../auth/auth_client.dart';
import '../generated/schema.g.dart';
import 'upload_problems.dart';

/// An upload that PowerSync must retry later.
class UploadRetryException implements Exception {
  const UploadRetryException(this.status);

  final int status;

  @override
  String toString() => 'UploadRetryException($status)';
}

/// Connects PowerSync to the api: the api access token is also the PowerSync
/// token, and the local writes go to `POST /api/sync/upload`.
class ApiConnector extends PowerSyncBackendConnector {
  ApiConnector({
    required this.auth,
    required this.config,
    required this.problems,
    required this.updateRequired,
  });

  final AuthClient auth;
  final AppConfig config;
  final ProblemSink problems;

  /// Set when the server needs a newer app.
  final ValueNotifier<bool> updateRequired;

  /// The user that `POST /api/me` already seeded in this process.
  String? _seededUser;

  @override
  Future<PowerSyncCredentials?> fetchCredentials() async {
    final token = await auth.accessToken();
    if (token == null) return null;
    final userId = auth.session.userId;
    // The api makes the Inbox of a new user on the first api request, and
    // PowerSync never calls the api.
    if (_seededUser != userId) {
      final res = await auth.send('POST', '/api/me');
      if (res.statusCode >= 300) throw UploadRetryException(res.statusCode);
      _seededUser = userId;
    }
    return PowerSyncCredentials(
      endpoint: config.powersyncUrl,
      token: token,
      userId: auth.session.userId,
    );
  }

  @override
  Future<void> uploadData(PowerSyncDatabase database) async {
    for (
      var tx = await database.getNextCrudTransaction();
      tx != null;
      tx = await database.getNextCrudTransaction()
    ) {
      await uploadTransaction(tx);
    }
  }

  /// Sends one transaction as one upload. A write that the server will never
  /// accept becomes an upload problem, and the transaction completes. Other
  /// errors throw, so PowerSync retries.
  Future<void> uploadTransaction(CrudTransaction tx) async {
    final ops = [
      for (final e in tx.crud)
        {
          'op': e.op.json,
          'table': e.table,
          'id': e.id,
          'data': ?jsonOpData(e.table, e.opData),
        },
    ];
    final res = await auth.send(
      'POST',
      '/api/sync/upload',
      body: {'schema_version': kSchemaVersion, 'ops': ops},
    );
    final json = _decode(res.body);
    switch (res.statusCode) {
      case 200:
        for (final r in json['rejected'] as List? ?? const []) {
          final m = r as Map<String, dynamic>;
          await _problem(
            tx.crud[(m['index'] as num).toInt()],
            m['code'] as String?,
            m['message'] as String?,
          );
        }
      case 426:
        updateRequired.value = true;
        throw const UploadRetryException(426);
      case 400 || 413:
        // The server never accepts this batch. Keep each op as a problem.
        for (final e in tx.crud) {
          await _problem(
            e,
            json['error'] as String? ?? 'invalid_request',
            'The server did not accept this change.',
          );
        }
      default:
        throw UploadRetryException(res.statusCode);
    }
    await tx.complete();
  }

  /// The op data with the 0 and 1 of SQLite boolean columns as JSON booleans.
  @visibleForTesting
  static Map<String, dynamic>? jsonOpData(
    String table,
    Map<String, dynamic>? data,
  ) {
    final bools = kBooleanColumns[table];
    if (data == null || bools == null) return data;
    return {
      for (final MapEntry(:key, :value) in data.entries)
        key: bools.contains(key) && value is num ? value != 0 : value,
    };
  }

  Future<void> _problem(CrudEntry e, String? code, String? message) =>
      problems.add(
        UploadProblem(
          tableName: e.table,
          rowId: e.id,
          op: e.op.json,
          data: jsonEncode(e.opData ?? const {}),
          code: code ?? 'rejected',
          message: message ?? '',
        ),
      );

  static Map<String, dynamic> _decode(String body) {
    if (body.isEmpty) return const {};
    try {
      return jsonDecode(body) as Map<String, dynamic>;
    } on FormatException {
      return const {};
    }
  }
}
