// Run through tool/run_integration.sh. The script reads the SPIKE_* lines
// that this test prints and answers with psql on the host.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:spike_app/connector.dart';
import 'package:spike_app/main.dart';

const run = String.fromEnvironment('SPIKE_RUN', defaultValue: 'local');

Future<Duration> pumpUntil(WidgetTester tester, bool Function() done, Duration timeout, String what) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > timeout) fail('timeout after $timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await tester.pump();
  }
  return watch.elapsed;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('psql insert shows, Add makes a Postgres row', (tester) async {
    final spike = await openSpike();
    await tester.pumpWidget(SpikeApp(spike: spike));

    await pumpUntil(tester, () => spike.ps.currentStatus.hasSynced == true, const Duration(seconds: 60), 'first sync');
    debugPrint('SPIKE_READY $userId psql-$run');

    // The script inserts "psql-<run>" with psql when it reads SPIKE_READY.
    final seen = await pumpUntil(
      tester,
      () => find.text('psql-$run').evaluate().isNotEmpty,
      const Duration(seconds: 10),
      'psql insert in the list',
    );
    debugPrint('SPIKE_SEEN ${seen.inMilliseconds}ms');

    await tester.tap(find.byKey(const Key('add')));
    await pumpUntil(
      tester,
      () => find.textContaining('Added ').evaluate().isNotEmpty,
      const Duration(seconds: 5),
      'Add row in the list',
    );
    final added = await spike.db.select(spike.db.items).get();
    final mine = added.where((i) => (i.title ?? '').startsWith('Added ')).toList();
    expect(mine, hasLength(1));
    debugPrint('SPIKE_ADDED ${mine.single.id}');

    // The script checks the row with psql and then inserts "confirmed-<id>".
    await pumpUntil(
      tester,
      () => find.text('confirmed-${mine.single.id}').evaluate().isNotEmpty,
      const Duration(seconds: 20),
      'psql confirmation of the Add row',
    );
    debugPrint('SPIKE_CONFIRMED');
    await spike.ps.disconnect();
  });
}
