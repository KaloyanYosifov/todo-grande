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

  test('spoken days and years', () {
    const rest =
        'I would like to check scalable capital to remove the savings plan so '
        'that it does not take the money from my bank account';
    checkRows([
      (
        'On the 28th of April, two thousand and twenty seven, $rest.',
        null,
        '$rest.',
        '2027-04-28',
        null,
      ),
      (
        'On the twenty eighth of April, two thousand and twenty seven, $rest',
        null,
        rest,
        '2027-04-28',
        null,
      ),
      ('Tax on the twenty-eighth of april', null, 'Tax', '2027-04-28', null),
      ('Tax the first of may', null, 'Tax', '2027-05-01', null),
      ('Tax on the thirtieth of june', null, 'Tax', '2027-06-30', null),
      ('Tax on the 5th of may 2028', null, 'Tax', '2028-05-05', null),
      (
        'Tax on 5 may, 2028, then rest',
        null,
        'Tax then rest',
        '2028-05-05',
        null,
      ),
      ('Tax 5th may twenty twenty-eight', null, 'Tax', '2028-05-05', null),
      ('Tax 5th may two thousand thirty', null, 'Tax', '2030-05-05', null),
      ('Tax on the 29th of february 2028', null, 'Tax', '2028-02-29', null),
      (
        'Tax on Wednesday, the 28th of April, 2027, at eight in the evening',
        null,
        'Tax',
        '2027-04-28',
        '20:00',
      ),
      // Not a year.
      (
        'Pay on the 5th of may 2000 euros',
        null,
        'Pay 2000 euros',
        '2027-05-05',
        null,
      ),
      (
        'Pay on the 5th of may, two men',
        null,
        'Pay two men',
        '2027-05-05',
        null,
      ),
      (
        'See if the second may fail',
        null,
        'See if the second may fail',
        null,
        null,
      ),
      ('First of all call', null, 'First of all call', null, null),
      (
        'Tax on the 29th of february 2027',
        null,
        'Tax on the 29th of february 2027',
        null,
        null,
      ),
    ]);
    final q = parse('Pay the rent every month on the twenty eighth');
    expect((q.title, q.date), ('Pay the rent', '2026-12-28'));
    expect(q.repeat?.monthDay, 28);
  });

  test('more forms of a date', () {
    checkRows([
      ('Tax on Apr. 28, 2027', null, 'Tax', '2027-04-28', null),
      ('Tax on the 28th day of April', null, 'Tax', '2027-04-28', null),
      ('Tax april the 28th in the year 2028', null, 'Tax', '2028-04-28', null),
      ('Tax 28. april', null, 'Tax', '2027-04-28', null),
      ("Tax april 28 '28", null, 'Tax', '2028-04-28', null),
      ('Tax april 28,2028', null, 'Tax', '2028-04-28', null),
      ('Tax 28-apr-2028', null, 'Tax', '2028-04-28', null),
      ('Tax on the 5th of next month', null, 'Tax', '2027-01-05', null),
      ('Tax next month on the 5th', null, 'Tax', '2027-01-05', null),
      ('Tax the 29th of february', null, 'Tax', '2028-02-29', null),
      ('Tax the week after next', null, 'Tax', '2026-12-20', null),
      ('Tax in two weeks on friday', null, 'Tax', '2026-12-18', null),
      ('Trip this weekend', null, 'Trip', '2026-12-06', null),
      ('Trip next weekend', null, 'Trip', '2026-12-12', null),
      ('May 5 call mom', null, 'call mom', '2027-05-05', null),
      (
        'Groceries for sunday lunch',
        null,
        'Groceries for lunch',
        '2026-12-06',
        null,
      ),
      (
        'Cancel it before April 28th',
        null,
        'Cancel it before April 28th',
        '2027-04-28',
        null,
      ),
      ('Send it tomorrow by 5', null, 'Send it', '2026-12-07', '05:00'),
      ('Stop by tomorrow', null, 'Stop by', '2026-12-07', null),
    ]);
  });

  test('more repeat phrases', () {
    for (final (text, title, date, time, words) in [
      (
        'Pay every other week',
        'Pay',
        '2026-12-06',
        null,
        'every 2 weeks on Sunday',
      ),
      (
        'Pay every second friday',
        'Pay',
        '2026-12-11',
        null,
        'every 2 weeks on Friday',
      ),
      ('Gym each monday at 7 pm', 'Gym', '2026-12-07', '19:00', 'every Monday'),
      (
        'Pay on the 1st of every month',
        'Pay',
        '2027-01-01',
        null,
        'every month on the 1st',
      ),
      ('Pills every morning', 'Pills', '2026-12-06', null, 'every day'),
      ('Pills every evening at 8', 'Pills', '2026-12-06', '20:00', 'every day'),
      ('Pills at 8 every evening', 'Pills', '2026-12-06', '20:00', 'every day'),
      ('Pay every twenty days', 'Pay', '2026-12-06', null, 'every 20 days'),
    ]) {
      final q = parse(text);
      expect((q.title, q.date, q.time), (title, date, time), reason: text);
      expect(q.repeat?.words(DateTime.parse(q.date!)), words, reason: text);
    }
  });

  test('punctuation after a phrase', () {
    checkRows([
      ('Tomorrow, call mom', null, 'call mom', '2026-12-07', null),
      ('Call mom on friday.', null, 'Call mom', '2026-12-11', null),
      ('Next week, call mom', null, 'call mom', '2026-12-13', null),
      ('In two days, call mom', null, 'call mom', '2026-12-08', null),
      ('On 16.12, call mom', null, 'call mom', '2026-12-16', null),
      ('Every day, call mom', null, 'call mom', '2026-12-06', null),
      ('Every monday, call mom', null, 'call mom', '2026-12-07', null),
      ('At noon, call mom', null, 'call mom', '2026-12-06', '12:00'),
      ('Tomorrow, at eight, call mom', null, 'call mom', '2026-12-07', '08:00'),
      ('Tonight, at eight, call mom', null, 'call mom', '2026-12-06', '20:00'),
      (
        'At 8 in the evening, call mom',
        null,
        'call mom',
        '2026-12-06',
        '20:00',
      ),
      ('Call at 8 p.m. tomorrow', null, 'Call', '2026-12-07', '20:00'),
      ('Call at 8, tomorrow evening', null, 'Call', '2026-12-07', '20:00'),
    ]);
  });

  test('a phrase does not continue after punctuation', () {
    checkRows([
      ('Check in, 5 minutes', null, 'Check in, 5 minutes', null, null),
      (
        'See what is next, week plan',
        null,
        'See what is next, week plan',
        null,
        null,
      ),
      (
        'Tomorrow at eight, thirty people come',
        null,
        'thirty people come',
        '2026-12-07',
        '08:00',
      ),
    ]);
  });

  test('a time with no date', () {
    expect(parse('Call 15:00').date, '2026-12-06');
    expect(parse('Call at 9:00').date, '2026-12-07');
    expect(parse('Call 10:00').date, '2026-12-06');
    expect(parse('Call today 9:00').date, '2026-12-06');
  });

  test('spoken times', () {
    const today = '2026-12-06';
    checkRows([
      ('Call mom at 8 pm', null, 'Call mom', today, '20:00'),
      ('Call mom at 8pm', null, 'Call mom', today, '20:00'),
      ('Call mom 8 p.m.', null, 'Call mom', today, '20:00'),
      ('Call mom at 8:30 PM', null, 'Call mom', today, '20:30'),
      ('Call mom at 8:30pm', null, 'Call mom', today, '20:30'),
      ('Lunch at 12 pm', null, 'Lunch', today, '12:00'),
      ('Lunch at noon', null, 'Lunch', today, '12:00'),
      ('Bus at 12:15 am', null, 'Bus', '2026-12-07', '00:15'),
      ('Call mom at eight in the evening', null, 'Call mom', today, '20:00'),
      ('Call mom at 8:00 in the evening', null, 'Call mom', today, '20:00'),
      ('Call mom at 20:00 in the evening', null, 'Call mom', today, '20:00'),
      ('Tea at three in the afternoon', null, 'Tea', today, '15:00'),
      ('Run at 7 in the morning', null, 'Run', '2026-12-07', '07:00'),
      ('Call mom at 11 at night', null, 'Call mom', today, '23:00'),
      ("Call mom at eight o'clock", null, 'Call mom', '2026-12-07', '08:00'),
      ('Call mom at half past eight', null, 'Call mom', '2026-12-07', '08:30'),
      ('Call at quarter past 6 pm', null, 'Call', today, '18:15'),
      ('Call at quarter to 12 am', null, 'Call', today, '23:45'),
      ('Call at a quarter to one pm', null, 'Call', today, '12:45'),
    ]);
  });

  test('a spoken time next to a date', () {
    checkRows([
      ('Call mom tomorrow at 8', null, 'Call mom', '2026-12-07', '08:00'),
      ('Call mom at 8 tomorrow', null, 'Call mom', '2026-12-07', '08:00'),
      ('Tomorrow at eight call mom', null, 'call mom', '2026-12-07', '08:00'),
      ('At 8 pm call mom', null, 'call mom', '2026-12-06', '20:00'),
      (
        'Call mom tomorrow evening at eight',
        null,
        'Call mom',
        '2026-12-07',
        '20:00',
      ),
      ('Call mom tonight at 8', null, 'Call mom', '2026-12-06', '20:00'),
      ('Call mom at 8 tonight', null, 'Call mom', '2026-12-06', '20:00'),
      ('Bus tonight at 12', null, 'Bus', '2026-12-07', '00:00'),
      ('Call this evening at 7', null, 'Call', '2026-12-06', '19:00'),
      ('Dinner fri at 7 pm 90m', null, 'Dinner', '2026-12-11', '19:00'),
    ]);
  });

  test('words that are no spoken time stay in the title', () {
    checkRows([
      ('Look at 5 houses', null, 'Look at 5 houses', null, null),
      ('Look at a house', null, 'Look at a house', null, null),
      ('Call mom in the evening', null, 'Call mom in the evening', null, null),
      ('Call mom tonight', null, 'Call mom tonight', null, null),
      ('Movie evening at 8 pm', null, 'Movie evening', '2026-12-06', '20:00'),
      ('Meet at 25', null, 'Meet at 25', null, null),
      ('Meet at 13 pm', null, 'Meet', '2026-12-06', '13:00'),
      ('I am at 8 am', null, 'I am', '2026-12-07', '08:00'),
    ]);
  });

  test('a part of the day after the date', () {
    checkRows([
      ('Call at 8 tomorrow evening', null, 'Call', '2026-12-07', '20:00'),
      ('Call at 8 on friday evening', null, 'Call', '2026-12-11', '20:00'),
      ('Call at eight tomorrow night', null, 'Call', '2026-12-07', '20:00'),
      ('Call at 8 pm tomorrow night', null, 'Call', '2026-12-07', '20:00'),
      (
        'Call at 8 tomorrow in the evening',
        null,
        'Call',
        '2026-12-07',
        '20:00',
      ),
      ('Movie tomorrow evening', null, 'Movie evening', '2026-12-07', null),
    ]);
    final q = parse('Gym at 8 every friday evening');
    expect(q.title, 'Gym');
    expect(q.date, '2026-12-11');
    expect(q.time, '20:00');
    final literal = parseQuickAdd(
      'Call at 8 tomorrow evening',
      now,
      lists,
      readDates: false,
    );
    expect(literal.title, 'Call at 8 tomorrow evening');
  });

  test('the hours after midnight belong to the night before', () {
    checkRows([
      ('Party tomorrow night at 12', null, 'Party', '2026-12-08', '00:00'),
      ('Party at 12 tomorrow night', null, 'Party', '2026-12-08', '00:00'),
      ('Party friday night at 1', null, 'Party', '2026-12-12', '01:00'),
      ('Party tonight at 1 am', null, 'Party', '2026-12-07', '01:00'),
      ('Party at midnight', null, 'Party', '2026-12-07', '00:00'),
      ('Party tonight at midnight', null, 'Party', '2026-12-07', '00:00'),
      ('Party friday at midnight', null, 'Party', '2026-12-12', '00:00'),
      ('Bus tomorrow at 1 am', null, 'Bus', '2026-12-07', '01:00'),
    ]);
  });

  test('spoken minutes', () {
    checkRows([
      ('Call tomorrow at 10 past 8', null, 'Call', '2026-12-07', '08:10'),
      ('Call tomorrow at five to eight', null, 'Call', '2026-12-07', '07:55'),
      ('Call tomorrow at eight thirty', null, 'Call', '2026-12-07', '08:30'),
      ('Call tomorrow at 8 30 pm', null, 'Call', '2026-12-07', '20:30'),
      (
        'Call at eight forty five in the evening',
        null,
        'Call',
        '2026-12-06',
        '20:45',
      ),
      ('Call tomorrow at 8.', null, 'Call', '2026-12-07', '08:00'),
      (
        'Call tomorrow at 8, then dad',
        null,
        'Call then dad',
        '2026-12-07',
        '08:00',
      ),
    ]);
  });

  test('a number after a date is not always a time', () {
    checkRows([
      (
        'Meet Ana tomorrow at one of the cafes',
        null,
        'Meet Ana at one of the cafes',
        '2026-12-07',
        null,
      ),
      (
        'Lunch on friday at 12 Main Street',
        null,
        'Lunch at 12 Main Street',
        '2026-12-11',
        null,
      ),
      (
        'At 10 Downing Street meet Bob',
        null,
        'At 10 Downing Street meet Bob',
        null,
        null,
      ),
      (
        'Shift tomorrow at 8 to 10',
        null,
        'Shift at 8 to 10',
        '2026-12-07',
        null,
      ),
      (
        'Call mom tomorrow at 8 about dinner',
        null,
        'Call mom about dinner',
        '2026-12-07',
        '08:00',
      ),
      ('Tomorrow at 8 Ivan comes', null, 'Ivan comes', '2026-12-07', '08:00'),
    ]);
  });

  test('number words to twelve count days and weeks', () {
    expect(parse('Pay in eleven days').date, '2026-12-17');
    expect(parse('Filter every twelve weeks').repeat?.every, 12);
  });

  test('a repeat with a spoken time', () {
    final q = parse('Take out the bins every Tuesday at eight in the evening');
    expect(q.title, 'Take out the bins');
    expect(q.date, '2026-12-08');
    expect(q.time, '20:00');
    expect(q.repeat?.weekdays, {2});
  });

  test('literal dates keep the spoken time in the title', () {
    final q = parseQuickAdd(
      'Tomorrow at eight in the evening call',
      now,
      lists,
      readDates: false,
    );
    expect(q.title, 'Tomorrow at eight in the evening call');
    expect(q.time, isNull);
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
