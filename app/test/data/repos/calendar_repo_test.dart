import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart';
import 'package:todo_grande/data/db/app_database.dart';
import 'package:todo_grande/data/repos/calendar_repo.dart';

import 'test_db.dart';

void main() {
  late PowerSyncDatabase ps;
  late CalendarRepo repo;

  setUp(() async {
    final (p, AppDatabase db) = await openTestDb();
    ps = p;
    repo = CalendarRepo(db);
    await ps.execute(
      'INSERT INTO calendars (id, user_id, google_calendar_id, name, color, shown, is_app_calendar) VALUES '
      "('c1', 'u1', 'work@x', 'Work', 'work', 1, 0), ('c2', 'u1', 'hidden@x', 'Hidden', NULL, 0, 0)",
    );
    await ps.execute(
      'INSERT INTO calendar_events (id, user_id, calendar_id, google_event_id, title, start_at, end_at, all_day) VALUES '
      "('e1', 'u1', 'c1', 'g1', 'Standup', '${DateTime(2026, 12, 7, 9).toUtc().toIso8601String()}', "
      "'${DateTime(2026, 12, 7, 9, 15).toUtc().toIso8601String()}', 0), "
      "('e2', 'u1', 'c1', 'g2', 'Trip', '2026-12-09', '2026-12-12', 1), "
      "('e3', 'u1', 'c2', 'g3', 'Secret', '${DateTime(2026, 12, 7, 11).toUtc().toIso8601String()}', "
      "'${DateTime(2026, 12, 7, 12).toUtc().toIso8601String()}', 0), "
      "('e4', 'u1', 'c1', 'g4', 'Next month', '2027-01-20', '2027-01-21', 1)",
    );
    await ps.execute(
      'INSERT INTO tasks (id, list_id, title, date, time, duration_min, created_by) VALUES '
      "('t1', 'inbox', 'Dentist', '2026-12-08', '08:30', 30, 'u1'), "
      "('t2', 'inbox', 'Pay rent', '2026-12-10', NULL, NULL, 'u1'), "
      "('t3', 'inbox', 'No date', NULL, NULL, NULL, 'u1')",
    );
  });

  test(
    'watchRange merges dated tasks and the events of shown calendars',
    () async {
      final range = await repo
          .watchRange(DateTime(2026, 12, 7), DateTime(2026, 12, 14))
          .first;
      expect(range.timed.map((i) => i.title), ['Standup', 'Dentist']);
      expect(range.allDay.map((i) => i.title), ['Trip', 'Pay rent']);

      final dentist = range.timed[1];
      expect(dentist.kind, CalendarItemKind.task);
      expect(dentist.id, 't1');
      expect(dentist.colorKey, 'task');
      expect(dentist.start, DateTime(2026, 12, 8, 8, 30));
      expect(dentist.end, DateTime(2026, 12, 8, 9));

      final standup = range.timed[0];
      expect(standup.kind, CalendarItemKind.event);
      expect(standup.colorKey, 'work');
      expect(standup.start, DateTime(2026, 12, 7, 9));
      expect(standup.end, DateTime(2026, 12, 7, 9, 15));

      final trip = range.allDay[0];
      expect(trip.start, DateTime(2026, 12, 9));
      expect(trip.end, DateTime(2026, 12, 12));
    },
  );
}
