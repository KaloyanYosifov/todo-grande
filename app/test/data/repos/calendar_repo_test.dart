import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart';
import 'package:todo_grande/data/db/app_database.dart';
import 'package:todo_grande/data/repos/calendar_repo.dart';
import 'package:todo_grande/data/repos/tasks_repo.dart';

import 'test_db.dart';

void main() {
  late PowerSyncDatabase ps;
  late CalendarRepo repo;
  late AppDatabase db;

  setUp(() async {
    final (p, d) = await openTestDb();
    ps = p;
    db = d;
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

  test('an event and a move know their provider', () async {
    await ps.execute(
      'INSERT INTO calendars (id, user_id, google_calendar_id, provider, name, shown, is_app_calendar) '
      "VALUES ('a1', 'u1', 'https://caldav.icloud.com/1/home/', 'apple', 'Home', 1, 0)",
    );
    await ps.execute(
      'INSERT INTO calendar_events (id, user_id, calendar_id, google_event_id, title, start_at, end_at, all_day) '
      "VALUES ('e9', 'u1', 'a1', 'x', 'Yoga', '2026-12-08', '2026-12-09', 1)",
    );
    await ps.execute(
      "UPDATE tasks SET updated_at = '2026-12-07T10:00:00Z' WHERE id = 't1'",
    );
    await ps.execute(
      'INSERT INTO task_events (id, task_id, user_id, status, updated_at) '
      "VALUES ('m1', 't1', 'u1', 'ok', '2026-12-07T10:00:00Z')",
    );
    await ps.execute(
      'INSERT INTO apple_task_events (id, task_id, user_id, href, status, updated_at) '
      "VALUES ('m2', 't1', 'u1', 'h', 'ok', '2026-12-07T11:00:00Z')",
    );
    final range = await repo
        .watchRange(DateTime(2026, 12, 7), DateTime(2026, 12, 14))
        .first;
    final yoga = range.allDay.firstWhere((i) => i.title == 'Yoga');
    expect(yoga.source, 'Apple');
    expect(range.timed[0].source, 'Google');
    expect(range.timed[1].movedIn, 'Apple');
    expect(range.timed[1].movedAt, DateTime.utc(2026, 12, 7, 11));
  });

  test('watchRange leaves out the open tasks of a stopped repeat', () async {
    await ps.execute(
      'INSERT INTO repeats (id, list_id, mode, unit, every, start_date, title, created_by, deleted_at) VALUES '
      "('live', 'inbox', 'fixed', 'day', 1, '2026-12-08', 'Water', 'u1', NULL), "
      "('stopped', 'inbox', 'fixed', 'day', 1, '2026-12-08', 'Bins', 'u1', '2026-12-07T10:00:00Z')",
    );
    await ps.execute(
      'INSERT INTO tasks (id, list_id, title, date, done_at, created_by, repeat_id, repeat_date) VALUES '
      "('w1', 'inbox', 'Water 1', '2026-12-08', NULL, 'u1', 'live', '2026-12-08'), "
      "('w2', 'inbox', 'Water 2', '2026-12-09', NULL, 'u1', 'live', '2026-12-09'), "
      "('b1', 'inbox', 'Bins done', '2026-12-08', '2026-12-08T10:00:00Z', 'u1', 'stopped', '2026-12-08'), "
      "('b2', 'inbox', 'Bins open', '2026-12-09', NULL, 'u1', 'stopped', '2026-12-09')",
    );
    final range = await repo
        .watchRange(DateTime(2026, 12, 7), DateTime(2026, 12, 14))
        .first;
    final titles = range.allDay.map((i) => i.title);
    expect(titles, containsAll(['Water 1', 'Water 2', 'Bins done']));
    expect(titles, isNot(contains('Bins open')));
  });

  test('watchRange leaves out the dates that another repeat took', () async {
    await ps.execute(
      'INSERT INTO repeats (id, list_id, mode, unit, every, start_date, title, created_by, replaces_id, replaces_from) VALUES '
      "('old', 'inbox', 'fixed', 'day', 1, '2026-12-08', 'Water', 'u1', NULL, NULL), "
      "('new', 'inbox', 'fixed', 'day', 1, '2026-12-09', 'Plants', 'u1', 'old', '2026-12-09')",
    );
    await ps.execute(
      'INSERT INTO tasks (id, list_id, title, date, created_by, repeat_id, repeat_date) VALUES '
      "('w1', 'inbox', 'Water 1', '2026-12-08', 'u1', 'old', '2026-12-08'), "
      "('w2', 'inbox', 'Water 2', '2026-12-10', 'u1', 'old', '2026-12-10'), "
      "('p1', 'inbox', 'Plants 1', '2026-12-09', 'u1', 'new', '2026-12-09')",
    );
    final range = await repo
        .watchRange(DateTime(2026, 12, 7), DateTime(2026, 12, 14))
        .first;
    final titles = range.allDay.map((i) => i.title);
    expect(titles, containsAll(['Water 1', 'Plants 1']));
    expect(titles, isNot(contains('Water 2')));
  });

  test('watchRange follows a stop of a repeat', () async {
    await ps.execute(
      'INSERT INTO repeats (id, list_id, mode, unit, every, start_date, title, created_by) '
      "VALUES ('r1', 'inbox', 'fixed', 'day', 1, '2026-12-08', 'Bins', 'u1')",
    );
    await ps.execute(
      'INSERT INTO tasks (id, list_id, title, date, created_by, repeat_id, repeat_date) '
      "VALUES ('b1', 'inbox', 'Bins', '2026-12-08', 'u1', 'r1', '2026-12-08')",
    );
    bool hasBins(CalendarRange r) => r.allDay.any((i) => i.title == 'Bins');
    final seen = expectLater(
      repo
          .watchRange(DateTime(2026, 12, 7), DateTime(2026, 12, 14))
          .map(hasBins),
      emitsInOrder([true, emitsThrough(false)]),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await ps.execute("UPDATE repeats SET deleted_at = 'x' WHERE id = 'r1'");
    await seen;
  });

  test('watchRange sees a new event while Today is open', () async {
    final today = TasksRepo(db, userId: () => 'u1').watchToday().listen((_) {});
    addTearDown(today.cancel);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    bool hasYoga(CalendarRange r) => r.allDay.any((i) => i.title == 'Yoga');
    final seen = expectLater(
      repo
          .watchRange(DateTime(2026, 12, 7), DateTime(2026, 12, 14))
          .map(hasYoga),
      emitsInOrder([false, emitsThrough(true)]),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await ps.execute(
      'INSERT INTO calendar_events (id, user_id, calendar_id, google_event_id, title, start_at, end_at, all_day) '
      "VALUES ('e9', 'u1', 'c1', 'g9', 'Yoga', '2026-12-08', '2026-12-09', 1)",
    );
    await seen;
  });
}
