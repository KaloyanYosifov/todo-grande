import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:go_router/go_router.dart';

import '../../app/app_scope.dart';
import '../../app/router.dart';
import '../../data/db/app_database.dart';
import '../../data/repos/calendar_repo.dart';
import '../../data/repos/lists_repo.dart';
import '../../data/repos/repeats_repo.dart';
import '../../data/repos/tasks_repo.dart';
import '../../data/voice_input.dart';
import '../../domain/quick_add.dart';
import '../../domain/repeat.dart';
import '../components/components.dart';
import '../shell.dart';
import '../calendar/month_view.dart' show monthShort;
import '../calendar/week_view.dart' show dayName;
import '../widgets/watch.dart';
import '../widgets/when_picker.dart';
import 'task_sheet.dart';

/// The HH:MM part of a task time.
String? _clock(String? time) =>
    time == null || time.length < 5 ? time : time.substring(0, 5);

/// [describeWhen] of a day with a small first letter for "today" and
/// "tomorrow", for the middle of a sentence.
String _whenInText(String date, DateTime now) {
  final w = describeWhen(date, null, now);
  return w == 'Today' || w == 'Tomorrow' ? w.toLowerCase() : w;
}

String _voiceProblemText(VoiceProblem problem) => switch (problem) {
  VoiceProblem.notAllowed =>
    kIsWeb
        ? 'Allow the microphone for this page in your browser, and try again.'
        : 'Allow the microphone and speech recognition for Todo Grande in the '
              'settings of your device, and try again.',
  VoiceProblem.noMicrophone => 'Connect a microphone, and try again.',
  VoiceProblem.dictationOff =>
    kIsWeb
        ? 'The speech service of this browser is off. For Safari, turn on '
              'Siri or Dictation in the settings of your device.'
        : 'Turn on Dictation for English in the keyboard settings of your '
              'device, and try again.',
  VoiceProblem.notSupported =>
    'This browser has no speech recognition. Use Chrome, Edge or Safari.',
  VoiceProblem.noService =>
    'This browser cannot reach a speech service. In Brave, turn on "On-device '
        'speech recognition" in the privacy settings, or use Chrome, Edge or '
        'Safari.',
  VoiceProblem.noSpeech => 'I heard no words. Try again.',
  VoiceProblem.failed =>
    'Speech recognition does not work now. Try again, or type the task.',
};

/// Today: a summary, quick add, and the overdue, today and done rows. With a
/// [date], it shows the tasks and the events of that day.
class TodayScreen extends StatefulWidget {
  const TodayScreen({super.key, this.openTaskId, this.date, this.listId});

  /// A task to open in the sheet, from the route `/task/:id`.
  final String? openTaskId;

  /// The day to show as YYYY-MM-DD. Null is today.
  final String? date;

  /// The list to show at the start. Null is all lists.
  final String? listId;

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  final _quick = TextEditingController();
  final _quickFocus = FocusNode();
  Stream<TodayTasks>? _tasks;
  Stream<CalendarRange>? _events;
  Stream<List<ListRow>>? _lists;

  /// Moves the screen to the next day at midnight, when it shows today.
  Timer? _midnight;

  /// The list that the rows show, or null for all lists.
  late String? _listFilter = widget.listId;

  /// False after "Not a date", until the field is empty again.
  bool _readDates = true;

  late VoiceInput _voice;

  /// The text of the field after the last spoken words, or null when the
  /// speech does not own the field.
  String? _voiceText;

  /// The last problem, with the text of the field at that time.
  ({VoiceProblem kind, String text})? _voiceProblem;

  DateTime _today(AppServices s) {
    final now = s.now();
    return DateTime(now.year, now.month, now.day);
  }

