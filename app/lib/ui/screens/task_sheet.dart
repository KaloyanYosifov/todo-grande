import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:go_router/go_router.dart';

import '../../app/app_scope.dart';
import '../../app/router.dart';
import '../../data/db/app_database.dart';
import '../../data/repos/lists_repo.dart';
import '../../data/repos/repeats_repo.dart';
import '../../data/repos/tasks_repo.dart';
import '../../domain/quick_add.dart' show defaultReminderMin, formatDate;
import '../../domain/repeat.dart';
import '../components/components.dart';
import '../shell.dart' show isPhone;
import '../widgets/sheet_dialog.dart';
import '../widgets/watch.dart';
import '../widgets/when_picker.dart';
import 'repeat_sheet.dart';

/// The state of a task in the calendar of one user.
typedef _EventState = ({String userId, String status, String? error});

/// Opens the task sheet: a dialog on a wide screen, a bottom sheet on a
/// phone. With no [taskId] it makes a new task from [draft]. It returns true
/// after a save.
Future<bool> showTaskSheet(
  BuildContext context, {
  String? taskId,
  TaskDraft? draft,
}) async {
  final saved = await showSheet<bool>(
    context: context,
    builder: (_) => TaskSheet(taskId: taskId, draft: draft),
  );
  return saved ?? false;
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
  final _body = TextEditingController();
  String? _noteId;
  String? _date;
  String? _time;
  int? _durationMin;
  int? _reminderMin;

  /// True while a picked time sets the default reminder.
  bool _defaultReminder = false;
  String? _titleError;
  String? _retryError;
  String? _listId;
  String? _assigneeId;
  RepeatRule? _rule;
  String? _turnWithId;

  /// The task and its repeat as loaded, to find out what changed.
  TaskRow? _task;
  RepeatRow? _repeat;
  RepeatRule? _loadedRule;
  TaskDraft? _loadedDraft;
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
      if (_listId == null && lists.isNotEmpty && widget.taskId == null) {
        _setList(lists.first.id);
      }
    });
    unawaited(_load(s));
  }

  Future<void> _load(AppServices s) async {
    final id = widget.taskId;
    if (id != null) {
      final t = await s.tasks.watchTask(id).first;
      if (t != null) {
        _title.text = t.title;
        _body.text = t.bodyMd ?? '';
        _noteId = t.noteId;
        _date = t.date;
        // The server gives the time as HH:MM:SS.ffffff.
        _time = (t.time ?? '').length > 5 ? t.time!.substring(0, 5) : t.time;
        _durationMin = t.durationMin;
        _reminderMin = t.reminderMin;
        _defaultReminder = _time == null;
        _assigneeId = t.assigneeId;
        _task = t;
        final repeatId = t.repeatId;
        final r = repeatId == null
            ? null
            : await s.repeats.watchRepeat(repeatId).first;
        if (r != null) {
          _repeat = r;
          _rule = _loadedRule = repeatRuleOf(r);
          // The other person of the turns, also when it is their turn now.
          final other = t.assigneeId == r.turnWithId
              ? r.assigneeId
              : r.turnWithId;
          _turnWithId = r.turnWithId == null ? null : other;
        }
        _setList(t.listId);
        _loadedDraft = _draft();
      }
    } else if (widget.draft case final d?) {
      _title.text = d.title;
      _date = d.date;
      _time = d.time;
      _durationMin = d.durationMin;
      _reminderMin = d.reminderMin;
      if (d.reminderMin == null) {
        _defaultReminder = true;
        _reminderMin = defaultReminderMin(_date, _time, s.now());
      }
      if (d.listId.isNotEmpty) _setList(d.listId);
    } else {
      // A new task starts on today, like quick add, so it shows on Today.
      _date = formatDate(s.now());
      _defaultReminder = true;
    }
    if (mounted) setState(() => _loaded = true);
  }

  void _setList(String listId) {
    _listId = listId;
    _membersSub?.cancel();
    _membersSub = AppScope.of(context).lists
        .watchMembers(listId)
        .listen((members) {
          setState(() {
            _members = members;
            if (_assigneeId != null &&
                !members.any((m) => m.userId == _assigneeId)) {
              _assigneeId = null;
            }
            if (_assigneeId == null ||
                !members.any((m) => m.userId == _turnWithId)) {
              _turnWithId = null;
            }
          });
        });
    setState(() {});
  }

  @override
  void dispose() {
    _listsSub?.cancel();
    _membersSub?.cancel();
    _title.dispose();
    _body.dispose();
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
      if (_defaultReminder) {
        _reminderMin = defaultReminderMin(_date, _time, s.now());
      }
    });
  }

  /// The fields of the sheet. A task with no date has no repeat.
  TaskDraft _draft({RepeatRule? rule}) {
    // Duration and reminder count from the time, so a task with no time has neither.
    final time = _time;
    final reminderMin = time == null ? null : _reminderMin;
    final repeat = _date == null ? null : rule ?? _rule;
    return TaskDraft(
      listId: _listId ?? '',
      title: _title.text.trim(),
      date: _date,
      time: time,
      durationMin: time == null ? null : _durationMin,
      reminderMin: reminderMin,
      assigneeId: _assigneeId,
      bodyMd: _body.text.trim().isEmpty ? null : _body.text,
      repeat: repeat,
      turnWithId: repeat == null ? null : _turnWithId,
      repeatReminderMin: reminderMin,
    );
  }

  static bool _sameFields(TaskDraft a, TaskDraft b) =>
      a.listId == b.listId &&
      a.title == b.title &&
      a.date == b.date &&
      a.time == b.time &&
      a.durationMin == b.durationMin &&
      a.reminderMin == b.reminderMin &&
      a.assigneeId == b.assigneeId &&
      a.bodyMd == b.bodyMd;

  Future<void> _update(AppServices s, String id, TaskDraft d) => s.tasks.update(
    id,
    TasksTableCompanion(
      title: Value(d.title),
      listId: Value(d.listId),
      assigneeId: Value(d.assigneeId),
      date: Value(d.date),
      time: Value(d.time),
      durationMin: Value(d.durationMin),
      reminderMin: Value(d.reminderMin),
      bodyMd: Value(d.bodyMd),
      // All tasks of a repeat are in its list, so this one leaves the repeat.
      repeatId: d.listId == _task!.listId
          ? const Value.absent()
          : const Value(null),
      repeatDate: d.listId == _task!.listId
          ? const Value.absent()
          : const Value(null),
    ),
  );

  Future<void> _save() async {
    final s = AppScope.of(context);
    if (_title.text.trim().isEmpty) {
      setState(() => _titleError = 'Enter a title');
      return;
    }
    if (_listId == null) return;
    final d = _draft();
    final task = _task;
    final before = _loadedDraft;
    if (widget.taskId == null) {
      await s.tasks.create(d);
    } else if (task != null && before != null) {
      // Another list clears the turns, and that is no new rule.
      final ruleChanged =
          d.repeat != before.repeat ||
          (d.turnWithId != before.turnWithId && d.listId == before.listId);
      final rule = _loadedRule;
      final from = task.date;
      // A plain task writes again, so that Edit and retry uploads it again.
      if (rule != null && _sameFields(d, before) && !ruleChanged) {
        if (mounted) Navigator.of(context).pop(false);
        return;
      }
      if (rule == null || d.date == null || from == null) {
        await (d.repeat == null || d.repeat == rule
            ? _update(s, task.id, d)
            : s.repeats.change(task, d));
      } else if (ruleChanged) {
        // One date cannot have its own rule, so a new rule is for all later
        // dates.
        await s.repeats.change(task, d);
      } else {
        final scope = await askChangeScope(
          context,
          date: from,
          title: task.title,
          words: rule.words(DateTime.parse(_repeat!.startDate)),
        );
        if (scope == null || !mounted) return;
        await (scope == ChangeScope.only
            ? _update(s, task.id, d)
            : s.repeats.change(
                task,
                _draft(
                  rule: rule.shifted(
                    DateTime.parse(from),
                    DateTime.parse(d.date!),
                  ),
                ),
                start: d.date == from ? task.repeatDate : null,
              ));
      }
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final id = widget.taskId;
    if (id == null) return;
    if (!await confirm(
      context,
      'Delete this task?',
      text: 'You cannot undo this.',
    )) {
      return;
    }
    if (!mounted) return;
    await AppScope.of(context).tasks.delete(id);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _skipOrStop() async {
    final task = _task!;
    final s = AppScope.of(context);
    final choice = await askSkipOrStop(
      context,
      date: task.date ?? task.repeatDate!,
    );
    if (choice == null || !mounted) return;
    await (choice == SkipOrStop.skip
        ? s.tasks.delete(task.id)
        : s.repeats.stop(task.repeatId!));
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _pickRepeat() async {
    final s = AppScope.of(context);
    final settings = await s.settings.watchSettings().first;
    if (!mounted) return;
    // user_settings counts Sunday as 0.
    final weekStart = settings?.weekStart ?? DateTime.monday;
    final picked = await showRepeatSheet(
      context,
      start: DateTime.parse(_date!),
      rule: _rule,
      assigneeId: _assigneeId,
      turnWithId: _turnWithId,
      members: _members,
      weekStart: weekStart == 0 ? DateTime.sunday : weekStart,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _rule = picked.rule;
      _assigneeId = picked.assigneeId;
      _turnWithId = picked.turnWithId;
    });
  }

  /// "Every Saturday", or "Never".
  String _repeatText() {
    final rule = _rule;
    if (rule == null) return 'Never';
    final words = rule.words(DateTime.parse(_date!));
    return '${words[0].toUpperCase()}${words.substring(1)}';
  }

  /// The person, or "You" for the user.
  String _name(AppServices s, String userId) => userId == s.userId()
      ? 'You'
      : _members.where((m) => m.userId == userId).firstOrNull?.name ??
            'Someone';

  /// Picks an assignee. With turns, the choice of the second person swaps
  /// the two people, and Nobody ends the turns.
  void _pickAssignee(int i) => setState(() {
    if (i == 0) {
      _assigneeId = null;
      _turnWithId = null;
      return;
    }
    final picked = _members[i - 1].userId;
    if (picked == _turnWithId) _turnWithId = _assigneeId;
    _assigneeId = picked;
  });

  Future<void> _retry(AppServices s, String taskId) async {
    try {
      await s.google.retryTask(taskId);
      if (mounted) setState(() => _retryError = null);
    } on Object {
      if (mounted) {
        setState(
          () => _retryError = 'The server cannot be reached. Try again.',
        );
      }
    }
  }

  Widget _googleLine(AppServices s, String taskId) => _providerLine(
    s,
    taskId,
    'Google',
    () => s.tasks
        .watchEvents(taskId)
        .map(
          (rows) => [
            for (final e in rows)
              (userId: e.userId, status: e.status, error: e.error),
          ],
        ),
  );

  Widget _appleLine(AppServices s, String taskId) => _providerLine(
    s,
    taskId,
    'Apple',
    () => s.tasks
        .watchAppleEvents(taskId)
        .map(
          (rows) => [
            for (final e in rows)
              (userId: e.userId, status: e.status, error: e.error),
          ],
        ),
  );

  /// The row of a saved task for a calendar provider, and an alert when the
  /// provider refused the task.
  Widget _providerLine(
    AppServices s,
    String taskId,
    String provider,
    Stream<List<_EventState>> Function() stream,
  ) => Watch<List<_EventState>>(
    stream: stream,
    inputs: [taskId],
    builder: (context, snap) {
      final events = snap.data ?? const <_EventState>[];
      if (events.isEmpty) return const SizedBox.shrink();
      final errors = events.where((e) => e.status == 'error').toList();
      if (errors.isNotEmpty) {
        return Padding(
          padding: const EdgeInsets.all(14),
          child: TgAlert(
            TgAlertProps(
              message:
                  _retryError ??
                  'Not in $provider: ${errors.first.error ?? 'unknown error'}',
              tone: TgTone.danger,
              actions: [
                TgButton(
                  TgButtonProps(
                    label: 'Retry',
                    semanticsLabel: 'Retry $provider',
                    variant: TgButtonVariant.secondary,
                    onPressed: () => _retry(s, taskId),
                  ),
                ),
              ],
            ),
          ),
        );
      }
      String name(String userId) =>
          _members.where((m) => m.userId == userId).firstOrNull?.name ??
          'Someone';
      final ok = events
          .where((e) => e.status == 'ok')
          .map((e) => "${name(e.userId)}'s calendar")
          .toList();
      return TgFormRow(
        TgFormRowProps(
          label: provider,
          icon: Icons.cloud_outlined,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Flexible(
                child: Text(ok.join(', '), overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(width: 8),
              TgBadge(
                TgBadgeProps(
                  text: ok.isEmpty ? 'Sending' : 'In $provider',
                  tone: ok.isEmpty ? TgTone.neutral : TgTone.success,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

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
    IconData icon,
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
    final values = <int?>[null, ...options.keys.toList()..sort()];
    return TgFormRow(
      TgFormRowProps(
        label: label,
        icon: icon,
        child: TgSelect(
          key: ValueKey(key),
          TgSelectProps(
            semanticsLabel: label,
            options: [for (final m in values) m == null ? 'None' : options[m]!],
            selected: values.indexOf(value),
            onSelect: (i) => setState(() => set(values[i])),
          ),
        ),
      ),
    );
  }

  /// Finishes or opens the task at once, as the checkbox in Today does.
  Future<void> _setDone(AppServices s, TaskRow task, bool done) async {
    await s.tasks.setDone(task.id, done);
    final row = await s.tasks.watchTask(task.id).first;
    if (mounted) setState(() => _task = row);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final id = widget.taskId;
    if (!_loaded) {
      // The local database answers at once, so a spinner only flashes.
      return const SizedBox(height: 120);
    }
    final when = describeWhen(_date, _time, s.now());
    final listIndex = _lists.indexWhere((l) => l.id == _listId);
    final noteId = _noteId;
    final task = _task;
    final done = task?.doneAt != null;
    return TgSheet(
      TgSheetProps(
        title: id == null ? 'New task' : 'Task',
        leading: task == null
            ? null
            : TgCheckbox(
                TgCheckboxProps(
                  value: done,
                  round: true,
                  label: 'Done: ${task.title}',
                  onChanged: (v) => _setDone(s, task, v),
                ),
              ),
        titleField: TgTextField(
          TgTextFieldProps(
            label: 'Title',
            hint: 'New task',
            bare: true,
            heading: true,
            controller: _title,
            autofocus: id == null && _title.text.isEmpty,
            errorText: _titleError,
            onChanged: (_) =>
                _titleError == null ? null : setState(() => _titleError = null),
            onSubmitted: (_) => _save(),
          ),
        ),
        onClose: () => Navigator.of(context).pop(false),
        closeLabel: 'Cancel task',
        tags: [
          TgSelect(
            key: const ValueKey('task-list'),
            TgSelectProps(
              semanticsLabel: 'List',
              expand: false,
              chip: true,
              options: [for (final l in _lists) l.name],
              selected: listIndex < 0 ? null : listIndex,
              onSelect: (i) => _setList(_lists[i].id),
            ),
          ),
          // A list with one member has nobody else to assign.
          if (_members.length > 1 || _assigneeId != null)
            TgSelect(
              key: const ValueKey('task-assignee'),
              TgSelectProps(
                semanticsLabel: 'Assignee',
                expand: false,
                chip: true,
                options: [
                  'Nobody',
                  for (final m in _members)
                    if (m.userId == _assigneeId && _turnWithId != null)
                      '${_name(s, m.userId)}, then ${_name(s, _turnWithId!)}'
                    else
                      m.name,
                ],
                selected:
                    _members.indexWhere((m) => m.userId == _assigneeId) + 1,
                onSelect: _pickAssignee,
              ),
            ),
        ],
        startAction: _repeat != null && !done
            ? TgButton(
                TgButtonProps(
                  label: 'Skip or stop',
                  variant: TgButtonVariant.dangerText,
                  onPressed: _skipOrStop,
                ),
              )
            : id == null
            ? null
            : TgButton(
                TgButtonProps(
                  label: 'Delete',
                  semanticsLabel: 'Delete task',
                  variant: TgButtonVariant.dangerText,
                  onPressed: _delete,
                ),
              ),
        actions: [
          if (!isPhone(context))
            TgButton(
              TgButtonProps(
                label: 'Cancel',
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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TgGroup(
              TgGroupProps(
                title: '',
                children: [
                  TgFormRow(
                    TgFormRowProps(
                      label: 'Date',
                      icon: Icons.calendar_today_outlined,
                      semanticsLabel: 'When: $when',
                      onTap: _pickWhen,
                      child: Text(when, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                  if (_date != null && !done)
                    TgFormRow(
                      TgFormRowProps(
                        label: 'Repeat',
                        icon: Icons.repeat,
                        semanticsLabel: 'Repeat: ${_repeatText()}',
                        onTap: _pickRepeat,
                        child: Text(
                          _repeatText(),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  if (_repeat?.error case final error?)
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: TgAlert(
                        TgAlertProps(message: error, tone: TgTone.danger),
                      ),
                    ),
                  if (_time != null) ...[
                    _preset(
                      Icons.notifications_none,
                      'Reminder',
                      'task-reminder',
                      _reminderMin,
                      _reminders,
                      (v) {
                        _reminderMin = v;
                        _defaultReminder = false;
                      },
                    ),
                    _preset(
                      Icons.hourglass_empty,
                      'Duration',
                      'task-duration',
                      _durationMin,
                      _durations,
                      (v) => _durationMin = v,
                    ),
                  ],
                  if (id != null) _googleLine(s, id),
                  if (id != null) _appleLine(s, id),
                  if (noteId != null)
                    Watch<NoteRow?>(
                      stream: () => s.notes.watchNote(noteId),
                      inputs: [noteId],
                      builder: (context, snap) => TgFormRow(
                        TgFormRowProps(
                          label: 'From note',
                          icon: Icons.description_outlined,
                          semanticsLabel:
                              'From note: ${snap.data?.title ?? ''}',
                          onTap: () {
                            final router = GoRouter.of(this.context);
                            Navigator.of(context).pop(false);
                            router.go(Routes.note(noteId));
                          },
                          child: Text(
                            snap.data?.title ?? '',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            TgGroup(
              TgGroupProps(
                title: '',
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    child: TgTextField(
                      TgTextFieldProps(
                        label: 'Body',
                        hint: 'Add a note',
                        bare: true,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        controller: _body,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
