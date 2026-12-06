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
          Row(
            key: const ValueKey('week-strip'),
            children: [
              for (final d in days)
                Expanded(
                  child: TgButton(
                    TgButtonProps(
                      label: '${dayName(d).substring(0, 1)} ${d.day}',
                      semanticsLabel: '${dayName(d)} ${d.day}',
                      variant: d == day
                          ? TgButtonVariant.primary
                          : TgButtonVariant.text,
                      onPressed: () => onPickDay(d),
                    ),
                  ),
                ),
            ],
          ),
        Expanded(
          child: TimeGrid(days: [day], range: dayRange, callbacks: callbacks),
        ),
      ],
    );
  }
}
