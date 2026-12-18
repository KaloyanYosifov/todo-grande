import 'package:flutter/material.dart';

import '../../data/repos/notes_repo.dart' show untitledNote;
import '../components/components.dart';

/// Edits the title and the markdown of a note.
class NoteEditor extends StatefulWidget {
  const NoteEditor({
    super.key,
    required this.title,
    required this.body,
    required this.onSave,
    required this.onCancel,
  });

  final String title;
  final String body;
  final Future<void> Function(String title, String body) onSave;
  final VoidCallback onCancel;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  // A new note opens with an empty title, so that typing does not add to
  // "Untitled". An empty title keeps the old one on save.
  late final _title = TextEditingController(
    text: widget.title == untitledNote ? '' : widget.title,
  );
  late final _body = TextEditingController(text: widget.body);
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.onSave(
        _title.text.trim().isEmpty ? widget.title : _title.text.trim(),
        _body.text,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TgTextField(
          TgTextFieldProps(
            label: 'Note title',
            hint: untitledNote,
            controller: _title,
          ),
        ),
        const SizedBox(height: 8),
        TgTextField(
          key: const ValueKey('note-editor'),
          TgTextFieldProps(
            label: 'Text',
            controller: _body,
            maxLines: null,
            keyboardType: TextInputType.multiline,
            hint: '- [ ] a task line becomes a task',
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TgButton(
              TgButtonProps(
                label: 'Cancel',
                semanticsLabel: 'Cancel edit',
                variant: TgButtonVariant.text,
                onPressed: _saving ? null : widget.onCancel,
              ),
            ),
            const SizedBox(width: 8),
            TgButton(
              TgButtonProps(
                label: 'Save',
                semanticsLabel: 'Save note',
                onPressed: _saving ? null : _save,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}
