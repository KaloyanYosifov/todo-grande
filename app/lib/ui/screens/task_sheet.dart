import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';

import '../../app/app_scope.dart';
import '../../data/db/app_database.dart';
import '../../data/repos/lists_repo.dart';
import '../../data/repos/tasks_repo.dart';
import '../../domain/quick_add.dart' show formatDate;
import '../components/components.dart';
import '../widgets/when_picker.dart';

/// Opens the task sheet: a dialog on a wide screen, a bottom sheet on a
/// phone. With no [taskId] it makes a new task from [draft]. It returns true
/// after a save.
Future<bool> showTaskSheet(
  BuildContext context, {
  String? taskId,
  TaskDraft? draft,
}) async {
  final sheet = TaskSheet(taskId: taskId, draft: draft);
  if (MediaQuery.sizeOf(context).width < 840) {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) =>
          Padding(padding: MediaQuery.viewInsetsOf(context), child: sheet),
    );
    return saved ?? false;
  }
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) =>
        Dialog(backgroundColor: Colors.transparent, elevation: 0, child: sheet),
  );
  return saved ?? false;
}

/// Asks before a destructive action. It returns true for yes.
Future<bool> confirm(
  BuildContext context,
  String question, {
  String action = 'Delete',
  String? semanticsLabel,
}) async {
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
                semanticsLabel:
                    semanticsLabel ?? 'Confirm ${action.toLowerCase()}',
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
  String? _date;
  String? _time;
  int? _durationMin;
  int? _reminderMin;
  String? _titleError;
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
      if (_listId == null && lists.isNotEmpty && widget.taskId == null)
        _setList(lists.first.id);
    });
    unawaited(_load(s));
  }

  Future<void> _load(AppServices s) async {
    final id = widget.taskId;
    if (id != null) {
      final t = await s.tasks.watchTask(id).first;
      if (t != null) {
        _title.text = t.title;
        _date = t.date;
        // The server gives the time as HH:MM:SS.ffffff.
        _time = (t.time ?? '').length > 5 ? t.time!.substring(0, 5) : t.time;
        _durationMin = t.durationMin;
        _reminderMin = t.reminderMin;
        _assigneeId = t.assigneeId;
        _setList(t.listId);
      }
    } else if (widget.draft case final d?) {
      _title.text = d.title;
      _date = d.date;
      _time = d.time;
      _durationMin = d.durationMin;
      _reminderMin = d.reminderMin;
      if (d.listId.isNotEmpty) _setList(d.listId);
    } else {
      // A new task starts on today, like quick add, so it shows on Today.
      _date = formatDate(s.now());
    }
    if (mounted) setState(() => _loaded = true);
  }

  void _setList(String listId) {
    _listId = listId;
    _membersSub?.cancel();
    _membersSub = AppScope.of(context).lists.watchMembers(listId).listen((
      members,
    ) {
      setState(() {
        _members = members;
        if (_assigneeId != null && !members.any((m) => m.userId == _assigneeId))
          _assigneeId = null;
      });
    });
    setState(() {});
  }

  @override
  void dispose() {
    _listsSub?.cancel();
    _membersSub?.cancel();
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickWhen() async {
    final s = AppScope.of(context);
    final settings = await s.settings.watchSettings().first;
    if (!mounted) return;
    final picked = await showWhenPicker(
      context,
      date: _date,
      time: _time,
      now: s.now(),
      weekStart: settings?.weekStart ?? DateTime.monday,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _date = picked.date;
      _time = picked.date == null ? null : picked.time;
    });
  }

  Future<void> _save() async {
    final s = AppScope.of(context);
    final listId = _listId;
    if (_title.text.trim().isEmpty) {
      setState(() => _titleError = 'Enter a title');
      return;
    }
    if (listId == null) return;
    // Duration and reminder count from the time, so a task with no time has neither.
    final durationMin = _time == null ? null : _durationMin;
    final reminderMin = _time == null ? null : _reminderMin;
    final id = widget.taskId;
    if (id == null) {
      await s.tasks.create(
        TaskDraft(
          listId: listId,
          title: _title.text.trim(),
          date: _date,
          time: _time,
          durationMin: durationMin,
          reminderMin: reminderMin,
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
          date: Value(_date),
          time: Value(_time),
          durationMin: Value(durationMin),
          reminderMin: Value(reminderMin),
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

  Widget _googleLine(AppServices s, String taskId) =>
      StreamBuilder<List<TaskEventRow>>(
        stream: s.tasks.watchEvents(taskId),
        builder: (context, snap) {
          final events = snap.data ?? const <TaskEventRow>[];
          if (events.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.all(14),
            child: _googleStatus(s, taskId, events),
          );
        },
      );

  Widget _googleStatus(
    AppServices s,
    String taskId,
    List<TaskEventRow> events,
  ) {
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
    String name(String userId) =>
        _members.where((m) => m.userId == userId).firstOrNull?.name ??
        'Someone';
    final ok = events
        .where((e) => e.status == 'ok')
        .map((e) => "${name(e.userId)}'s calendar");
    if (ok.isEmpty)
      return const TgBadge(TgBadgeProps(text: 'Sending to Google'));
    return Text('In Google · ${ok.join(', ')}');
  }

  static const _durations = {
    15: '15 min',
    30: '30 min',
    45: '45 min',
    60: '1 h',
    90: '1 h 30 min',
    120: '2 h',
    180: '3 h',
    240: '4 h',
  };

  static const _reminders = {
    0: 'At the time',
    5: '5 min before',
    10: '10 min before',
    15: '15 min before',
    30: '30 min before',
    60: '1 h before',
    120: '2 h before',
    1440: '1 day before',
  };

  /// A menu of preset minutes. A value from quick add that is not a preset
  /// stays in the menu.
  Widget _preset(
    String label,
    String key,
    int? value,
    Map<int, String> presets,
    ValueChanged<int?> set,
  ) {
    final options = {
      ...presets,
      if (value != null && !presets.containsKey(value)) value: '$value min',
    };
    final sorted = options.keys.toList()..sort();
    return TgFormRow(
      TgFormRowProps(
        label: label,
        child: DropdownButton<int?>(
          key: ValueKey(key),
          isExpanded: true,
          value: value,
          items: [
            const DropdownMenuItem<int?>(value: null, child: Text('None')),
            for (final m in sorted)
              DropdownMenuItem<int?>(value: m, child: Text(options[m]!)),
          ],
          onChanged: (v) => setState(() => set(v)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final id = widget.taskId;
    if (!_loaded)
      return const SizedBox(
        height: 120,
        child: Center(child: CircularProgressIndicator()),
      );
    return TgSheet(
      TgSheetProps(
        title: id == null ? 'New task' : 'Task',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: TgTextField(
                TgTextFieldProps(
                  label: 'Title',
                  controller: _title,
                  autofocus: id == null && _title.text.isEmpty,
                  errorText: _titleError,
                  onChanged: (_) => _titleError == null
                      ? null
                      : setState(() => _titleError = null),
                  onSubmitted: (_) => _save(),
                ),
              ),
            ),
            TgFormRow(
              TgFormRowProps(
                label: 'List',
                child: DropdownButton<String>(
                  key: const ValueKey('task-list'),
                  isExpanded: true,
                  value: _lists.any((l) => l.id == _listId) ? _listId : null,
                  items: [
                    for (final l in _lists)
                      DropdownMenuItem(value: l.id, child: Text(l.name)),
                  ],
                  onChanged: (v) => v == null ? null : _setList(v),
                ),
              ),
            ),
            TgFormRow(
              TgFormRowProps(
                label: 'When',
                // Looks like the dropdowns of the other rows.
                child: Semantics(
                  container: true,
                  button: true,
                  label: 'When: ${describeWhen(_date, _time, s.now())}',
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: _pickWhen,
                    child: Container(
                      height: kMinInteractiveDimension,
                      decoration: const BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: Color(0xFFBDBDBD),
                            width: 0,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              describeWhen(_date, _time, s.now()),
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          const Icon(Icons.event, size: 20),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_time != null) ...[
              _preset(
                'Duration',
                'task-duration',
                _durationMin,
                _durations,
                (v) => _durationMin = v,
              ),
              _preset(
                'Reminder',
                'task-reminder',
                _reminderMin,
                _reminders,
                (v) => _reminderMin = v,
              ),
            ],
            // A list with one member has nobody else to assign.
            if (_members.length > 1 || _assigneeId != null)
              TgFormRow(
                TgFormRowProps(
                  label: 'Assignee',
                  child: DropdownButton<String?>(
                    key: const ValueKey('task-assignee'),
                    isExpanded: true,
                    value: _assigneeId,
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Nobody'),
                      ),
                      for (final m in _members)
                        DropdownMenuItem<String?>(
                          value: m.userId,
                          child: Text(m.name),
                        ),
                    ],
                    onChanged: (v) => setState(() => _assigneeId = v),
                  ),
                ),
              ),
            if (id != null) _googleLine(s, id),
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
          TgButton(
            TgButtonProps(
              label: 'Cancel',
              semanticsLabel: 'Cancel task',
              variant: TgButtonVariant.text,
              onPressed: () => Navigator.of(context).pop(false),
            ),
          ),
          TgButton(
            TgButtonProps(
              label: 'Save',
              semanticsLabel: 'Save task',
              onPressed: _save,
            ),
          ),
        ],
      ),
    );
  }
}
