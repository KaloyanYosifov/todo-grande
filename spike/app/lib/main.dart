import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:powersync/powersync.dart' show PowerSyncDatabase;
import 'package:uuid/uuid.dart';

import 'connector.dart';
import 'db.dart';

class Spike {
  Spike(this.ps, this.db);
  final PowerSyncDatabase ps;
  final AppDatabase db;
}

Future<Spike> openSpike() async {
  var path = 'spike-$userId.db';
  if (!kIsWeb) {
    final dir = await getApplicationSupportDirectory();
    path = p.join(dir.path, path);
  }
  final ps = PowerSyncDatabase(schema: schema, path: path);
  await ps.initialize();
  ps.connect(connector: SpikeConnector());
  return Spike(ps, AppDatabase(ps));
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(SpikeApp(spike: await openSpike()));
}

class SpikeApp extends StatelessWidget {
  const SpikeApp({super.key, required this.spike});
  final Spike spike;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(title: 'Spike', home: ItemsScreen(spike: spike));
  }
}

class ItemsScreen extends StatelessWidget {
  const ItemsScreen({super.key, required this.spike});
  final Spike spike;

  Future<void> _add() async {
    final id = const Uuid().v4();
    await spike.db.into(spike.db.items).insert(
          ItemsCompanion.insert(id: id, userId: const Value(userId), title: Value('Added ${id.substring(0, 8)}')),
        );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: StreamBuilder(
          stream: spike.ps.statusStream,
          builder: (context, snap) {
            final s = snap.data;
            return Text('Items ($userId) connected=${s?.connected ?? false} synced=${s?.hasSynced ?? false}');
          },
        ),
      ),
      body: StreamBuilder<List<Item>>(
        stream: spike.db.watchItems(),
        builder: (context, snap) {
          final items = snap.data ?? const [];
          return ListView(
            children: [for (final item in items) ListTile(title: Text(item.title ?? ''))],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add'),
        onPressed: _add,
        label: const Text('Add'),
      ),
    );
  }
}
