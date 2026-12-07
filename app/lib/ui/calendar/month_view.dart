import 'package:flutter/material.dart';

import '../../data/repos/calendar_repo.dart';
import '../components/components.dart';
import 'layout.dart';
import 'week_view.dart';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String monthShort(int month) => _months[month - 1];

/// The month grid. Each cell shows two chips and "+N more".
class MonthView extends StatelessWidget {
  const MonthView({
    super.key,
    required this.month,
    required this.weekStart,
    required this.range,
    required this.callbacks,
    required this.onPickDay,
  });

  final DateTime month;
  final int weekStart;
  final CalendarRange range;
  final CalendarCallbacks callbacks;
  final ValueChanged<DateTime> onPickDay;

  /// The label of a cell: the month name joins the number on the first
  /// cell of the grid and on the first day of the next month.
  String? _label(DateTime d, DateTime first) {
    if (d.month == month.month) return null;
    if (d == first || d.day == 1) return '${monthShort(d.month)} ${d.day}';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final grid = monthGrid(month.year, month.month, weekStart);
    final today = dayOf(callbacks.now);
    final theme = Theme.of(context);
    final line = BorderSide(color: theme.dividerColor);
    String? time(CalendarItem i) => i.allDay
        ? null
        : '${i.start.hour.toString().padLeft(2, '0')}:${i.start.minute.toString().padLeft(2, '0')}';
    return Column(
      key: const ValueKey('month-view'),
      children: [
        Row(
          children: [
            for (final d in grid.first)
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    border: Border(right: line, bottom: line),
                  ),
                  child: Text(dayName(d), style: theme.textTheme.labelMedium),
                ),
              ),
          ],
        ),
        Expanded(
          child: Column(
            children: [
              for (final week in grid)
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final d in week)
                        Expanded(
                          child: Builder(
                            builder: (_) {
                              final cell = cellContent(itemsOnDay(range, d));
                              return ClipRect(
                                child: TgDayCell(
                                  TgDayCellProps(
                                    day: d.day,
                                    label: _label(d, grid.first.first),
                                    semanticsLabel:
                                        '${dayName(d)} ${d.day} ${monthShort(d.month)}',
                                    isToday: d == today,
                                    inMonth: d.month == month.month,
                                    moreCount: cell.more,
                                    onTap: () => onPickDay(d),
                                    chips: [
                                      for (final i in cell.shown)
                                        TgEventChip(
                                          TgEventChipProps(
                                            title: i.title,
                                            colorKey: i.colorKey,
                                            time: time(i),
                                            task:
                                                i.kind == CalendarItemKind.task,
                                            done: i.done,
                                            onTap: () => callbacks.onTap(i),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
