import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_scope.dart';
import '../../app/router.dart';
import '../../data/db/app_database.dart';
import '../../data/repos/calendar_repo.dart';
import '../../data/repos/tasks_repo.dart';
import '../../domain/quick_add.dart';
import '../components/components.dart';
import '../shell.dart';
import 'task_sheet.dart';

/// The HH:MM part of a task time.
String? _clock(String? time) => time == null || time.length < 5 ? time : time.substring(0, 5);

String hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// Today: a summary, quick add, and the overdue, today and done rows.
class TodayScreen extends StatefulWidget {
  const TodayScreen({super.key, this.openTaskId});

  /// A task to open in the sheet, from the route `/task/:id`.
  final String? openTaskId;

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  final _quick = TextEditingController();
  Stream<TodayTasks>? _tasks;
  Stream<CalendarRange>? _events;
  Stream<List<ListRow>>? _lists;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_tasks != null) return;
    final s = AppScope.of(context);
    final now = s.now();
    final day = DateTime(now.year, now.month, now.day);
    _tasks = s.tasks.watchToday();
    _events = s.calendar.watchRange(day, day.add(const Duration(days: 1)));
    _lists = s.lists.watchLists();
    final open = widget.openTaskId;
    if (open != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await showTaskSheet(context, taskId: open);
        if (mounted) context.go(Routes.today);
      });
    }
  }

  @override
  void dispose() {
    _quick.dispose();
    super.dispose();
  }

  Future<void> _add(List<ListRow> lists) async {
    final text = _quick.text.trim();
    if (text.isEmpty) return;
    final s = AppScope.of(context);
    final q = parseQuickAdd(text, s.now(), [
      for (final l in lists) ListRef(id: l.id, name: l.name, isInbox: l.isInbox),
    ]);
    final listId = q.listId;
    if (listId == null || q.title.isEmpty) return;
    await s.tasks.create(
      TaskDraft(
        listId: listId,
        title: q.title,
        date: q.date ?? formatDate(s.now()),
        time: q.time,
        durationMin: q.durationMin,
        reminderMin: q.reminderMin,
      ),
    );
    _quick.clear();
  }

  Widget _taskRow(TaskRow t, Map<String, String> listNames) {
    final s = AppScope.of(context);
    final done = t.doneAt != null;
    return TgItemRow(
      TgItemRowProps(
        title: t.title,
        subtitle: listNames[t.listId],
        // The server gives the time as HH:MM:SS.ffffff.
        trailing: _clock(t.time) ?? (t.date == formatDate(s.now()) ? null : t.date),
        done: done,
        semanticsLabel: 'Open ${t.title}',
        onTap: () => showTaskSheet(context, taskId: t.id),
        leading: TgCheckbox(
          TgCheckboxProps(value: done, label: 'Done: ${t.title}', onChanged: (v) => s.tasks.setDone(t.id, v)),
        ),
      ),
    );
  }

  Widget _eventRow(CalendarItem e) => TgItemRow(
    TgItemRowProps(
      title: e.title,
      subtitle: e.calendarName,
      trailing: e.allDay ? 'all day' : hhmm(e.start),
      leading: const TgBadge(TgBadgeProps(text: 'read only')),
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
                durationMin: e.allDay ? null : e.end.difference(e.start).inMinutes,
              ),
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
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
              final t = tasksSnap.data ?? const TodayTasks(overdue: [], today: [], done: []);
              final range = eventsSnap.data ?? const CalendarRange(allDay: [], timed: []);
              final events = [...range.allDay, ...range.timed].where((e) => e.kind == CalendarItemKind.event).toList();
              final now = s.now();
              final next = range.timed
                  .where((e) => e.kind == CalendarItemKind.event && e.start.isAfter(now))
                  .firstOrNull;
              final empty = t.total == 0 && events.isEmpty;
              return TgPage(
                TgPageProps(
                  title: 'Today',
                  header: const PhoneSyncLabel(),
                  body: ListView(
                    children: [
                      TgSummaryBoard(
                        TgSummaryBoardProps(
                          lines: [
                            TgSummaryLine('Done', '${t.done.length} of ${t.total} done', tone: TgTone.success),
                            TgSummaryLine(
                              'Overdue',
                              '${t.overdue.length} overdue',
                              tone: t.overdue.isEmpty ? TgTone.neutral : TgTone.danger,
                            ),
                            TgSummaryLine(
                              'Next',
                              next == null ? 'Nothing' : '${hhmm(next.start)} ${next.title}',
                              tone: TgTone.info,
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: TgTextField(
                          TgTextFieldProps(
                            label: 'Quick add',
                            hint: 'Buy tickets fri 18:00 #us',
                            controller: _quick,
                            onSubmitted: (_) => _add(lists),
                          ),
                        ),
                      ),
                      if (empty) const TgEmpty(TgEmptyProps(message: 'Nothing for today')),
                      if (t.overdue.isNotEmpty)
                        TgGroup(
                          TgGroupProps(title: 'Overdue', children: [for (final r in t.overdue) _taskRow(r, listNames)]),
                        ),
                      if (t.today.isNotEmpty || events.isNotEmpty)
                        TgGroup(
                          TgGroupProps(
                            title: 'Today',
                            children: [
                              for (final e in events) _eventRow(e),
                              for (final r in t.today) _taskRow(r, listNames),
                            ],
                          ),
                        ),
                      if (t.done.isNotEmpty)
                        TgGroup(
                          TgGroupProps(title: 'Done', children: [for (final r in t.done) _taskRow(r, listNames)]),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
