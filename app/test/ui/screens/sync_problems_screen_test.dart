import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/sync/upload_problems.dart';

import '../harness.dart';

void main() {
  Future<Harness> seeded() async {
    final h = await Harness.create();
    h.tasks.rows.add(task('t1', 'Buy milk', list: 'us'));
    h.problems.problems.addAll(const [
      UploadProblem(
        id: 'p1',
        tableName: 'tasks',
        rowId: 't1',
        op: 'PATCH',
        data: '{"title":"Buy milk","assignee_id":"x"}',
        code: 'invalid_assignee',
        message: 'the assignee is not a member of the list',
      ),
      UploadProblem(
        id: 'p2',
        tableName: 'lists',
        rowId: 'l9',
        op: 'PUT',
        data: '{"name":"Secret"}',
        code: 'forbidden',
        message: 'the user is not a member of the list',
      ),
    ]);
    return h;
  }

  testWidgets(
    'each problem shows the table, the title and a message from its code',
    (tester) async {
      final h = await seeded();
      await h.pump(tester, location: '/sync-problems');
      expect(find.text('Buy milk'), findsOneWidget);
      expect(
        find.text('Task · The assignee is not a member of the list.'),
        findsOneWidget,
      );
      expect(find.text('Secret'), findsOneWidget);
      expect(
        find.text('List · You are not a member of this list.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Edit and retry opens the item and removes the problem after save',
    (tester) async {
      final h = await seeded();
      await h.pump(tester, location: '/sync-problems');
      await tester.tap(find.bySemanticsLabel('Edit and retry Buy milk'));
      await tester.pumpAndSettle();
      expect(h.problems.problems, hasLength(2));
      await tester.tap(find.bySemanticsLabel('Save task'));
      await tester.pumpAndSettle();
      expect(h.problems.problems.map((p) => p.id), ['p2']);
      expect(h.tasks.updates, hasLength(1));
    },
  );

  testWidgets('Discard removes the problem', (tester) async {
    final h = await seeded();
    await h.pump(tester, location: '/sync-problems');
    await tester.tap(find.bySemanticsLabel('Discard Secret'));
    await tester.pumpAndSettle();
    expect(h.problems.problems.map((p) => p.id), ['p1']);
  });
}
