import 'package:flutter/material.dart';

import '../../data/repos/calendar_repo.dart';
import '../../domain/quick_add.dart' show addDays, formatDate, hhmm;
import '../components/components.dart';
import 'layout.dart';

const hourHeight = 44.0;
const _labelWidth = 52.0;

/// The space above 00:00, so that the first hour label fits.
const _gridTop = 8.0;
const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String dayName(DateTime d) => _dayNames[d.weekday - 1];

/// Calls back with an item: a tap, or a task that moved to a new start.
class CalendarCallbacks {
  const CalendarCallbacks({
    required this.onTap,
    required this.onMove,
    required this.now,
  });

  final ValueChanged<CalendarItem> onTap;
  final void Function(CalendarItem task, DateTime newStart) onMove;
  final DateTime now;

  /// A task that a calendar moved in the last 24 hours has a dashed border.
  bool dashed(CalendarItem i) {
    final moved = i.movedAt;
    return i.kind == CalendarItemKind.task &&
        moved != null &&
        now.difference(moved) < const Duration(hours: 24);
  }
}

/// The hour grid of some days, from 00:00 to 24:00. It opens at 08:00. A task
/// block moves with a drag: across days and in steps of 15 minutes.
class TimeGrid extends StatefulWidget {
  const TimeGrid({
    super.key,
    required this.days,
    required this.range,
    required this.callbacks,
    this.showHeader = true,
  });

  final List<DateTime> days;

  /// Shows the day names and numbers above the grid.
  final bool showHeader;
  final CalendarRange range;
  final CalendarCallbacks callbacks;

  @override
  State<TimeGrid> createState() => _TimeGridState();
}

