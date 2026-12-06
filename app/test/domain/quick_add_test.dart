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
