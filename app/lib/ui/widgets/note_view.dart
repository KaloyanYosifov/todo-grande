import 'package:flutter/material.dart';

import '../../data/db/app_database.dart';
import '../../domain/markdown.dart';
import '../components/components.dart';
import 'when_picker.dart' show describeWhen;

/// The font of code blocks and inline code.
const _mono = 'DroidSansMono';

/// A word with the spaces after it, or a run of spaces.
final _wordRe = RegExp(r'\S+\s*|\s+');

/// Shows a note: headings, text with `[[links]]` and `#tags`, and the task
/// lines as live checkboxes. The task record is the truth for each checkbox.
class NoteView extends StatelessWidget {
  const NoteView({
    super.key,
    required this.body,
    required this.tasks,
    required this.memberNames,
    required this.onToggle,
    required this.onLink,
    required this.onTag,
    required this.now,
  });

  final DateTime now;
  final String body;
  final Map<String, TaskRow> tasks;
  final Map<String, String> memberNames;
  final void Function(String taskId, bool done) onToggle;
  final ValueChanged<String> onLink;
  final ValueChanged<String> onTag;

  Widget _taskLine(BuildContext context, TaskRow t) {
    final details = [
      if (t.date != null) describeWhen(t.date, t.time, now),
      if (t.assigneeId != null) memberNames[t.assigneeId] ?? 'Someone',
    ].whereType<String>();
    return TgItemRow(
      TgItemRowProps(
        title: t.title,
        subtitle: details.isEmpty ? null : details.join(' · '),
        done: t.doneAt != null,
        inline: true,
        leading: TgCheckbox(
          TgCheckboxProps(
            value: t.doneAt != null,
            label: 'Done: ${t.title}',
            onChanged: (v) => onToggle(t.id, v),
          ),
        ),
      ),
    );
  }

  Widget _textLine(BuildContext context, String line) {
    final theme = Theme.of(context);
    final heading = RegExp(r'^(#{1,6}) (.*)$').firstMatch(line);
    if (heading != null) {
      final size = [22.0, 18.0, 16.0, 15.0, 15.0, 15.0][heading[1]!.length - 1];
      return Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 4),
        child: Semantics(
          header: true,
          child: Text(
            heading[2]!,
            style: TextStyle(fontSize: size, fontWeight: FontWeight.w600),
          ),
        ),
      );
    }
    final link = TextStyle(
      color: theme.colorScheme.tertiary,
      decoration: TextDecoration.underline,
    );
    return Wrap(
      children: [
        for (final s in lineSegments(line))
          ...switch (s.kind) {
            // One Text a word, so that the Wrap flows like a paragraph.
            SegmentKind.text => [
              for (final w in _wordRe.allMatches(s.text)) Text(w[0]!),
            ],
            SegmentKind.link => [
              Semantics(
                container: true,
                link: true,
                child: GestureDetector(
                  onTap: () => onLink(s.text),
                  child: Text(s.text, style: link),
                ),
              ),
            ],
            SegmentKind.code => [
              Text(
                s.text,
                style: TextStyle(
                  fontFamily: _mono,
                  backgroundColor: theme.colorScheme.onSurface.withValues(
                    alpha: 0.08,
                  ),
                ),
              ),
            ],
            SegmentKind.tag => [
              Semantics(
                container: true,
                link: true,
                child: GestureDetector(
                  onTap: () => onTag(s.text),
                  child: Text('#${s.text}', style: link),
                ),
              ),
            ],
          },
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    var inFence = false;
    for (final line in body.split('\n')) {
      if (isFence(line)) {
        inFence = !inFence;
        continue;
      }
      if (inFence) {
        children.add(Text(line, style: const TextStyle(fontFamily: _mono)));
        continue;
      }
      final t = parseTaskLine(line);
      final task = t?.id == null ? null : tasks[t!.id];
      if (task != null) {
        children.add(_taskLine(context, task));
      } else if (t != null) {
        children.add(Text(t.title));
      } else if (line.trim().isEmpty) {
        children.add(const SizedBox(height: 8));
      } else {
        children.add(_textLine(context, line));
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}