  DateTime _day(AppServices s) {
    final d = DateTime.tryParse(widget.date ?? '');
    return d == null ? _today(s) : DateTime(d.year, d.month, d.day);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_tasks != null) return;
    final s = AppScope.of(context);
    _voice = s.voice;
    _watchDay(s);
    _lists = s.lists.watchLists();
    final open = widget.openTaskId;
    if (open != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await showTaskSheet(context, taskId: open);
        if (!mounted) return;
        // "From note" in the sheet already went to the note.
        final router = GoRouter.of(context);
        final at = router.routerDelegate.currentConfiguration.uri.path;
        if (at == Routes.task(open)) router.go(Routes.today);
      });
    }
  }

  void _watchDay(AppServices s) {
    final day = _day(s);
    _tasks = s.tasks.watchToday(day: day);
    _events = s.calendar.watchRange(day, addDays(day, 1));
    if (widget.date != null) return;
    _midnight?.cancel();
    final wait = addDays(day, 1).difference(s.now());
    _midnight = Timer(wait + const Duration(seconds: 1), () {
      if (mounted) setState(() => _watchDay(s));
    });
  }

  @override
  void initState() {
    super.initState();
    _quick.addListener(_onQuickText);
  }

  void _onQuickText() {
    // An edit or an Enter takes the field from the speech.
    if (_voiceText != null && _voiceText != _quick.text) {
      _voiceText = null;
      unawaited(_voice.cancel());
    }
    if (_voiceProblem != null && _voiceProblem!.text != _quick.text) {
      setState(() => _voiceProblem = null);
    }
    if (_quick.text.trim().isEmpty && !_readDates) {
      setState(() => _readDates = true);
    }
  }

  @override
  void dispose() {
    _midnight?.cancel();
    // The next screen can already show the state of the speech, and it cannot
    // rebuild during a dispose.
    if (_voiceText != null) scheduleMicrotask(_voice.cancel);
    _quick.dispose();
    _quickFocus.dispose();
    super.dispose();
  }

  /// Starts the speech after the text of the field, or stops it.
  void _toggleVoice(bool phone) {
    if (_voice.state.value != VoiceState.off) {
      unawaited(_voice.stop());
      return;
    }
    setState(() => _voiceProblem = null);
    // A phone needs the room of the keyboard. On a desktop, Enter then adds
    // the task.
    phone ? _quickFocus.unfocus() : _quickFocus.requestFocus();
    final before = _quick.text.trim();
    _voiceText = _quick.text;
    unawaited(
      _voice.start(
        onWords: (words) {
          if (!mounted || _voiceText == null) return;
          final text = before.isEmpty ? words : '$before $words';
          if (text == _quick.text) return;
          _voiceText = text;
          _quick.value = TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          );
        },
        onProblem: (kind) {
          if (!mounted || _voiceText == null) return;
          setState(() => _voiceProblem = (kind: kind, text: _quick.text));
        },
      ),
    );
  }

  void _goDay(DateTime day) {
    final s = AppScope.of(context);
    context.go(
      day == _today(s)
          ? Routes.today
          : '${Routes.today}?date=${formatDate(day)}',
    );
  }

  /// The last parse that the preview showed, with its time, its text and
  /// [_readDates].
  ({DateTime at, String text, bool readDates, QuickAdd q})? _shown;

  /// The task that quick add creates from the text of the field.
  QuickAdd _parse(List<ListRow> lists) {
    final s = AppScope.of(context);
    return parseQuickAdd(
      _quick.text.trim(),
      s.now(),
      [
        for (final l in lists)
          ListRef(id: l.id, name: l.name, isInbox: l.isInbox),
      ],
      defaultListId: _listFilter,
      day: _day(s),
      readDates: _readDates,
    );
  }

  Future<void> _add(List<ListRow> lists, {bool keepFocus = true}) async {
    final text = _quick.text.trim();
    if (text.isEmpty) return;
    final s = AppScope.of(context);
    // A relative phrase such as "in 15 minutes" depends on the clock, so
    // Enter saves the parse that the preview shows. After a minute that parse
    // is too old, and the phrase counts from Enter.
    final shown = _shown;
    final current =
        shown != null &&
        shown.text == text &&
        shown.readDates == _readDates &&
        s.now().difference(shown.at) < const Duration(minutes: 1);
    final q = current ? shown.q : _parse(lists);
    final listId = q.listId;
    if (listId == null || q.title.isEmpty) return;
    _quick.clear();
    // The next task can follow at once. Flutter web closes the text connection
    // on Enter, and a focus while the old connection closes leaves the field
    // deaf to keys. So the web focuses again after the field lost the focus.
    if (!keepFocus) {
      // The button changes no focus.
    } else if (kIsWeb) {
      _quickFocus.unfocus();
      Future<void>.delayed(const Duration(milliseconds: 100), () {
        if (mounted) _quickFocus.requestFocus();
      });
    } else {
      _quickFocus.requestFocus();
    }
    await s.tasks.create(
      TaskDraft(
        listId: listId,
        title: q.title,
        date: q.date ?? formatDate(_day(s)),
        time: q.time,
        durationMin: q.durationMin,
        reminderMin: q.reminderMin,
        repeat: q.repeat,
        repeatReminderMin: q.repeatReminderMin,
      ),
    );
  }

  /// The row of a task. A row of a repeat with turns reads the member names
  /// of its list.
  Widget _taskRow(
    TaskRow t,
    TodayTasks all,
    Map<String, String> listNames,
    DateTime day,
  ) {
    final repeat = all.repeats[t.id];
    if (repeat?.turnWithId == null) {
      return _row(t, all, listNames, day, const []);
    }
    final s = AppScope.of(context);
    return Watch<List<Member>>(
      stream: () => s.lists.watchMembers(t.listId),
      inputs: [t.listId],
      builder: (context, snap) =>
          _row(t, all, listNames, day, snap.data ?? const []),
    );
  }

  /// "your turn" or "Maria's turn".
  String _turn(String? userId, List<Member> members) {
    final s = AppScope.of(context);
    if (userId == s.userId()) return 'your turn';
    final name =
        members.where((m) => m.userId == userId).firstOrNull?.name ?? 'Someone';
    return "$name's turn";
  }

  /// The next date of the repeat of a finished task, as words.
  String? _nextText(
    TaskRow t,
    TodayTasks all,
    RepeatRow repeat,
    List<Member> members,
  ) {
    final s = AppScope.of(context);
    if (repeat.deletedAt != null) return null;
    final String next;
    final String? person;
    final later = all.nextTasks[t.id];
    if (later != null) {
      next = later.date!;
      person = later.assigneeId;
    } else {
      if (repeat.mode == RepeatMode.afterDone.value) {
        return 'next date comes after the sync';
      }
      final today = _today(s);
      final original = DateTime.parse(t.repeatDate ?? t.date!);
      final after = original.isAfter(today) ? original : today;
      final start = DateTime.parse(repeat.startDate);
      // Occurrence 0 is the start date, so the n-th later date is occurrence n.
      var n = 0;
      DateTime? d;
      final from = repeat.replacesFrom;
      for (final date in repeatRuleOf(repeat).datesAfter(start)) {
        // The replaced repeat had this date.
        if (from != null && formatDate(date).compareTo(from) <= 0) continue;
        n++;
        if (date.isAfter(after)) {
          d = date;
          break;
        }
      }
      if (d == null) return null;
      next = formatDate(d);
      person = repeatAssignee(n, repeat.assigneeId, repeat.turnWithId);
    }
    final text = 'next on ${_shortDate(next)}';
    if (repeat.turnWithId == null) return text;
    return '$text, ${_turn(person, members)}';
  }

  Widget _row(
    TaskRow t,
    TodayTasks all,
    Map<String, String> listNames,
    DateTime day,
    List<Member> members,
  ) {
    final s = AppScope.of(context);
    final done = t.doneAt != null;
    final dayText = formatDate(day);
    final overdue = !done && t.date != null && t.date!.compareTo(dayText) < 0;
    final onDay = t.date == dayText;
    final doneAt = DateTime.tryParse(t.doneAt ?? '')?.toLocal();
    final repeat = all.repeats[t.id];
    final missed = all.missed[t.id] ?? 0;
    // A repeat row leaves out the due day, "no time" and the reminder, so
    // that it fits on a phone.
    final details = repeat == null
        ? [
            ?listNames[t.listId],
            if (overdue) 'was due ${describeWhen(t.date, null, s.now())}',
            if (done && doneAt != null) 'done ${hhmm(doneAt)}',
            if (!done && onDay && t.time == null) 'no time',
            if (!done && t.time != null && t.reminderMin != null)
              describeReminder(t.reminderMin!),
          ]
        : done
        ? [
            ?listNames[t.listId],
            if (doneAt != null) 'done ${hhmm(doneAt)}',
            ?_nextText(t, all, repeat, members),
          ]
        : [
            repeatRuleOf(repeat).words(DateTime.parse(repeat.startDate)),
            ?listNames[t.listId],
            if (repeat.turnWithId != null) _turn(t.assigneeId, members),
          ];
    return TgItemRow(
      TgItemRowProps(
        title: t.title,
        subtitle: details.isEmpty ? null : details.join(' · '),
        subtitleIcon: repeat != null && !done ? Icons.repeat : null,
        subtitleAlert: missed == 0
            ? null
            : 'missed $missed ${missed == 1 ? 'time' : 'times'}',
        // The server gives the time as HH:MM:SS.ffffff.
        trailing: done || t.date == null
            ? null
            : overdue
            ? _shortDate(t.date!)
            : onDay
            ? _clock(t.time)
            : describeWhen(t.date, _clock(t.time), s.now()),
        trailingTone: overdue
            ? TgTone.danger
            : done
            ? TgTone.success
            : TgTone.neutral,
        trailingIcon: done ? Icons.check : null,
        done: done,
        semanticsLabel: 'Open ${t.title}',
        onTap: () => showTaskSheet(context, taskId: t.id),
        leading: TgCheckbox(
          TgCheckboxProps(
            value: done,
            label: 'Done: ${t.title}',
            onChanged: (v) => s.tasks.setDone(t.id, v),
          ),
        ),
      ),
    );
  }

  Widget _eventRow(CalendarItem e) => TgItemRow(
    TgItemRowProps(
      title: e.title,
      subtitle: [?e.source, ?e.calendarName, 'read only'].join(' · '),
      trailing: e.allDay ? 'all day' : hhmm(e.start),
      leading: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 9),
        child: Icon(Icons.calendar_today_outlined, size: 22),
      ),
      actions: [
        TgButton(
          TgButtonProps(
            label: 'Make task',
            semanticsLabel: 'Make task: ${e.title}',
            variant: TgButtonVariant.text,
            onPressed: () => showTaskSheet(
              context,
              draft: TaskDraft(
                listId: '',
                title: e.title,
                date: formatDate(e.start),
                time: e.allDay ? null : hhmm(e.start),
                durationMin: e.allDay
                    ? null
                    : e.end.difference(e.start).inMinutes,
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _toolbar(List<ListRow> lists, bool phone) {
    final field = TgTextField(
      TgTextFieldProps(
        label: 'Add a task',
        hint: 'Add a task',
        showLabel: false,
        prefixIcon: Icons.add,
        controller: _quick,
        focusNode: _quickFocus,
        onSubmitted: (_) => _add(lists),
      ),
    );
    final index = lists.indexWhere((l) => l.id == _listFilter);
    final row = Row(
      children: [
        if (phone)
          Expanded(child: field)
        else ...[
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: field,
            ),
          ),
        ],
        const SizedBox(width: 8),
        TextFieldTapRegion(
          child: ValueListenableBuilder(
            valueListenable: _voice.state,
            builder: (context, state, _) {
              final on = state != VoiceState.off;
              return TgButton(
                TgButtonProps(
                  label: 'Speak',
                  semanticsLabel: on ? 'Stop listening' : 'Speak a task',
                  variant: TgButtonVariant.round,
                  icon: on ? Icons.stop : Icons.mic_none,
                  selected: on,
                  onPressed: () => _toggleVoice(phone),
                ),
              );
            },
          ),
        ),
        if (!phone) const Spacer(),
        const SizedBox(width: 8),
        TgMenuButton(
          TgMenuButtonProps(
            semanticsLabel: 'Filter by list',
            options: ['All lists', for (final l in lists) l.name],
            selected: index + 1,
            onSelect: (i) =>
                setState(() => _listFilter = i == 0 ? null : lists[i - 1].id),
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          row,
          // A click on the preview keeps the focus in the field.
          TextFieldTapRegion(
            child: ListenableBuilder(
              listenable: Listenable.merge([_quick, _voice.state]),
              builder: (context, _) => _preview(lists),
            ),
          ),
          if (_voiceProblem case final problem?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TgAlert(
                TgAlertProps(
                  message: _voiceProblemText(problem.kind),
                  tone: TgTone.warning,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The task that Enter creates, as one line under the field.
  Widget _preview(List<ListRow> lists) {
    if (_quick.text.trim().isEmpty) {
      final hint = switch (_voice.state.value) {
        VoiceState.off => null,
        VoiceState.starting => 'Wait. The microphone starts.',
        VoiceState.listening => 'Listening. Say "Call mom tomorrow at 8 pm".',
      };
      if (hint == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(hint, style: Theme.of(context).textTheme.bodySmall),
      );
    }
    final s = AppScope.of(context);
    final q = _parse(lists);
    _shown = (
      at: s.now(),
      text: _quick.text.trim(),
      readDates: _readDates,
      q: q,
    );
    final repeat = q.repeat;
    final date = q.date ?? formatDate(_day(s));
    final when = repeat == null
        ? describeWhen(date, q.time, s.now())
        : '${repeat.words(DateTime.parse(date))}'
              '${q.time == null ? '' : ' at ${q.time}'}, '
              'first ${_whenInText(date, s.now())}';
    final list = lists.where((l) => l.id == q.listId).firstOrNull;
    final parts = [
      q.title.isEmpty ? 'Type a title' : q.title,
      when,
      if (q.durationMin != null) '${q.durationMin} min',
      if (list != null && !list.isInbox) list.name,
      if (q.reminderMin != null) describeReminder(q.reminderMin!),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(parts.join(' · '), style: Theme.of(context).textTheme.bodySmall),
          if (q.title.isNotEmpty)
            TgButton(
              TgButtonProps(
                label: 'Add',
                semanticsLabel: 'Add this task',
                variant: TgButtonVariant.text,
                onPressed: () => _add(lists, keepFocus: false),
              ),
            ),
          if (q.date != null || q.time != null)
            TgButton(
              TgButtonProps(
                label: 'Not a date',
                semanticsLabel: 'Do not use the date $when',
                variant: TgButtonVariant.text,
                onPressed: () => setState(() => _readDates = false),
              ),
            ),
        ],
      ),
    );
  }

  /// "4 Dec" for an overdue row; its subtitle names the day.
  String _shortDate(String date) {
    final d = DateTime.parse(date);
    return '${d.day} ${monthShort(d.month)}';
  }

  String _dayLabel(DateTime d) =>
      '${dayName(d)} ${d.day} ${monthShort(d.month)}';

  String _title(DateTime day, DateTime today) =>
      switch (daysBetween(today, day)) {
        0 => 'Today',
        1 => 'Tomorrow',
        -1 => 'Yesterday',
        _ => _dayLabel(day),
      };

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final phone = isPhone(context);
    final today = _today(s);
    final day = _day(s);
    final isToday = day == today;
    return StreamBuilder<List<ListRow>>(
      stream: _lists,
      builder: (context, listsSnap) {
        final lists = listsSnap.data ?? const <ListRow>[];
        final listNames = {for (final l in lists) l.id: l.name};
        return StreamBuilder<TodayTasks>(
          stream: _tasks,
          builder: (context, tasksSnap) => StreamBuilder<CalendarRange>(
            stream: _events,
            builder: (context, eventsSnap) {
              final all =
                  tasksSnap.data ??
                  const TodayTasks(overdue: [], today: [], done: []);
              List<TaskRow> pick(List<TaskRow> rows) => [
                for (final r in rows)
                  if (_listFilter == null || r.listId == _listFilter) r,
              ];
              final overdue = isToday ? pick(all.overdue) : <TaskRow>[];
              final onDay = pick(all.today);
              final done = pick(all.done);
              final upcoming = isToday ? pick(all.upcoming) : <TaskRow>[];
              final noDate = isToday ? pick(all.noDate) : <TaskRow>[];
              final total = overdue.length + onDay.length + done.length;
              final range =
                  eventsSnap.data ?? const CalendarRange(allDay: [], timed: []);
              final events = _listFilter != null
                  ? <CalendarItem>[]
                  : [
                      ...range.allDay,
                      ...range.timed,
                    ].where((e) => e.kind == CalendarItemKind.event).toList();
              final now = s.now();
              final next = range.timed
                  .where(
                    (e) =>
                        e.kind == CalendarItemKind.event &&
                        e.start.isAfter(now),
                  )
                  .firstOrNull;
              final empty = total == 0 && events.isEmpty;
              final body = ListView(
                children: [
                  TgSummaryBoard(
                    TgSummaryBoardProps(
                      lines: [
                        TgSummaryLine(
                          'Tasks',
                          '${done.length} of $total done',
                          tone: TgTone.success,
                        ),
                        if (overdue.isNotEmpty)
                          TgSummaryLine(
                            'Overdue',
                            '${overdue.length}',
                            tone: TgTone.danger,
                            sub: true,
                          ),
                        TgSummaryLine(
                          'Events',
                          '${events.length}',
                          tone: TgTone.info,
                        ),
                        TgSummaryLine(
                          'Next',
                          next == null
                              ? 'Nothing'
                              : '${hhmm(next.start)} ${next.title}',
                          sub: true,
                        ),
                      ],
                    ),
                  ),
                  _toolbar(lists, phone),
                  if (empty)
                    TgEmpty(
                      TgEmptyProps(
                        message: isToday
                            ? 'Nothing for today'
                            : 'Nothing on this day',
                      ),
                    ),
                  if (overdue.isNotEmpty)
                    TgGroup(
                      TgGroupProps(
                        title: 'Overdue',
                        children: [
                          for (final r in overdue)
                            _taskRow(r, all, listNames, day),
                        ],
                      ),
                    ),
                  if (onDay.isNotEmpty || events.isNotEmpty)
                    TgGroup(
                      TgGroupProps(
                        title: _title(day, today),
                        children: [
                          for (final e in events) _eventRow(e),
                          for (final r in onDay)
                            _taskRow(r, all, listNames, day),
                        ],
                      ),
                    ),
                  if (done.isNotEmpty)
                    TgGroup(
                      TgGroupProps(
                        title: 'Done',
                        children: [
                          for (final r in done)
                            _taskRow(r, all, listNames, day),
                        ],
                      ),
                    ),
                  if (upcoming.isNotEmpty)
                    TgGroup(
                      TgGroupProps(
                        title: 'Upcoming',
                        children: [
                          for (final r in upcoming)
                            _taskRow(r, all, listNames, day),
                        ],
                      ),
                    ),
                  if (noDate.isNotEmpty)
                    TgGroup(
                      TgGroupProps(
                        title: 'No date',
                        children: [
                          for (final r in noDate)
                            _taskRow(r, all, listNames, day),
                        ],
                      ),
                    ),
                ],
              );
              return TgPage(
                TgPageProps(
                  title: _title(day, today),
                  header: const PhoneSyncLabel(),
                  maxWidth: pageWidth(context),
                  navigation: [
                    TgButton(
                      TgButtonProps(
                        label: '‹',
                        semanticsLabel: 'Previous day',
                        variant: TgButtonVariant.round,
                        onPressed: () =>
                            _goDay(DateTime(day.year, day.month, day.day - 1)),
                      ),
                    ),
                    TgButton(
                      TgButtonProps(
                        label: '›',
                        semanticsLabel: 'Next day',
                        variant: TgButtonVariant.round,
                        onPressed: () =>
                            _goDay(DateTime(day.year, day.month, day.day + 1)),
                      ),
                    ),
                    TgButton(
                      TgButtonProps(
                        label: _dayLabel(day),
                        semanticsLabel: isToday
                            ? _dayLabel(day)
                            : 'Go to today',
                        variant: TgButtonVariant.secondary,
                        onPressed: isToday ? () {} : () => _goDay(today),
                      ),
                    ),
                  ],
                  actions: [
                    if (phone)
                      TgButton(
                        TgButtonProps(
                          label: '+',
                          semanticsLabel: '+ Task',
                          variant: TgButtonVariant.round,
                          onPressed: () => showTaskSheet(
                            context,
                            draft: isToday
                                ? null
                                : TaskDraft(
                                    listId: '',
                                    title: '',
                                    date: formatDate(day),
                                  ),
                          ),
                        ),
                      ),
                  ],
                  body: pageBody(context, body),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
