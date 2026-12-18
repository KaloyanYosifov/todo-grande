import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/db/app_database.dart';
import 'package:todo_grande/data/repos/notes_repo.dart' show untitledNote;

import '../harness.dart';

const t1 = '11111111-1111-4111-8111-111111111111';

Future<Harness> seeded({bool conflict = false}) async {
  final h = await Harness.create();
  h.notes.notes.addAll([
    NoteRow(
      id: 'n1',
      listId: 'us',
      title: 'Trip',
      version: 3,
      bodyMd:
          '# Trip\n- [ ] Buy tickets ^t-$t1\nsee [[Gift list]] and [[Hotel]] #travel',
    ),
    const NoteRow(
      id: 'n2',
      listId: 'us',
      title: 'Gift list',
      version: 1,
      bodyMd: 'socks',
    ),
    const NoteRow(
      id: 'n3',
      listId: 'us',
      title: 'Plans',
      version: 1,
      bodyMd: 'first\nread [[Trip]] soon',
    ),
  ]);
  h.notes.links.add(
    const NoteLinkRow(
      id: 'l1',
      noteId: 'n3',
      listId: 'us',
      toTitle: 'Trip',
      toNoteId: 'n1',
    ),
  );
  h.notes.tags.add(
    const NoteTagRow(id: 'g1', noteId: 'n1', listId: 'us', tag: 'travel'),
  );
  h.tasks.rows.add(
    task(
      t1,
      'Buy tickets',
      list: 'us',
      date: '2026-12-11',
      noteId: 'n1',
      assignee: partner,
    ),
  );
  if (conflict) {
    h.notes.conflicts.add(
      const NoteConflictRow(
        id: 'c1',
        noteId: 'n1',
        listId: 'us',
        bodyMd: 'my offline edit',
        authorId: partner,
      ),
    );
  }
  return h;
}

