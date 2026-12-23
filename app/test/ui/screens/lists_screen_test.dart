import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:todo_grande/data/repos/lists_repo.dart';

import '../harness.dart';

void main() {
  testWidgets('create, rename and delete a list, and Inbox has no delete', (
    tester,
  ) async {
    final h = await Harness.create();
    await h.pump(tester, height: 1600, location: '/lists');
    expect(find.bySemanticsLabel('Delete Inbox'), findsNothing);

    await tester.enterText(find.widgetWithText(TextField, 'New list'), 'Trip');
    await tester.tap(find.bySemanticsLabel('Create list'));
    await tester.pumpAndSettle();
    expect(h.lists.lists.map((l) => l.name), contains('Trip'));

    await tester.tap(find.bySemanticsLabel('Rename Trip'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Holiday');
    await tester.tap(find.bySemanticsLabel('Save name'));
    await tester.pumpAndSettle();
    expect(h.lists.lists.map((l) => l.name), contains('Holiday'));

    await tester.tap(find.bySemanticsLabel('Delete Holiday'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this list?'), findsOneWidget);
    expect(find.textContaining('and all its tasks and notes'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Confirm delete'));
    await tester.pumpAndSettle();
    expect(h.lists.lists.map((l) => l.name), isNot(contains('Holiday')));
  });

  testWidgets('Share shows the invite code with Copy', (tester) async {
    final copied = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
    final h = await Harness.create();
    await h.pump(tester, height: 1600, location: '/lists');
    await tester.tap(find.bySemanticsLabel('Share Us'));
    await tester.pumpAndSettle();
    expect(h.listsApi.calls, ['invite us']);
    expect(find.text('ABCD-1234'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Copy code'));
    await tester.pumpAndSettle();
    expect(copied, ['ABCD-1234']);
  });

  testWidgets('Share right after create waits for the list upload', (
    tester,
  ) async {
    final h = await Harness.create();
    h.listsApi.inviteNotFound = 2;
    await h.pump(tester, height: 1600, location: '/lists');
    await tester.tap(find.bySemanticsLabel('Share Us'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(h.listsApi.calls, ['invite us', 'invite us', 'invite us']);
    expect(find.text('ABCD-1234'), findsOneWidget);
  });

  for (final (code, message) in [
    ('invite_used', 'This code was already used.'),
    ('invite_expired', 'This code expired. Ask for a new one.'),
  ]) {
    testWidgets('join with $code shows the error', (tester) async {
      final h = await Harness.create();
      h.listsApi.joinError = code;
      await h.pump(tester, height: 1600, location: '/lists');
      await tester.enterText(
        find.widgetWithText(TextField, 'Invite code'),
        'ABCD-1234',
      );
      await tester.tap(find.bySemanticsLabel('Join a list'));
      await tester.pumpAndSettle();
      expect(h.listsApi.calls, ['join ABCD-1234']);
      expect(find.text(message), findsOneWidget);
    });
  }

  testWidgets('the owner sees Remove and a member sees Leave', (tester) async {
    final h = await Harness.create();
    await h.pump(tester, height: 1600, location: '/lists');
    await tester.tap(find.bySemanticsLabel('Remove Maria'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Confirm remove'));
    await tester.pumpAndSettle();
    expect(h.listsApi.calls, ['remove us $partner']);
    expect(find.bySemanticsLabel('Leave Us'), findsNothing);

    h.lists.members['us'] = const [
      Member(userId: partner, role: 'owner', name: 'Maria'),
      Member(userId: me, role: 'member', name: 'Kaloyan'),
    ];
    h.lists.changed();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Remove Maria'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Leave Us'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Confirm leave'));
    await tester.pumpAndSettle();
    expect(h.listsApi.calls.last, 'remove us $me');
  });
}
