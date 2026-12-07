import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_scope.dart';
import '../../app/router.dart';
import '../../data/db/app_database.dart';
import '../../domain/quick_add.dart' show formatDate;
import '../components/components.dart';
import '../shell.dart';

/// The notes, or the notes with one tag. It has the daily note button.
class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key, this.tag, this.createNew = false});

  final String? tag;

  /// Makes a new note and opens it in the editor.
  final bool createNew;

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  Stream<List<NoteRow>>? _notes;
  String? _tag;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_notes != null && _tag == widget.tag) return;
    final s = AppScope.of(context);
    _tag = widget.tag;
    _notes = widget.tag == null
        ? s.notes.watchNotes()
        : s.notes.watchTag(widget.tag!);
    if (widget.createNew)
      WidgetsBinding.instance.addPostFrameCallback((_) => _newNote());
  }

  @override
  void didUpdateWidget(NotesScreen old) {
    super.didUpdateWidget(old);
    if (old.tag != widget.tag) didChangeDependencies();
  }

  Future<String?> _inboxId() async {
    final lists = await AppScope.of(context).lists.watchLists().first;
    return lists.where((l) => l.isInbox).firstOrNull?.id ??
        lists.firstOrNull?.id;
  }

  Future<void> _todaysNote() async {
    final s = AppScope.of(context);
    final inbox = await _inboxId();
    if (inbox == null) return;
    final id = await s.notes.dailyNote(formatDate(s.now()), inbox);
    if (mounted) context.go(Routes.note(id));
  }

  Future<void> _newNote() async {
    final s = AppScope.of(context);
    final inbox = await _inboxId();
    if (inbox == null) return;
    final id = await s.notes.create(listId: inbox, title: 'Untitled');
    if (mounted) context.go('${Routes.note(id)}?edit=1');
  }

  @override
  Widget build(BuildContext context) {
    final tag = widget.tag;
    return TgPage(
      TgPageProps(
        title: tag == null ? 'Notes' : 'Notes with #$tag',
        header: const PhoneSyncLabel(),
        actions: [
          TgButton(
            TgButtonProps(
              label: "Today's note",
              semanticsLabel: "Today's note",
              variant: TgButtonVariant.secondary,
              onPressed: _todaysNote,
            ),
          ),
          const SizedBox(width: 8),
          TgButton(
            TgButtonProps(
              label: '+ Note',
              semanticsLabel: 'New note',
              onPressed: _newNote,
            ),
          ),
        ],
        maxWidth: isPhone(context) ? null : 680,
        body: StreamBuilder<List<NoteRow>>(
          stream: _notes,
          builder: (context, snap) {
            final notes = snap.data ?? const <NoteRow>[];
            if (notes.isEmpty && snap.hasData)
              return const TgEmpty(TgEmptyProps(message: 'No notes yet'));
            final list = ListView(
              children: [
                for (final n in notes)
                  TgItemRow(
                    TgItemRowProps(
                      title: n.title,
                      subtitle: n.bodyMd
                          .split('\n')
                          .where((l) => l.trim().isNotEmpty)
                          .firstOrNull,
                      semanticsLabel: 'Open ${n.title}',
                      onTap: () => context.go(Routes.note(n.id)),
                    ),
                  ),
              ],
            );
            if (isPhone(context)) return list;
            return Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
              child: TgPanel(TgPanelProps(child: list)),
            );
          },
        ),
      ),
    );
  }
}
