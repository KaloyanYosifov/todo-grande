/// Reads links, tags and task lines from the markdown of a note. It follows
/// the server parser (api/internal/notes/parse.go), so that both agree.
class ParsedNote {
  const ParsedNote({
    required this.links,
    required this.tags,
    required this.taskIds,
  });

  final List<String> links;
  final List<String> tags;
  final List<String> taskIds;
}

final linkRe = RegExp(r'\[\[([^\]\n]+)\]\]');
final tagRe = RegExp(r'(^|\s)#([\p{L}\p{N}_-]+)', unicode: true);
final taskLineRe = RegExp(r'^\s*- \[( |x)\] .* \^t-([0-9a-f-]{36})\s*$');
final _inlineRe = RegExp('`[^`\n]*`');

bool isFence(String line) {
  final t = line.trim();
  return t.startsWith('```') || t.startsWith('~~~');
}

ParsedNote parseNote(String body) {
  final links = <String>[];
  final tags = <String>[];
  final tasks = <String>[];
  void add(List<String> list, String v) {
    if (!list.contains(v)) list.add(v);
  }

  var inFence = false;
  for (final line in body.split('\n')) {
    if (isFence(line)) {
      inFence = !inFence;
      continue;
    }
    if (inFence) continue;
    final task = taskLineRe.firstMatch(line);
    if (task != null) add(tasks, task[2]!);
    final text = line.replaceAll(_inlineRe, ' ');
    for (final m in linkRe.allMatches(text)) {
      final title = m[1]!.trim();
      if (title.isNotEmpty) add(links, title);
    }
    for (final m in tagRe.allMatches(text)) {
      add(tags, m[2]!);
    }
  }
  return ParsedNote(links: links, tags: tags, taskIds: tasks);
}

enum SegmentKind { text, link, tag, code }

class Segment {
  const Segment(this.kind, this.text);

  final SegmentKind kind;
  final String text;
}

/// Splits one line into plain text, `[[links]]`, `#tags` and inline code.
List<Segment> lineSegments(String line) {
  // Inline code has no links or tags, as in [parseNote].
  final code = [for (final m in _inlineRe.allMatches(line)) (m.start, m.end)];
  bool inCode(int at) => code.any((c) => at >= c.$1 && at < c.$2);
  final marks = <(int, int, Segment)>[
    for (final (start, end) in code)
      (
        start,
        end,
        Segment(SegmentKind.code, line.substring(start + 1, end - 1)),
      ),
  ];
  for (final m in linkRe.allMatches(line)) {
    final title = m[1]!.trim();
    if (title.isNotEmpty && !inCode(m.start)) {
      marks.add((m.start, m.end, Segment(SegmentKind.link, title)));
    }
  }
  for (final m in tagRe.allMatches(line)) {
    final start = m.start + m[1]!.length;
    if (inCode(start)) continue;
    if (marks.any((k) => start >= k.$1 && start < k.$2)) continue;
    marks.add((start, m.end, Segment(SegmentKind.tag, m[2]!)));
  }
  marks.sort((a, b) => a.$1.compareTo(b.$1));
  final out = <Segment>[];
  var at = 0;
  for (final (start, end, seg) in marks) {
    if (start > at) {
      out.add(Segment(SegmentKind.text, line.substring(at, start)));
    }
    out.add(seg);
    at = end;
  }
  if (at < line.length) out.add(Segment(SegmentKind.text, line.substring(at)));
  return out;
}

/// A checkbox line: `- [ ] title` with an optional ` ^t-<id>`.
class TaskLine {
  const TaskLine({
    required this.indent,
    required this.done,
    required this.title,
    required this.id,
  });

  final String indent;
  final bool done;
  final String title;
  final String? id;

  String format() =>
      '$indent- [${done ? 'x' : ' '}] $title${id == null ? '' : ' ^t-$id'}';
}

final _checkboxRe = RegExp(r'^(\s*)- \[( |x)\] (.*?)\s*$');
final _idRe = RegExp(r'^(.*?)\s+\^t-([0-9a-f-]{36})$');

TaskLine? parseTaskLine(String line) {
  final m = _checkboxRe.firstMatch(line);
  if (m == null) return null;
  var title = m[3]!;
  String? id;
  final withId = _idRe.firstMatch(title);
  if (withId != null) {
    title = withId[1]!;
    id = withId[2];
  }
  if (title.trim().isEmpty) return null;
  return TaskLine(
    indent: m[1]!,
    done: m[2] == 'x',
    title: title.trim(),
    id: id,
  );
}
