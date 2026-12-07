import 'package:flutter/material.dart';

import '../../data/repos/calendar_repo.dart';
import '../components/components.dart';
import 'layout.dart';
import 'week_view.dart';

/// One day on the hour grid. On a phone it has the week strip above it.
class DayView extends StatelessWidget {
  const DayView({
    super.key,
    required this.day,
    required this.weekStart,
    required this.range,
    required this.callbacks,
    required this.onPickDay,
    this.showWeekStrip = false,
  });

  final DateTime day;
  final DateTime weekStart;
  final CalendarRange range;
  final CalendarCallbacks callbacks;
  final ValueChanged<DateTime> onPickDay;
  final bool showWeekStrip;

  @override
  Widget build(BuildContext context) {
    final dayRange = CalendarRange(
      allDay: [
        for (final i in range.allDay)
          if (itemsOnDay(range, day).contains(i)) i,
      ],
      timed: [
        for (final i in range.timed)
          if (itemsOnDay(range, day).contains(i)) i,
      ],
    );
    final days = [
      for (var i = 0; i < 7; i++)
        DateTime(weekStart.year, weekStart.month, weekStart.day + i),
    ];
    return Column(
      key: const ValueKey('day-view'),
      children: [
        if (showWeekStrip)
          Padding(
            key: const ValueKey('week-strip'),
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: TgWeekStrip(
              TgWeekStripProps(
                letters: [for (final d in days) dayName(d).substring(0, 1)],
                days: [for (final d in days) '${d.day}'],
                semanticsLabels: [
                  for (final d in days) '${dayName(d)} ${d.day}',
                ],
                selected: days.indexOf(day),
                onSelect: (i) => onPickDay(days[i]),
              ),
            ),
          ),
        Expanded(
          child: TimeGrid(
            days: [day],
            range: dayRange,
            callbacks: callbacks,
            showHeader: !showWeekStrip,
          ),
        ),
      ],
    );
  }
}