void main() {
  testWidgets(
    'task lines are live checkboxes with date and assignee, and a tap toggles the task',
    (tester) async {
      final h = await seeded();
      await h.pump(tester, location: '/notes/n1');
      expect(find.textContaining('Buy tickets'), findsOneWidget);
      expect(find.textContaining('Fri 11 Dec · Maria'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Done: Buy tickets'));
      await tester.pumpAndSettle();
      expect(h.tasks.rows.single.doneAt, isNotNull);
    },
  );

  testWidgets('a link opens the note, or offers Create note', (tester) async {
    final h = await seeded();
    await h.pump(tester, location: '/notes/n1');
    await tester.tap(find.text('Gift list').last);
    await tester.pumpAndSettle();
    expect(find.text('socks'), findsOneWidget);

    await h.pump(tester, location: '/notes/n1');
    await tester.tap(find.text('Hotel'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Create note'));
    await tester.pumpAndSettle();
    expect(h.notes.notes.where((n) => n.title == 'Hotel'), hasLength(1));
  });

  testWidgets('a tag opens the tag filter', (tester) async {
    final h = await seeded();
    await h.pump(tester, location: '/notes/n1');
    await tester.tap(find.text('#travel').last);
    await tester.pumpAndSettle();
    expect(find.text('Notes with #travel'), findsOneWidget);
    expect(find.bySemanticsLabel('Open Trip'), findsOneWidget);
    expect(find.bySemanticsLabel('Open Plans'), findsNothing);
  });

  testWidgets('the backlinks list the notes that link here, with a quote', (
    tester,
  ) async {
    final h = await seeded();
    await h.pump(tester, location: '/notes/n1');
    expect(find.text('Backlinks (1)'), findsOneWidget);
    expect(find.bySemanticsLabel('Open Plans'), findsOneWidget);
    expect(find.text('read [[Trip]] soon'), findsOneWidget);
  });

  testWidgets('a conflict shows Compare, Keep mine and Keep theirs', (
    tester,
  ) async {
    final h = await seeded(conflict: true);
    await h.pump(tester, location: '/notes/n1');
    expect(find.text('Edited in 2 places'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Compare'));
    await tester.pumpAndSettle();
    expect(find.text('my offline edit'), findsOneWidget);
    expect(find.textContaining('see [[Gift list]]'), findsWidgets);
    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Keep mine'));
    await tester.pumpAndSettle();
    expect(h.notesApi.resolved.last, ('n1', 'c1', true));
    await tester.tap(find.bySemanticsLabel('Keep theirs'));
    await tester.pumpAndSettle();
    expect(h.notesApi.resolved.last, ('n1', 'c1', false));
  });

  testWidgets(
    'the editor sends base_version with each save and links new task lines',
    (tester) async {
      final h = await seeded();
      await h.pump(tester, location: '/notes/n1');
      await tester.tap(find.bySemanticsLabel('Edit note'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('note-editor'));
      await tester.enterText(
        field,
        '# Trip\n- [ ] Buy tickets ^t-$t1\n- [ ] Pack bags',
      );
      await tester.tap(find.bySemanticsLabel('Save note'));
      await tester.pumpAndSettle();
      expect(h.notes.saves.single.baseVersion, 3);
      expect(h.notes.saves.single.body, contains('- [ ] Pack bags ^t-'));
      expect(h.tasks.created.single.title, 'Pack bags');
      expect(h.tasks.created.single.noteId, 'n1');
      expect(h.tasks.created.single.date, '2026-12-06');

      await tester.tap(find.bySemanticsLabel('Edit note'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Save note'));
      await tester.pumpAndSettle();
      expect(h.notes.saves.last.baseVersion, 4);
      expect(h.tasks.created, hasLength(1));
    },
  );

  testWidgets(
    'a synced change during an edit keeps the typed text and the start version',
    (tester) async {
      final h = await seeded();
      await h.pump(tester, location: '/notes/n1');
      await tester.tap(find.bySemanticsLabel('Edit note'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Note title'),
        'Big trip',
      );
      await tester.enterText(
        find.byKey(const ValueKey('note-editor')),
        'my text',
      );

      h.notes.notes[0] = h.notes.notes[0].copyWith(
        version: const Value(4),
        bodyMd: 'their text',
      );
      h.notes.changed();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Big trip'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Save note'));
      await tester.pumpAndSettle();
      expect(h.notes.saves.single.baseVersion, 3);
      expect(h.notes.saves.single.body, 'my text');
    },
  );

  testWidgets('a new note opens with an empty title field', (tester) async {
    final h = await seeded();
    h.notes.notes[0] = h.notes.notes[0].copyWith(title: untitledNote);
    await h.pump(tester, location: '/notes/n1');
    await tester.tap(find.bySemanticsLabel('Edit note'));
    await tester.pumpAndSettle();
    final title = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Note title'),
    );
    expect(title.controller!.text, '');
    await tester.tap(find.bySemanticsLabel('Save note'));
    await tester.pumpAndSettle();
    expect(h.notes.notes[0].title, untitledNote);
  });

  testWidgets('Cancel leaves the editor and saves nothing', (tester) async {
    final h = await seeded();
    await h.pump(tester, location: '/notes/n1');
    await tester.tap(find.bySemanticsLabel('Edit note'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('note-editor')), 'draft');
    await tester.tap(find.bySemanticsLabel('Cancel edit'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('note-editor')), findsNothing);
    expect(find.textContaining('Buy tickets'), findsOneWidget);
    expect(h.notes.saves, isEmpty);
  });

  testWidgets("Today's note opens the daily note", (tester) async {
    final h = await seeded();
    await h.pump(tester, location: '/notes');
    await tester.tap(find.bySemanticsLabel("Today's note"));
    await tester.pumpAndSettle();
    expect(
      h.notes.notes.where((n) => n.dailyDate == '2026-12-06').single.title,
      'Daily: 2026-12-06',
    );
    expect(find.text('Daily: 2026-12-06'), findsWidgets);
  });
}
