import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/repos/calendar_repo.dart';
import 'package:todo_grande/ui/calendar/layout.dart';

CalendarItem item(
  String id,
  DateTime start,
  DateTime end, {
  bool allDay = false,
}) => CalendarItem(
  kind: CalendarItemKind.event,
  id: id,
  title: id,
  start: start,
  end: end,
  allDay: allDay,
  colorKey: 'work',
);

void main() {
  DateTime at(int h, [int m = 0]) => DateTime(2026, 12, 7, h, m);

  test('overlapping items share the width', () {
    final two = layoutDay([
      item('a', at(9), at(10)),
      item('b', at(9, 30), at(11)),
    ]);
    expect(
      [for (final p in two) (p.item.id, p.column, p.columns)],
      [('a', 0, 2), ('b', 1, 2)],
    );
    final three = layoutDay([
      item('a', at(9), at(12)),
      item('b', at(9), at(10)),
      item('c', at(9, 30), at(11)),
    ]);
    expect(
      [for (final p in three) (p.column, p.columns)],
      [(0, 3), (1, 3), (2, 3)],
    );
    final apart = layoutDay([
      item('a', at(9), at(10)),
      item('b', at(10), at(11)),
    ]);
    expect([for (final p in apart) (p.column, p.columns)], [(0, 1), (0, 1)]);
  });

  test('a 09:00 to 11:30 item with 44 px per hour from 08:00 has top 44 and height 110', () {
    final box = verticalBox(at(9), at(11, 30), hourHeight: 44, startHour: 8);
    expect(box.top, 44);
    expect(box.height, 110);
  });

  test('a Wed to Sun all-day item spans columns 3 to 7 of a Monday week', () {
    final span = weekSpan(
      item('trip', DateTime(2026, 12, 9), DateTime(2026, 12, 14), allDay: true),
      weekStartDay(DateTime(2026, 12, 9), DateTime.monday),
    );
    expect((span!.first, span.last), (3, 7));
  });

  test(
    'all-day items on different days share a row, overlapping ones do not',
    () {
      DateTime d(int day) => DateTime(2026, 12, day);
      final lanes = allDayLanes(
        [
          item('fri', d(11), d(12), allDay: true),
          item('sat', d(12), d(13), allDay: true),
          item('trip', d(10), d(13), allDay: true),
        ],
        d(7),
        7,
      );
      expect(
        [
          for (final l in lanes) [for (final s in l) s.item.id],
        ],
        [
          ['fri', 'sat'],
          ['trip'],
        ],
      );
    },
  );

  test('the month grid of December 2026 with Monday first has 5 rows from Nov 30 to Jan 3', () {
    final grid = monthGrid(2026, 12, DateTime.monday);
    expect(grid, hasLength(5));
    expect(grid.first.first, DateTime(2026, 11, 30));
    expect(grid.last.last, DateTime(2027, 1, 3));
    expect(grid.every((row) => row.length == 7), isTrue);
  });

  test('a day cell with 4 items shows 2 chips and +2 more', () {
    final items = [
      for (var i = 0; i < 4; i++) item('e$i', at(9 + i), at(10 + i)),
    ];
    final cell = cellContent(items, maxChips: 2);
    expect(cell.shown.map((i) => i.id), ['e0', 'e1']);
    expect(cell.more, 2);
  });
}
