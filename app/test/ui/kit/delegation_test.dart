import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/ui/kit/tg_kit_scope.dart';

import 'fake_kit.dart';
import 'samples.dart';

void main() {
  for (final sample in samples()) {
    testWidgets('${sample.method} delegates to the kit with its props', (
      tester,
    ) async {
      final kit = FakeKit();
      await tester.pumpWidget(
        MaterialApp(
          home: TgKitScope(
            kit: kit,
            child: Material(child: sample.widget),
          ),
        ),
      );
      expect(kit.calls, hasLength(1));
      expect(kit.calls.single.$1, sample.method);
      expect(identical(kit.calls.single.$2, sample.props), isTrue);
    });
  }
}
