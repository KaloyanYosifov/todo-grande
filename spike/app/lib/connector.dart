import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:powersync/powersync.dart';

const host = String.fromEnvironment('SPIKE_HOST', defaultValue: 'localhost');
const userId = String.fromEnvironment('SPIKE_USER', defaultValue: 'u1');
const tokenServer = 'http://$host:47081';
const powersyncUrl = 'http://$host:47080';

class SpikeConnector extends PowerSyncBackendConnector {
  @override
  Future<PowerSyncCredentials?> fetchCredentials() async {
    final res = await http.get(Uri.parse('$tokenServer/token?user=$userId'));
    if (res.statusCode != 200) throw Exception('token: ${res.statusCode}');
    final token = (jsonDecode(res.body) as Map)['token'] as String;
    return PowerSyncCredentials(endpoint: powersyncUrl, token: token, userId: userId);
  }

  @override
  Future<void> uploadData(PowerSyncDatabase database) async {
    final tx = await database.getNextCrudTransaction();
    if (tx == null) return;
    final ops = [
      for (final op in tx.crud)
        {'op': op.op.json, 'table': op.table, 'id': op.id, 'data': op.opData ?? {}},
    ];
    final res = await http.post(
      Uri.parse('$tokenServer/upload'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(ops),
    );
    if (res.statusCode >= 500) throw Exception('upload: ${res.statusCode} ${res.body}');
    // A 4xx write will never pass, so drop it instead of blocking the queue.
    await tx.complete();
  }
}
