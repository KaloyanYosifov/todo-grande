import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/ui/widgets/watch.dart';

void main() {
  testWidgets('Watch makes the stream once, and again when the inputs change', (
    tester,
  ) async {
    var made = 0;
    Stream<String> watch(String id) {
      made++;
      return Stream.value(id);
    }

    Widget app(String id, int rebuild) => Directionality(
      textDirection: TextDirection.ltr,
      child: Watch<String>(
        stream: () => watch(id),
        inputs: [id],
        builder: (_, snap) => Text('${snap.data} $rebuild'),
      ),
    );

    await tester.pumpWidget(app('a', 1));
    await tester.pumpWidget(app('a', 2));
    await tester.pump();
    expect(find.text('a 2'), findsOneWidget);
    expect(made, 1);

    await tester.pumpWidget(app('b', 3));
    await tester.pump();
    expect(find.text('b 3'), findsOneWidget);
    expect(made, 2);
  });
}
