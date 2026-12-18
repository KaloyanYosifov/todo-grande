import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/domain/markdown.dart';

/// The same cases as the server parser (api/internal/notes/parse_test.go).
void main() {
  const taskId = '8f2c1a3b-4d5e-4f60-8a71-92b3c4d5e6f7';
  final cases = <(String, String, List<String>, List<String>, List<String>)>[
    (
      'links',
      'see [[Trip to Plovdiv]] and [[Gift list]]',
      ['Trip to Plovdiv', 'Gift list'],
      [],
      [],
    ),
    (
      'tags without duplicates',
      '#travel #travel and #home-2',
      [],
      ['travel', 'home-2'],
      [],
    ),
    ('heading is no tag', '# Heading', [], [], []),
    ('inline code is no tag', '`#code`', [], [], []),
    ('task line', '- [ ] Buy tickets ^t-$taskId', [], [], [taskId]),
    ('empty link', '[[ ]]', [], [], []),
    ('link in fenced code', '```\nsee [[Hidden]]\n```', [], [], []),
  ];
  for (final (name, body, links, tags, tasks) in cases) {
    test(name, () {
      final p = parseNote(body);
      expect(p.links, links);
      expect(p.tags, tags);
      expect(p.taskIds, tasks);
    });
  }

  test('a line splits into text, link and tag segments', () {
    final segments = lineSegments('see [[Gift list]] for #travel now');
    expect(segments.map((s) => (s.kind, s.text)), [
      (SegmentKind.text, 'see '),
      (SegmentKind.link, 'Gift list'),
      (SegmentKind.text, ' for '),
      (SegmentKind.tag, 'travel'),
      (SegmentKind.text, ' now'),
    ]);
  });

  test('lineSegments keeps tags and links in inline code as code', () {
    final segments = lineSegments('run `git tag #v1 [[x]]` then #ship');
    expect(segments.map((s) => (s.kind, s.text)), [
      (SegmentKind.text, 'run '),
      (SegmentKind.code, 'git tag #v1 [[x]]'),
      (SegmentKind.text, ' then '),
      (SegmentKind.tag, 'ship'),
    ]);
  });

  test('a task line gives its state, title and id', () {
    final t = parseTaskLine('- [x] Buy tickets ^t-$taskId')!;
    expect(t.done, isTrue);
    expect(t.title, 'Buy tickets');
    expect(t.id, taskId);
    final n = parseTaskLine('  - [ ] New thing')!;
    expect(n.done, isFalse);
    expect(n.title, 'New thing');
    expect(n.id, isNull);
    expect(parseTaskLine('plain text'), isNull);
  });
}
