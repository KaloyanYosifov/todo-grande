import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_scope.dart';
import '../../app/router.dart';
import '../../data/db/app_database.dart';
import '../../data/repos/calendar_repo.dart';
import '../../data/repos/tasks_repo.dart';
import '../../domain/quick_add.dart' show addDays, formatDate, hhmm;
import '../calendar/day_view.dart';
import '../calendar/layout.dart';
import '../calendar/month_view.dart';
import '../calendar/week_view.dart';
import '../components/components.dart';
import '../shell.dart';
import '../widgets/sheet_dialog.dart';
import '../widgets/watch.dart';
import 'task_sheet.dart';

enum CalendarViewKind { day, week, month }

/// The calendar: the day, week and month views of the tasks with a date and
/// the events of the shown calendars. The view and the date are in
/// the URL: `/calendar?view=week&date=2026-12-07`.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key, this.view, this.date});

  final String? view;
  final String? date;

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  Stream<CalendarRange>? _range;
  (DateTime, DateTime)? _rangeKey;

  CalendarViewKind _view(BuildContext context) {
    if (isPhone(context)) return CalendarViewKind.day;
    return CalendarViewKind.values
            .where((v) => v.name == widget.view)
            .firstOrNull ??
        CalendarViewKind.week;
  }

  DateTime _anchor(AppServices s) =>
      dayOf(DateTime.tryParse(widget.date ?? '') ?? s.now());

  (DateTime, DateTime) _bounds(
    CalendarViewKind view,
    DateTime anchor,
    int weekStart,
  ) => switch (view) {
    CalendarViewKind.day => (anchor, addDays(anchor, 1)),
    CalendarViewKind.week => () {
      final start = weekStartDay(anchor, weekStart);
      return (start, addDays(start, 7));
    }(),
    CalendarViewKind.month => () {
      final grid = monthGrid(anchor.year, anchor.month, weekStart);
      return (grid.first.first, addDays(grid.last.last, 1));
    }(),
  };

  void _go(CalendarViewKind view, DateTime date) => context.go(
    '${Routes.calendar}?view=${view.name}&date=${formatDate(date)}',
  );

  DateTime _step(CalendarViewKind view, DateTime anchor, int by) =>
      switch (view) {
        CalendarViewKind.day => DateTime(
          anchor.year,
          anchor.month,
          anchor.day + by,
        ),
        CalendarViewKind.week => DateTime(
          anchor.year,
          anchor.month,
          anchor.day + 7 * by,
        ),
        CalendarViewKind.month => DateTime(anchor.year, anchor.month + by, 1),
      };

  /// The day view names the day. The week and month views name the month;
  /// a week across two months names both.
  String _title(
    CalendarViewKind view,
    DateTime anchor,
    int weekStart, {
    required bool phone,
  }) {
    const names = [
      'January', 'February', 'March', 'April', 'May', 'June', //
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    switch (view) {
      case CalendarViewKind.day:
        final day =
            '${dayName(anchor)} ${anchor.day} ${monthShort(anchor.month)}';
        return phone ? day : '$day ${anchor.year}';
      case CalendarViewKind.month:
        return '${names[anchor.month - 1]} ${anchor.year}';
      case CalendarViewKind.week:
        final a = weekStartDay(anchor, weekStart);
        final b = addDays(a, 6);
        if (a.year != b.year) {
          return '${monthShort(a.month)} ${a.year} – ${monthShort(b.month)} ${b.year}';
        }
        if (a.month != b.month) {
          return '${monthShort(a.month)} – ${monthShort(b.month)} ${b.year}';
        }
        return '${names[b.month - 1]} ${b.year}';
    }
  }

  /// The titles of the view in the year of [anchor]. "Wed" is the widest day
  /// name, so the day view needs only one Wednesday with two digits per month.
  List<String> _titleOptions(
    CalendarViewKind view,
    DateTime anchor,
    int weekStart, {
    required bool phone,
  }) {
    final year = anchor.year;
    final days = view == CalendarViewKind.day
        ? [
            for (var m = 1; m <= 12; m++)
              DateTime(
                year,
                m,
                10 + (DateTime.wednesday - DateTime(year, m, 10).weekday) % 7,
              ),
          ]
        : [for (var w = 0; w <= 52; w++) DateTime(year, 1, 1 + w * 7)];
    return {for (final d in days) _title(view, d, weekStart, phone: phone)}
        .toList();
  }

  Future<void> _tap(CalendarItem item) async {
    if (item.kind == CalendarItemKind.task) {
      await showTaskSheet(context, taskId: item.id);
      return;
    }
    final when = item.allDay
        ? 'all day'
        : '${hhmm(item.start)} – ${hhmm(item.end)}';
    await showSheetDialog<void>(
      context: context,
      builder: (dialog) => TgSheet(
        TgSheetProps(
          title: item.title,
          child: TgGroup(
            TgGroupProps(
              title: '',
              children: [
                TgFormRow(
                  TgFormRowProps(
                    label: 'Calendar',
                    icon: Icons.event_outlined,
                    child: Text(item.calendarName ?? ''),
                  ),
                ),
                TgFormRow(
                  TgFormRowProps(
                    label: 'When',
                    icon: Icons.schedule,
                    child: Text(when),
                  ),
                ),
                if (item.location != null)
                  TgFormRow(
                    TgFormRowProps(
                      label: 'Where',
                      icon: Icons.place_outlined,
                      child: Text(item.location!),
                    ),
                  ),
                TgFormRow(
                  TgFormRowProps(
                    label: item.source ?? '',
                    icon: Icons.cloud_outlined,
                    child: const Align(
                      alignment: Alignment.centerRight,
                      child: TgBadge(TgBadgeProps(text: 'read only')),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TgButton(
              TgButtonProps(
                label: 'Close',
                variant: TgButtonVariant.text,
                onPressed: () => Navigator.of(dialog).pop(),
              ),
            ),
            TgButton(
              TgButtonProps(
                label: 'Make task',
                semanticsLabel: 'Make task',
                onPressed: () {
                  Navigator.of(dialog).pop();
                  showTaskSheet(
                    context,
                    draft: TaskDraft(
                      listId: '',
                      title: item.title,
                      date: formatDate(item.start),
                      time: item.allDay ? null : hhmm(item.start),
                      durationMin: item.allDay
                          ? null
                          : item.end.difference(item.start).inMinutes,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _move(CalendarItem task, DateTime start) =>
      AppScope.of(context).tasks.update(
        task.id,
        TasksTableCompanion(
          date: Value(formatDate(start)),
          time: Value(task.allDay ? null : hhmm(start)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Watch<UserSettingsRow?>(
      stream: () => s.settings.watchSettings(),
      builder: (context, settingsSnap) {
        final weekStart = settingsSnap.data?.weekStart ?? DateTime.monday;
        final view = _view(context);
        final anchor = _anchor(s);
        final bounds = _bounds(view, anchor, weekStart);
        if (_rangeKey != bounds) {
          _rangeKey = bounds;
          _range = s.calendar.watchRange(bounds.$1, bounds.$2);
        }
        final phone = isPhone(context);
        final callbacks = CalendarCallbacks(
          onTap: _tap,
          onMove: _move,
          now: s.now(),
        );
        return TgPage(
          TgPageProps(
            title: _title(view, anchor, weekStart, phone: phone),
            titleOptions: _titleOptions(view, anchor, weekStart, phone: phone),
            header: const PhoneSyncLabel(),
            navigation: [
              TgButton(
                TgButtonProps(
                  label: '‹',
                  semanticsLabel: 'Previous',
                  variant: TgButtonVariant.round,
                  onPressed: () => _go(view, _step(view, anchor, -1)),
                ),
              ),
              TgButton(
                TgButtonProps(
                  label: '›',
                  semanticsLabel: 'Next',
                  variant: TgButtonVariant.round,
                  onPressed: () => _go(view, _step(view, anchor, 1)),
                ),
              ),
              TgButton(
                TgButtonProps(
                  label: 'Today',
                  semanticsLabel: 'Go to today',
                  variant: TgButtonVariant.secondary,
                  onPressed: () => _go(view, s.now()),
                ),
              ),
            ],
            actions: [
              if (phone)
                TgButton(
                  TgButtonProps(
                    label: '+',
                    semanticsLabel: 'Add task',
                    variant: TgButtonVariant.round,
                    onPressed: () => showTaskSheet(
                      context,
                      draft: TaskDraft(
                        listId: '',
                        title: '',
                        date: formatDate(anchor),
                      ),
                    ),
                  ),
                )
              else
                TgTabs(
                  TgTabsProps(
                    tabs: const ['Day', 'Week', 'Month'],
                    selected: view.index,
                    label: 'View',
                    onSelect: (i) => _go(CalendarViewKind.values[i], anchor),
                  ),
                ),
            ],
            body: StreamBuilder<CalendarRange>(
              stream: _range,
              builder: (context, snap) {
                final range =
                    snap.data ?? const CalendarRange(allDay: [], timed: []);
                final Widget body = switch (view) {
                  CalendarViewKind.day => DayView(
                    day: anchor,
                    weekStart: weekStartDay(anchor, weekStart),
                    range: range,
                    callbacks: callbacks,
                    showWeekStrip: phone,
                    onPickDay: (d) => _go(CalendarViewKind.day, d),
                  ),
                  CalendarViewKind.week => WeekView(
                    weekStart: bounds.$1,
                    range: range,
                    callbacks: callbacks,
                  ),
                  CalendarViewKind.month => MonthView(
                    month: anchor,
                    weekStart: weekStart,
                    range: range,
                    callbacks: callbacks,
                    onPickDay: (d) => _go(CalendarViewKind.day, d),
                  ),
                };
                if (phone) return body;
                return Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                  child: TgPanel(TgPanelProps(child: body)),
                );
              },
            ),
          ),
        );
      },
    );
  }
}
