import 'markdown.dart';

/// A task that a note line links to. The task record is the truth.
class NoteTask {
  const NoteTask({required this.id, required this.title, required this.done});

  final String id;
  final String title;
  final bool done;
}

enum NoteTaskActionKind { create, updateTitle, setDone, unlink }

/// A change to a task that a note save makes.
class NoteTaskAction {
  const NoteTaskAction.create(this.id, String this.title, {required this.done})
    : kind = NoteTaskActionKind.create;
  const NoteTaskAction.updateTitle(this.id, String this.title)
    : kind = NoteTaskActionKind.updateTitle,
      done = false;
  const NoteTaskAction.setDone(this.id, this.done)
    : kind = NoteTaskActionKind.setDone,
      title = null;
  const NoteTaskAction.unlink(this.id)
    : kind = NoteTaskActionKind.unlink,
      title = null,
      done = false;

  final NoteTaskActionKind kind;
  final String id;
  final String? title;
  final bool done;

  @override
  bool operator ==(Object other) =>
      other is NoteTaskAction &&
      other.kind == kind &&
      other.id == id &&
      other.title == title &&
      other.done == done;

  @override
  int get hashCode => Object.hash(kind, id, title, done);

  @override
  String toString() => 'NoteTaskAction($kind, $id, $title, $done)';
}

class NoteTasksResult {
  const NoteTasksResult(this.body, this.actions);

  final String body;
  final List<NoteTaskAction> actions;
}

/// Compares the checkbox lines of [body] with the tasks that link to the
/// note. A new line gets an id. A line whose task is gone becomes plain text.
/// A task with no line is unlinked, and never deleted.
NoteTasksResult syncNoteTasks(
  String body,
  List<NoteTask> existing,
  String Function() newId,
) {
  final byId = {for (final t in existing) t.id: t};
  final seen = <String>{};
  final actions = <NoteTaskAction>[];
  final out = <String>[];
  var inFence = false;
  for (final line in body.split('\n')) {
    if (isFence(line)) inFence = !inFence;
    final t = inFence ? null : parseTaskLine(line);
    if (t == null) {
      out.add(line);
      continue;
    }
    final id = t.id;
    if (id == null) {
      final created = newId();
      seen.add(created);
      actions.add(NoteTaskAction.create(created, t.title, done: t.done));
      out.add(
        TaskLine(
          indent: t.indent,
          done: t.done,
          title: t.title,
          id: created,
        ).format(),
      );
      continue;
    }
    final task = byId[id];
    if (task == null) {
      out.add('${t.indent}${t.title}');
      continue;
    }
    seen.add(id);
    if (task.title != t.title) {
      actions.add(NoteTaskAction.updateTitle(id, t.title));
    }
    if (task.done != t.done) actions.add(NoteTaskAction.setDone(id, t.done));
    out.add(line);
  }
  for (final t in existing) {
    if (!seen.contains(t.id)) actions.add(NoteTaskAction.unlink(t.id));
  }
  return NoteTasksResult(out.join('\n'), actions);
}

/// Writes the title and the done state of each task into its line, before
/// the editor opens. A tick in Today then shows in the text.
String refreshTaskLines(String body, List<NoteTask> tasks) {
  final byId = {for (final t in tasks) t.id: t};
  var inFence = false;
  return body
      .split('\n')
      .map((line) {
        if (isFence(line)) inFence = !inFence;
        if (inFence || isFence(line)) return line;
        final t = parseTaskLine(line);
        final task = t?.id == null ? null : byId[t!.id];
        if (t == null || task == null) return line;
        return TaskLine(
          indent: t.indent,
          done: task.done,
          title: task.title,
          id: t.id,
        ).format();
      })
      .join('\n');
}
