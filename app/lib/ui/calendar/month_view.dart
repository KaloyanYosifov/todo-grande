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

  @override
  Widget build(BuildContext context) {
    final grid = monthGrid(month.year, month.month, weekStart);
    final today = dayOf(callbacks.now);
    return Column(
      key: const ValueKey('month-view'),
      children: [
        Row(
          children: [
            for (final d in grid.first)
              Expanded(child: Center(child: Text(dayName(d)))),
          ],
        ),
        Expanded(
          child: DecoratedBox(
            // The cells draw their right and bottom lines.
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: Theme.of(context).dividerColor),
                top: BorderSide(color: Theme.of(context).dividerColor),
              ),
            ),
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
        ),
      ],
    );
  }
}
