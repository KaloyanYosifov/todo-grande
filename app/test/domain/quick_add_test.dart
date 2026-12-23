import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/domain/quick_add.dart';

void main() {
  // Sunday.
  final now = DateTime(2026, 12, 6, 10);
  const lists = [
    ListRef(id: 'inbox', name: 'Inbox', isInbox: true),
    ListRef(id: 'us', name: 'Us'),
  ];

  QuickAdd parse(String text) => parseQuickAdd(text, now, lists);

  test('weekday, time and list', () {
    final q = parse('Buy tickets fri 18:00 #us');
    expect(q.title, 'Buy tickets');
    expect(q.date, '2026-12-11');
    expect(q.time, '18:00');
    expect(q.listId, 'us');
  });

  test('addDays keeps the calendar day on a day with 25 hours', () {
    // In Europe/Sofia, 31 Oct 2027 has 25 hours. make test-app sets that zone.
    expect(formatDate(addDays(DateTime(2027, 10, 31), 1)), '2027-11-01');
    expect(formatDate(addDays(DateTime(2027, 3, 28), 1)), '2027-03-29');
    expect(formatDate(addDays(DateTime(2027, 11, 1), -1)), '2027-10-31');
  });

  test('tomorrow on a day with 25 hours', () {
    final q = parseQuickAdd('Call tomorrow', DateTime(2027, 10, 31, 9), lists);
    expect(q.date, '2027-11-01');
  });

  test('a default list replaces Inbox, and a tag still wins', () {
    expect(parseQuickAdd('Pack', now, lists, defaultListId: 'us').listId, 'us');
    expect(
      parseQuickAdd('Pack #inbox', now, lists, defaultListId: 'us').listId,
      'inbox',
    );
  });

  test('tomorrow with no time', () {
    final q = parse('Call landlord tomorrow');
    expect(q.title, 'Call landlord');
    expect(q.date, '2026-12-07');
    expect(q.time, isNull);
  });

  test('day and month', () {
    final q = parse('Pay rent 16.12');
    expect(q.title, 'Pay rent');
    expect(q.date, '2026-12-16');
  });

  test('ISO date, time and duration', () {
    final q = parse('Dentist 2026-12-10 08:30 30m');
    expect(q.title, 'Dentist');
    expect(q.date, '2026-12-10');
    expect(q.time, '08:30');
    expect(q.durationMin, 30);
  });

  test('only a title goes to Inbox', () {
    final q = parse('Gift ideas');
    expect(q.title, 'Gift ideas');
    expect(q.date, isNull);
    expect(q.listId, 'inbox');
  });

  test('an unknown tag stays in the title', () {
    final q = parse('#unknown thing');
    expect(q.title, '#unknown thing');
    expect(q.listId, 'inbox');
  });

  test('a reminder', () {
    final q = parse('remind 15m before standup 10:00');
    expect(q.title, 'standup');
    expect(q.reminderMin, 15);
    expect(q.durationMin, isNull);
    expect(q.time, '10:00');
  });

  // Each row is text, clock (null for now), title, date and time.
  void checkRows(List<(String, DateTime?, String, String?, String?)> rows) {
    for (final (text, clock, title, date, time) in rows) {
      final q = parseQuickAdd(text, clock ?? now, lists);
      expect(q.title, title, reason: text);
      expect(q.date, date, reason: text);
      expect(q.time, time, reason: text);
    }
  }

  test('relative phrases', () {
    checkRows([
      ('Call mom in 5 minutes', null, 'Call mom', '2026-12-06', '10:05'),
      ('Call mom in 5m', null, 'Call mom', '2026-12-06', '10:05'),
      ('Call mom in 5 min', null, 'Call mom', '2026-12-06', '10:05'),
      ('Call mom in 5min', null, 'Call mom', '2026-12-06', '10:05'),
      ('In an hour call mom', null, 'call mom', '2026-12-06', '11:00'),
      ('Tea in half an hour', null, 'Tea', '2026-12-06', '10:30'),
      (
        'Tea in 30 minutes',
        DateTime(2026, 12, 6, 23, 45),
        'Tea',
        '2026-12-07',
        '00:15',
      ),
      (
        'Tea in 5 minutes',
        DateTime(2026, 12, 6, 10, 0, 20),
        'Tea',
        '2026-12-06',
        '10:05',
      ),
      (
        'Tea in 5 minutes',
        DateTime(2026, 12, 6, 10, 0, 40),
        'Tea',
        '2026-12-06',
        '10:06',
      ),
      // In Europe/Sofia, the clock jumps from 03:00 to 04:00 on this day.
      (
        'Tea in 1 hour',
        DateTime(2027, 3, 28, 2, 30),
        'Tea',
        '2027-03-28',
        '04:30',
      ),
      (
        'Water plants in two days at 18:30',
        null,
        'Water plants',
        '2026-12-08',
        '18:30',
      ),
      ('Tax in 5 days', null, 'Tax', '2026-12-11', null),
      ('Tax in 2 weeks', null, 'Tax', '2026-12-20', null),
      ('Tax in 3 months', null, 'Tax', '2027-03-06', null),
      ('Tax in a month', DateTime(2027, 1, 31, 10), 'Tax', '2027-02-28', null),
      ('Put it in 0 days', null, 'Put it in 0 days', null, null),
      ('Put toys in a box', null, 'Put toys in a box', null, null),
    ]);
    expect(parse('Call mom in 5m').durationMin, isNull);
    final read = parse('Read 5m');
    expect(read.title, 'Read');
    expect(read.durationMin, 5);
  });

  test('an "in" phrase after a date or a time stays in the title', () {
    final dated = parse('Tax tomorrow in 5m');
    expect(dated.title, 'Tax in 5m');
    expect(dated.date, '2026-12-07');
    expect(dated.time, isNull);
    expect(dated.durationMin, isNull);
    final timed = parse('Call 15:00 in 5m');
    expect(timed.title, 'Call in 5m');
    expect(timed.date, '2026-12-06');
    expect(timed.time, '15:00');
    expect(timed.durationMin, isNull);
  });

  test('named days', () {
    checkRows([
      ('Dentist next monday at 13:00', null, 'Dentist', '2026-12-07', '13:00'),
      ('Run next sunday', null, 'Run', '2026-12-13', null),
      ('Run sunday', null, 'Run', '2026-12-06', null),
      ('Buy tickets friday 18:00', null, 'Buy tickets', '2026-12-11', '18:00'),
      ('Buy tickets on friday', null, 'Buy tickets', '2026-12-11', null),
      ('Plan next week', null, 'Plan', '2026-12-13', null),
      ('Plan next month', null, 'Plan', '2027-01-06', null),
      ('Gym tomorrow at 7:00', null, 'Gym', '2026-12-07', '07:00'),
      (
        'Meet Ana at home tomorrow',
        null,
        'Meet Ana at home',
        '2026-12-07',
        null,
      ),
      ('Try the next level', null, 'Try the next level', null, null),
    ]);
  });

  test('days of a month', () {
    checkRows([
      ('Pay rent on the 5th of may', null, 'Pay rent', '2027-05-05', null),
      ('Pay rent 5th may at 13:45', null, 'Pay rent', '2027-05-05', '13:45'),
      ('Pay rent on 11 dec', null, 'Pay rent', '2026-12-11', null),
      (
        'Party at 13:00 on the 11th of december',
        null,
        'Party',
        '2026-12-11',
        '13:00',
      ),
      ('Pay rent on 16.12', null, 'Pay rent', '2026-12-16', null),
      (
        'Party on the 31st of february',
        null,
        'Party on the 31st of february',
        null,
        null,
      ),
      ('Buy 5 may flowers', null, 'Buy 5 may flowers', null, null),
    ]);
  });

  test('a time with no date', () {
    expect(parse('Call 15:00').date, '2026-12-06');
    expect(parse('Call at 9:00').date, '2026-12-07');
    expect(parse('Call 10:00').date, '2026-12-06');
    expect(parse('Call today 9:00').date, '2026-12-06');
  });

  test('a time with no date goes to the shown day', () {
    final day = DateTime(2026, 12, 9);
    expect(parseQuickAdd('Gym 7:00', now, lists, day: day).date, '2026-12-09');
    expect(
      parseQuickAdd('Gym tomorrow 7:00', now, lists, day: day).date,
      '2026-12-07',
    );
    expect(parseQuickAdd('Gift ideas', now, lists, day: day).date, isNull);
  });

  test('defaultReminderMin', () {
    expect(defaultReminderMin('2026-12-06', null, now), isNull);
    expect(defaultReminderMin('2026-12-06', '10:15', now), 15);
    expect(defaultReminderMin('2026-12-06', '10:14', now), 0);
    expect(defaultReminderMin('2026-12-06', '09:00', now), 0);
    expect(defaultReminderMin('2026-12-07', '00:05', now), 15);
  });

  test('the parser uses the default reminder', () {
    expect(parse('Dentist tomorrow 9:00').reminderMin, 15);
    expect(parse('Call mom in 5 minutes').reminderMin, 0);
    expect(parse('Pay rent tomorrow').reminderMin, isNull);
    expect(parse('remind 30m before standup tomorrow 9:00').reminderMin, 30);
  });

  test('literal dates keep the date words in the title', () {
    final black = parseQuickAdd(
      'Black friday list 10:00',
      now,
      lists,
      readDates: false,
    );
    expect(black.title, 'Black friday list 10:00');
    expect(black.date, isNull);
    expect(black.time, isNull);
    expect(black.reminderMin, isNull);

    final call = parseQuickAdd(
      'Call mom in 5m #us',
      now,
      lists,
      readDates: false,
    );
    expect(call.title, 'Call mom in 5m');
    expect(call.listId, 'us');
    expect(call.durationMin, isNull);
  });

  test('numbers that are too large stay in the title', () {
    for (final text in [
      'Pay in 99999999999999999999 days',
      'Pay in 100000000 days',
      'Pay in 9999 years',
      'Read 99999999999999999999m',
      'Read 5000m',
    ]) {
      final q = parse(text);
      expect((q.title, q.date, q.durationMin), (text, null, null));
    }
    final q = parse('remind 99999999999999999999m before Gym 11:00');
    expect(q.title, 'remind 99999999999999999999m before Gym');
  });

  test('a task with no time has no reminder', () {
    expect(parse('Pay rent tomorrow remind 1h before').reminderMin, isNull);
    final q = parseQuickAdd(
      'Call mom 15:00 remind 30m before',
      now,
      lists,
      readDates: false,
    );
    expect((q.title, q.reminderMin), ('Call mom 15:00', null));
  });

  test('repeat phrases', () {
    // Each row is text, clock (null for now), title, date, time and the words
    // of the repeat.
    final rows = <(String, DateTime?, String, String?, String?, String?)>[
      (
        'Take out the bins every tue 20:00 #us',
        null,
        'Take out the bins',
        '2026-12-08',
        '20:00',
        'every Tuesday',
      ),
      (
        'Vitamins every day 18:00',
        null,
        'Vitamins',
        '2026-12-06',
        '18:00',
        'every day',
      ),
      (
        'Vitamins every day 8:00',
        null,
        'Vitamins',
        '2026-12-07',
        '08:00',
        'every day',
      ),
      (
        'Standup notes every weekday',
        null,
        'Standup notes',
        '2026-12-07',
        null,
        'every weekday',
      ),
      (
        'Gym every mon and thu 19:00',
        null,
        'Gym',
        '2026-12-07',
        '19:00',
        'every Monday and Thursday',
      ),
      (
        'Gym every monday, thursday',
        null,
        'Gym',
        '2026-12-07',
        null,
        'every Monday and Thursday',
      ),
      (
        'Brunch every sunday 11:00',
        null,
        'Brunch',
        '2026-12-06',
        '11:00',
        'every Sunday',
      ),
      (
        'Brunch every sunday 9:00',
        null,
        'Brunch',
        '2026-12-13',
        '09:00',
        'every Sunday',
      ),
      (
        'Clean the oven every 2 weeks',
        null,
        'Clean the oven',
        '2026-12-06',
        null,
        'every 2 weeks on Sunday',
      ),
      (
        'Clean the oven every 2 weeks friday',
        null,
        'Clean the oven',
        '2026-12-11',
        null,
        'every 2 weeks on Friday',
      ),
      (
        'Pay the rent every month on the 1st',
        null,
        'Pay the rent',
        '2027-01-01',
        null,
        'every month on the 1st',
      ),
      (
        'Pay the rent every month on the 31st',
        null,
        'Pay the rent',
        '2026-12-31',
        null,
        'every month on the 31st',
      ),
      (
        'Pay the rent every month on the 31st',
        DateTime(2027, 2, 10, 10),
        'Pay the rent',
        '2027-02-28',
        null,
        'every month on the 31st',
      ),
      (
        'Renew the insurance every year on the 5th of may',
        null,
        'Renew the insurance',
        '2027-05-05',
        null,
        'every year on 5 May',
      ),
      (
        'Water filter every 3 months after done',
        null,
        'Water filter',
        '2026-12-06',
        null,
        '3 months after done',
      ),
      ('Check every door', null, 'Check every door', null, null, null),
      (
        'Stretch every 2 hours',
        null,
        'Stretch every 2 hours',
        null,
        null,
        null,
      ),
      ('Tax every 0 days', null, 'Tax every 0 days', null, null, null),
    ];
    for (final (text, clock, title, date, time, words) in rows) {
      final q = parseQuickAdd(text, clock ?? now, lists);
      expect(q.title, title, reason: text);
      expect(q.date, date, reason: text);
      expect(q.time, time, reason: text);
      expect(q.repeat?.words(DateTime.parse(q.date!)), words, reason: text);
    }
  });

  test('the reminder of the later tasks of a repeat', () {
    final tea = parse('Tea every day 10:05');
    expect((tea.reminderMin, tea.repeatReminderMin), (0, 15));
    final noTime = parse('Tea every day');
    expect((noTime.reminderMin, noTime.repeatReminderMin), (null, null));
    final typed = parse('remind 1h before Tea every day 18:00');
    expect((typed.reminderMin, typed.repeatReminderMin), (60, 60));
  });

  test('literal dates keep the repeat words in the title', () {
    final q = parseQuickAdd(
      'Take out the bins every tue 20:00',
      now,
      lists,
      readDates: false,
    );
    expect(q.title, 'Take out the bins every tue 20:00');
    expect(q.repeat, isNull);
  });

  test('a repeat starts on the shown day', () {
    final q = parseQuickAdd(
      'Vitamins every day',
      now,
      lists,
      day: DateTime(2026, 12, 9),
    );
    expect(q.date, '2026-12-09');
  });
}