class _TimeGridState extends State<TimeGrid> {
  final _scroll = ScrollController(initialScrollOffset: 8 * hourHeight);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _allDay() {
    final count = widget.days.length;
    final rows = <Widget>[];
    for (final lane in allDayLanes(
      widget.range.allDay,
      widget.days.first,
      count,
    )) {
      var next = 1;
      final children = <Widget>[];
      for (final s in lane) {
        if (s.first > next) children.add(Spacer(flex: s.first - next));
        children.add(
          Expanded(
            flex: s.last - s.first + 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: TgEventChip(
                TgEventChipProps(
                  title: s.item.title,
                  colorKey: s.item.colorKey,
                  task: s.item.kind == CalendarItemKind.task,
                  done: s.item.done,
                  onTap: () => widget.callbacks.onTap(s.item),
                ),
              ),
            ),
          ),
        );
        next = s.last + 1;
      }
      if (next <= count) children.add(Spacer(flex: count - next + 1));
      rows.add(Row(children: children));
    }
    final line = BorderSide(color: Theme.of(context).dividerColor);
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(bottom: line)),
      child: Stack(
        children: [
          Positioned.fill(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: _labelWidth,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Text(
                      'all day',
                      textAlign: TextAlign.right,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
                for (var i = 0; i < count; i++)
                  Expanded(
                    child: DecoratedBox(
                      decoration: BoxDecoration(border: Border(left: line)),
                    ),
                  ),
              ],
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(_labelWidth, 3, 0, 1),
            constraints: const BoxConstraints(minHeight: 26),
            child: Column(children: rows),
          ),
        ],
      ),
    );
  }

  Widget _header(DateTime today) {
    final theme = Theme.of(context);
    final line = BorderSide(color: theme.dividerColor);
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(bottom: line)),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(width: _labelWidth),
            for (final d in widget.days)
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(border: Border(left: line)),
                  child: Column(
                    children: [
                      Text(dayName(d), style: theme.textTheme.labelMedium),
                      Text(
                        '${d.day}',
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: d == today ? theme.colorScheme.primary : null,
                          fontWeight: d == today ? FontWeight.w700 : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _block(CalendarItem item, double columnWidth) {
    final block = TgEventBlock(
      TgEventBlockProps(
        title: item.title,
        subtitle: item.allDay
            ? null
            : '${hhmm(item.start)} to ${hhmm(item.end)}',
        detail: widget.callbacks.dashed(item)
            ? 'moved in ${item.movedIn}'
            : item.calendarName,
        colorKey: item.colorKey,
        dashed: widget.callbacks.dashed(item),
        done: item.done,
        task: item.kind == CalendarItemKind.task,
        onTap: () => widget.callbacks.onTap(item),
      ),
    );
    if (item.kind != CalendarItemKind.task) return block;
    // A Draggable wins against the vertical scroll on a diagonal move. The
    // drop place comes from the move of the block, so no target is needed.
    return Builder(
      builder: (blockContext) {
        var origin = Offset.zero;
        return Draggable<CalendarItem>(
          data: item,
          onDragStarted: () {
            final box = blockContext.findRenderObject() as RenderBox?;
            origin = box?.localToGlobal(Offset.zero) ?? Offset.zero;
          },
          onDragEnd: (details) {
            final delta = details.offset - origin;
            final days = (delta.dx / columnWidth).round();
            final minutes = (delta.dy / hourHeight * 4).round() * 15;
            if (days == 0 && minutes == 0) return;
            widget.callbacks.onMove(
              item,
              DateTime(
                item.start.year,
                item.start.month,
                item.start.day + days,
                item.start.hour,
                item.start.minute + minutes,
              ),
            );
          },
          feedback: Material(
            type: MaterialType.transparency,
            child: SizedBox(
              width:
                  (blockContext.findRenderObject() as RenderBox?)?.size.width ??
                  columnWidth,
              height:
                  (blockContext.findRenderObject() as RenderBox?)
                      ?.size
                      .height ??
                  hourHeight,
              child: Opacity(opacity: 0.8, child: block),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.3, child: block),
          child: block,
        );
      },
    );
  }

  Widget _column(DateTime day) {
    final next = addDays(day, 1);
    final timed = [
      for (final i in widget.range.timed)
        if (!i.start.isBefore(day) && i.start.isBefore(next)) i,
    ];
    return LayoutBuilder(
      key: ValueKey('day-column-${formatDate(day)}'),
      builder: (context, box) {
        final width = box.maxWidth;
        final line = BorderSide(color: Theme.of(context).dividerColor);
        return Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(border: Border(left: line)),
              ),
            ),
            for (var h = 0; h < 24; h++)
              Positioned(
                top: h * hourHeight,
                left: 0,
                right: 0,
                child: Divider(height: 1, color: line.color),
              ),
            for (final p in layoutDay(timed))
              Builder(
                builder: (_) {
                  final v = verticalBox(
                    p.item.start,
                    p.item.end,
                    hourHeight: hourHeight,
                  );
                  return Positioned(
                    top: v.top,
                    height: v.height,
                    left: width * p.column / p.columns + 3,
                    width: width / p.columns - 6,
                    child: _block(p.item, width),
                  );
                },
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final today = dayOf(widget.callbacks.now);
    final labelStyle = Theme.of(context).textTheme.bodySmall;
    return Column(
      children: [
        if (widget.showHeader) _header(today),
        _allDay(),
        Expanded(
          child: SingleChildScrollView(
            controller: _scroll,
            child: SizedBox(
              height: 24 * hourHeight + _gridTop,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: _labelWidth,
                    child: Stack(
                      children: [
                        // Each label sits on the line of its hour.
                        for (var h = 0; h < 24; h++)
                          Positioned(
                            top: _gridTop + h * hourHeight - 7,
                            left: 0,
                            right: 8,
                            child: Text(
                              '${h.toString().padLeft(2, '0')}:00',
                              textAlign: TextAlign.right,
                              style: labelStyle,
                            ),
                          ),
                      ],
                    ),
                  ),
                  for (final d in widget.days)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: _gridTop),
                        child: _column(d),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The week view: seven days on the hour grid.
class WeekView extends StatelessWidget {
  const WeekView({
    super.key,
    required this.weekStart,
    required this.range,
    required this.callbacks,
  });

  final DateTime weekStart;
  final CalendarRange range;
  final CalendarCallbacks callbacks;

  @override
  Widget build(BuildContext context) => TimeGrid(
    key: const ValueKey('week-view'),
    days: [
      for (var i = 0; i < 7; i++)
        DateTime(weekStart.year, weekStart.month, weekStart.day + i),
    ],
    range: range,
    callbacks: callbacks,
  );
}
