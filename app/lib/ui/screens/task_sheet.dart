import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';

import '../../app/app_scope.dart';
import '../../data/db/app_database.dart';
import '../../data/repos/lists_repo.dart';
import '../../data/repos/tasks_repo.dart';
import '../components/components.dart';

/// Opens the task sheet: a dialog on a wide screen, a bottom sheet on a
/// phone. With no [taskId] it makes a new task from [draft]. It returns true
/// after a save.
Future<bool> showTaskSheet(BuildContext context, {String? taskId, TaskDraft? draft}) async {
  final sheet = TaskSheet(taskId: taskId, draft: draft);
  if (MediaQuery.sizeOf(context).width < 840) {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Padding(padding: MediaQuery.viewInsetsOf(context), child: sheet),
    );
    return saved ?? false;
  }
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => Dialog(backgroundColor: Colors.transparent, elevation: 0, child: sheet),
  );
  return saved ?? false;
}

/// Asks before a destructive action. It returns true for yes.
Future<bool> confirm(BuildContext context, String question, {String action = 'Delete', String? semanticsLabel}) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (dialog) => Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: TgSheet(
        TgSheetProps(
          title: question,
          child: const SizedBox(height: 8),
          actions: [
            TgButton(
              TgButtonProps(
                label: 'Cancel',
                variant: TgButtonVariant.text,
                onPressed: () => Navigator.of(dialog).pop(false),
              ),
            ),
            TgButton(
              TgButtonProps(
                label: action,
                semanticsLabel: semanticsLabel ?? 'Confirm ${action.toLowerCase()}',
                variant: TgButtonVariant.danger,
                onPressed: () => Navigator.of(dialog).pop(true),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  return yes ?? false;
}

class TaskSheet extends StatefulWidget {
  const TaskSheet({super.key, this.taskId, this.draft});

  final String? taskId;
  final TaskDraft? draft;

  @override
  State<TaskSheet> createState() => _TaskSheetState();
}

class _TaskSheetState extends State<TaskSheet> {
  final _title = TextEditingController();
  final _date = TextEditingController();
  final _time = TextEditingController();
  final _duration = TextEditingController();
  final _reminder = TextEditingController();
  String? _listId;
  String? _assigneeId;
  bool _loaded = false;
  List<ListRow> _lists = const [];
  List<Member> _members = const [];
  StreamSubscription<List<ListRow>>? _listsSub;
  StreamSubscription<List<Member>>? _membersSub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_listsSub != null) return;
    final s = AppScope.of(context);
    _listsSub = s.lists.watchLists().listen((lists) {
      setState(() => _lists = lists);
      if (_listId == null && lists.isNotEmpty && widget.taskId == null) _setList(lists.first.id);
    });
    unawaited(_load(s));
  }

  Future<void> _load(AppServices s) async {
    final id = widget.taskId;
    if (id != null) {
      final t = await s.tasks.watchTask(id).first;
      if (t != null) {
        _title.text = t.title;
        _date.text = t.date ?? '';
        // The server gives the time as HH:MM:SS.ffffff.
        _time.text = (t.time ?? '').length > 5 ? t.time!.substring(0, 5) : (t.time ?? '');
        _duration.text = t.durationMin?.toString() ?? '';
        _reminder.text = t.reminderMin?.toString() ?? '';
        _assigneeId = t.assigneeId;
        _setList(t.listId);
      }
    } else if (widget.draft case final d?) {
      _title.text = d.title;
      _date.text = d.date ?? '';
      _time.text = d.time ?? '';
      _duration.text = d.durationMin?.toString() ?? '';
      _reminder.text = d.reminderMin?.toString() ?? '';
      if (d.listId.isNotEmpty) _setList(d.listId);
    }
    if (mounted) setState(() => _loaded = true);
  }

  void _setList(String listId) {
    _listId = listId;
    _membersSub?.cancel();
    _membersSub = AppScope.of(context).lists.watchMembers(listId).listen((members) {
      setState(() {
        _members = members;
        if (_assigneeId != null && !members.any((m) => m.userId == _assigneeId)) _assigneeId = null;
      });
    });
    setState(() {});
  }

  @override
  void dispose() {
    _listsSub?.cancel();
    _membersSub?.cancel();
    for (final c in [_title, _date, _time, _duration, _reminder]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _text(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save() async {
    final s = AppScope.of(context);
    final listId = _listId;
    if (listId == null || _title.text.trim().isEmpty) return;
    final id = widget.taskId;
    if (id == null) {
      await s.tasks.create(
        TaskDraft(
          listId: listId,
          title: _title.text.trim(),
          date: _text(_date),
          time: _text(_time),
          durationMin: int.tryParse(_duration.text.trim()),
          reminderMin: int.tryParse(_reminder.text.trim()),
          assigneeId: _assigneeId,
        ),
      );
    } else {
      await s.tasks.update(
        id,
        TasksTableCompanion(
          title: Value(_title.text.trim()),
          listId: Value(listId),
          assigneeId: Value(_assigneeId),
          date: Value(_text(_date)),
          time: Value(_text(_time)),
          durationMin: Value(int.tryParse(_duration.text.trim())),
          reminderMin: Value(int.tryParse(_reminder.text.trim())),
        ),
      );
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final id = widget.taskId;
    if (id == null) return;
    if (!await confirm(context, 'Delete this task?')) return;
    if (!mounted) return;
    await AppScope.of(context).tasks.delete(id);
    if (mounted) Navigator.of(context).pop();
  }

  Widget _googleLine(AppServices s, String taskId) => StreamBuilder<List<TaskEventRow>>(
    stream: s.tasks.watchEvents(taskId),
    builder: (context, snap) {
      final events = snap.data ?? const <TaskEventRow>[];
      if (events.isEmpty) return const SizedBox.shrink();
      final errors = events.where((e) => e.status == 'error').toList();
      if (errors.isNotEmpty) {
        return TgAlert(
          TgAlertProps(
            message: 'Not in Google: ${errors.first.error ?? 'unknown error'}',
            tone: TgTone.danger,
            actions: [
              TgButton(
                TgButtonProps(
                  label: 'Retry',
                  semanticsLabel: 'Retry Google',
                  variant: TgButtonVariant.secondary,
                  onPressed: () => s.google.retryTask(taskId),
                ),
              ),
            ],
          ),
        );
      }
      String name(String userId) => _members.where((m) => m.userId == userId).firstOrNull?.name ?? 'Someone';
      final ok = events.where((e) => e.status == 'ok').map((e) => "${name(e.userId)}'s calendar");
      if (ok.isEmpty) return const TgBadge(TgBadgeProps(text: 'Sending to Google'));
      return Text('In Google · ${ok.join(', ')}');
    },
  );

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final id = widget.taskId;
    if (!_loaded) return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));
    return TgSheet(
      TgSheetProps(
        title: id == null ? 'New task' : 'Task',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: TgTextField(TgTextFieldProps(label: 'Title', controller: _title)),
            ),
            TgFormRow(
              TgFormRowProps(
                label: 'List',
                child: DropdownButton<String>(
                  key: const ValueKey('task-list'),
                  isExpanded: true,
                  value: _lists.any((l) => l.id == _listId) ? _listId : null,
                  items: [for (final l in _lists) DropdownMenuItem(value: l.id, child: Text(l.name))],
                  onChanged: (v) => v == null ? null : _setList(v),
                ),
              ),
            ),
            TgFormRow(
              TgFormRowProps(
                label: 'Assignee',
                child: DropdownButton<String?>(
                  key: const ValueKey('task-assignee'),
                  isExpanded: true,
                  value: _assigneeId,
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('Nobody')),
                    for (final m in _members) DropdownMenuItem<String?>(value: m.userId, child: Text(m.name)),
                  ],
                  onChanged: (v) => setState(() => _assigneeId = v),
                ),
              ),
            ),
            for (final (label, controller, hint) in [
              ('Date', _date, 'YYYY-MM-DD'),
              ('Time', _time, 'HH:MM'),
              ('Duration (min)', _duration, '30'),
              ('Reminder (min before)', _reminder, '15'),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: TgTextField(TgTextFieldProps(label: label, controller: controller, hint: hint)),
              ),
            if (id != null) Padding(padding: const EdgeInsets.all(14), child: _googleLine(s, id)),
          ],
        ),
        actions: [
          if (id != null)
            TgButton(
              TgButtonProps(
                label: 'Delete',
                semanticsLabel: 'Delete task',
                variant: TgButtonVariant.text,
                onPressed: _delete,
              ),
            ),
          TgButton(TgButtonProps(label: 'Save', semanticsLabel: 'Save task', onPressed: _save)),
        ],
      ),
    );
  }
}
