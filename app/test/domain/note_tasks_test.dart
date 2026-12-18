import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/domain/note_tasks.dart';

void main() {
  const a = '11111111-1111-4111-8111-111111111111';
  const b = '22222222-2222-4222-8222-222222222222';
  String newId() => a;

  test('a new line gets an id and gives one create action', () {
    final r = syncNoteTasks('# Trip\n- [ ] Buy tickets', const [], newId);
    expect(r.body, '# Trip\n- [ ] Buy tickets ^t-$a');
    expect(r.actions, [
      const NoteTaskAction.create(a, 'Buy tickets', done: false),
    ]);
  });

  test('a changed text gives update title', () {
    final r = syncNoteTasks('- [ ] Buy train tickets ^t-$a', const [
      NoteTask(id: a, title: 'Buy tickets', done: false),
    ], newId);
    expect(r.actions, [
      const NoteTaskAction.updateTitle(a, 'Buy train tickets'),
    ]);
  });

  test('a ticked line marks done, and the reverse marks not done', () {
    final done = syncNoteTasks('- [x] Buy tickets ^t-$a', const [
      NoteTask(id: a, title: 'Buy tickets', done: false),
    ], newId);
    expect(done.actions, [const NoteTaskAction.setDone(a, true)]);
    final undone = syncNoteTasks('- [ ] Buy tickets ^t-$a', const [
      NoteTask(id: a, title: 'Buy tickets', done: true),
    ], newId);
    expect(undone.actions, [const NoteTaskAction.setDone(a, false)]);
  });

  test('a removed line unlinks the task and does not delete it', () {
    final r = syncNoteTasks('nothing here', const [
      NoteTask(id: a, title: 'Buy tickets', done: false),
    ], newId);
    expect(r.actions, [const NoteTaskAction.unlink(a)]);
  });

  test('a line whose task was deleted becomes plain text', () {
    final r = syncNoteTasks('- [ ] Buy tickets ^t-$b\nnext', const [], newId);
    expect(r.body, 'Buy tickets\nnext');
    expect(r.actions, isEmpty);
  });

  test('saving twice gives no second create', () {
    final first = syncNoteTasks('- [ ] Buy tickets', const [], newId);
    final second = syncNoteTasks(first.body, const [
      NoteTask(id: a, title: 'Buy tickets', done: false),
    ], newId);
    expect(second.body, first.body);
    expect(second.actions, isEmpty);
  });

  test('refreshTaskLines writes the task state into the body', () {
    final body = refreshTaskLines('- [ ] Buy tickets ^t-$a', const [
      NoteTask(id: a, title: 'Buy train tickets', done: true),
    ]);
    expect(body, '- [x] Buy train tickets ^t-$a');
  });

  test('refreshTaskLines leaves a code block as it is', () {
    final code = '```\n- [ ] Buy tickets ^t-$a\n```';
    final body = refreshTaskLines(code, const [
      NoteTask(id: a, title: 'Buy train tickets', done: true),
    ]);
    expect(body, code);
  });
}
