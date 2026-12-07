import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../app/app_scope.dart';
import '../../app/router.dart';
import '../../data/db/app_database.dart';
import '../../data/repos/lists_repo.dart';
import '../../data/repos/notes_repo.dart';
import '../../data/repos/tasks_repo.dart';
import '../../domain/markdown.dart' show parseNote;
import '../../domain/note_tasks.dart';
import '../../domain/quick_add.dart' show formatDate;
import '../components/components.dart';
import '../shell.dart';
import '../widgets/note_editor.dart';
import '../widgets/note_view.dart';
import 'task_sheet.dart' show confirm;

/// One note: the view with live task lines, the editor, the conflict alert
/// and the backlinks.
class NoteScreen extends StatefulWidget {
  const NoteScreen({super.key, required this.noteId, this.edit = false});

  final String noteId;
  final bool edit;

  @override
  State<NoteScreen> createState() => _NoteScreenState();
}

class _NoteScreenState extends State<NoteScreen> {
  late bool _editing = widget.edit;
  String? _editBody;

  /// The note as it was when the edit started. The save sends its version, so
  /// that the server turns an edit over a newer version into a conflict copy.
  NoteRow? _editStart;
  String? _error;
  Stream<NoteRow?>? _note;
  Stream<List<TaskRow>>? _tasks;
  Stream<List<NoteConflictRow>>? _conflicts;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _subscribe();
  }

  @override
  void didUpdateWidget(NoteScreen old) {
    super.didUpdateWidget(old);
    if (old.noteId != widget.noteId) {
      _note = null;
      _editing = widget.edit;
      _editStart = null;
      _subscribe();
    }
  }

  void _subscribe() {
    if (_note != null) return;
    final s = AppScope.of(context);
    _note = s.notes.watchNote(widget.noteId);
    _tasks = s.tasks.watchByNote(widget.noteId);
    _conflicts = s.notes.watchConflicts(widget.noteId);
  }

  List<NoteTask> _noteTasks(List<TaskRow> rows) => [
    for (final t in rows)
      NoteTask(id: t.id, title: t.title, done: t.doneAt != null),
  ];

  Future<void> _startEdit(NoteRow note) async {
    final tasks = await AppScope.of(context).tasks.byNote(note.id);
    setState(() {
      _editBody = refreshTaskLines(note.bodyMd, _noteTasks(tasks));
      _editStart = note;
      _editing = true;
    });
  }

  Future<void> _save(NoteRow note, String title, String body) async {
    final s = AppScope.of(context);
    final existing = _noteTasks(await s.tasks.byNote(note.id));
    final result = syncNoteTasks(body, existing, () => const Uuid().v4());
    for (final a in result.actions) {
      switch (a.kind) {
        case NoteTaskActionKind.create:
          await s.tasks.create(
            // A new task line lands in Today.
            TaskDraft(
              listId: note.listId,
              title: a.title!,
              noteId: note.id,
              date: formatDate(s.now()),
            ),
            id: a.id,
          );
          if (a.done) await s.tasks.setDone(a.id, true);
        case NoteTaskActionKind.updateTitle:
          await s.tasks.update(
            a.id,
            TasksTableCompanion(title: Value(a.title!)),
          );
        case NoteTaskActionKind.setDone:
          await s.tasks.setDone(a.id, a.done);
        case NoteTaskActionKind.unlink:
          await s.tasks.update(
            a.id,
            const TasksTableCompanion(noteId: Value(null)),
          );
      }
    }
    await s.notes.save(
      note.id,
      body: result.body,
      baseVersion: note.version,
      title: title == note.title ? null : title,
    );
    if (mounted) {
      setState(() {
        _editing = false;
        _editStart = null;
      });
    }
  }

  Future<void> _openLink(NoteRow from, String title) async {
    final s = AppScope.of(context);
    final target = await s.notes.byTitle(title);
    if (!mounted) return;
    if (target != null) {
      context.go(Routes.note(target.id));
      return;
    }
    if (!await confirm(
      context,
      'No note "$title" yet.',
      action: 'Create note',
      semanticsLabel: 'Create note',
    ))
      return;
    final id = await s.notes.create(listId: from.listId, title: title);
    if (mounted) context.go(Routes.note(id));
  }

  Future<void> _resolve(
    NoteRow note,
    NoteConflictRow c, {
    required bool keepMine,
  }) async {
    try {
      await AppScope.of(context).notesApi
          .resolveConflict(note.id, c.id, keepMine: keepMine);
      if (mounted) setState(() => _error = null);
    } on Object {
      if (mounted)
        setState(() => _error = 'The server cannot be reached. Try again.');
    }
  }

  Future<void> _compare(NoteRow note, NoteConflictRow c) => showDialog<void>(
    context: context,
    builder: (dialog) => Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: TgSheet(
        TgSheetProps(
          title: 'Compare',
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const TgBadge(TgBadgeProps(text: 'Theirs (now)')),
                Text(note.bodyMd),
                const SizedBox(height: 12),
                const TgBadge(TgBadgeProps(text: 'Mine', tone: TgTone.warning)),
                Text(c.bodyMd),
              ],
            ),
          ),
          actions: [
            TgButton(
              TgButtonProps(
                label: 'Close',
                semanticsLabel: 'Close',
                onPressed: () => Navigator.of(dialog).pop(),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _conflictAlert(NoteRow note, NoteConflictRow c) => TgAlert(
    TgAlertProps(
      message: 'Edited in 2 places',
      tone: TgTone.warning,
      actions: [
        TgButton(
          TgButtonProps(
            label: 'Compare',
            semanticsLabel: 'Compare',
            variant: TgButtonVariant.text,
            onPressed: () => _compare(note, c),
          ),
        ),
        TgButton(
          TgButtonProps(
            label: 'Keep mine',
            semanticsLabel: 'Keep mine',
            variant: TgButtonVariant.secondary,
            onPressed: () => _resolve(note, c, keepMine: true),
          ),
        ),
        TgButton(
          TgButtonProps(
            label: 'Keep theirs',
            semanticsLabel: 'Keep theirs',
            variant: TgButtonVariant.secondary,
            onPressed: () => _resolve(note, c, keepMine: false),
          ),
        ),
      ],
    ),
  );

  Widget _backlinks(AppServices s, NoteRow note) =>
      StreamBuilder<List<Backlink>>(
        stream: s.notes.watchBacklinks(note),
        builder: (context, snap) {
          final links = snap.data ?? const <Backlink>[];
          if (links.isEmpty) return const SizedBox.shrink();
          return TgGroup(
            TgGroupProps(
              title: 'Backlinks (${links.length})',
              children: [
                for (final b in links)
                  TgItemRow(
                    TgItemRowProps(
                      title: b.title,
                      subtitle: b.quote,
                      semanticsLabel: 'Open ${b.title}',
                      onTap: () => context.go(Routes.note(b.noteId)),
                    ),
                  ),
              ],
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return StreamBuilder<NoteRow?>(
      stream: _note,
      builder: (context, noteSnap) {
        final note = noteSnap.data;
        if (note == null) {
          return TgPage(
            TgPageProps(
              title: 'Note',
              body: noteSnap.connectionState == ConnectionState.waiting
                  ? const SizedBox.shrink()
                  : const TgEmpty(
                      TgEmptyProps(message: 'This note does not exist.'),
                    ),
            ),
          );
        }
        if (_editing) _editStart ??= note;
        return StreamBuilder<List<Member>>(
          stream: s.lists.watchMembers(note.listId),
          builder: (context, membersSnap) {
            final names = {
              for (final m in membersSnap.data ?? const <Member>[])
                m.userId: m.name,
            };
            return StreamBuilder<List<TaskRow>>(
              stream: _tasks,
              builder: (context, tasksSnap) {
                final tasks = {
                  for (final t in tasksSnap.data ?? const <TaskRow>[]) t.id: t,
                };
                final phone = isPhone(context);
                final body = ListView(
                  children: [
                    if (_error != null)
                      TgAlert(
                        TgAlertProps(message: _error!, tone: TgTone.danger),
                      ),
                    StreamBuilder<List<NoteConflictRow>>(
                      stream: _conflicts,
                      builder: (context, c) => Column(
                        children: [
                          for (final row in c.data ?? const <NoteConflictRow>[])
                            _conflictAlert(note, row),
                        ],
                      ),
                    ),
                    if (_editing)
                      // A synced change of the note keeps the editor and the typed text.
                      NoteEditor(
                        key: ValueKey('editor-${note.id}'),
                        title: note.title,
                        body: _editBody ?? note.bodyMd,
                        onSave: (title, body) =>
                            _save(_editStart ?? note, title, body),
                        onCancel: () => setState(() {
                          _editing = false;
                          _editStart = null;
                          _editBody = null;
                        }),
                      )
                    else if (note.bodyMd.trim().isEmpty)
                      const TgEmpty(
                        TgEmptyProps(message: 'This note is empty.'),
                      )
                    else
                      NoteView(
                        now: s.now(),
                        body: note.bodyMd,
                        tasks: tasks,
                        memberNames: names,
                        onToggle: (id, done) => s.tasks.setDone(id, done),
                        onLink: (title) => _openLink(note, title),
                        onTag: (tag) => context.go(
                          '${Routes.notes}?tag=${Uri.encodeQueryComponent(tag)}',
                        ),
                      ),
                    _backlinks(s, note),
                  ],
                );
                return TgPage(
                  TgPageProps(
                    title: note.title,
                    header: const PhoneSyncLabel(),
                    maxWidth: phone ? null : 680,
                    navigation: [
                      StreamBuilder<List<ListRow>>(
                        stream: s.lists.watchLists(),
                        builder: (context, lists) {
                          final list = (lists.data ?? const <ListRow>[])
                              .where((l) => l.id == note.listId)
                              .firstOrNull;
                          return list == null
                              ? const SizedBox.shrink()
                              : TgBadge(TgBadgeProps(text: list.name));
                        },
                      ),
                      for (final tag in parseNote(note.bodyMd).tags)
                        TgBadge(TgBadgeProps(text: '#$tag')),
                    ],
                    actions: [
                      if (!_editing)
                        TgButton(
                          TgButtonProps(
                            label: 'Edit',
                            semanticsLabel: 'Edit note',
                            variant: TgButtonVariant.text,
                            onPressed: () => _startEdit(note),
                          ),
                        ),
                    ],
                    body: phone
                        ? body
                        : Padding(
                            padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                            child: TgPanel(TgPanelProps(child: body)),
                          ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}
