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
}
