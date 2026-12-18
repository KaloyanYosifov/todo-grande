/// A list that quick add can name with `#name`.
class ListRef {
  const ListRef({required this.id, required this.name, this.isInbox = false});

  final String id;
  final String name;
  final bool isInbox;
}

/// The result of quick add. Dates are `YYYY-MM-DD` and times `HH:MM`.
class QuickAdd {
  const QuickAdd({
    required this.title,
    required this.listId,
    this.date,
    this.time,
    this.durationMin,
    this.reminderMin,
  });

  final String title;
  final String? listId;
  final String? date;
  final String? time;
  final int? durationMin;
  final int? reminderMin;
}

const _weekdays = {
  'mon': 1,
  'tue': 2,
  'wed': 3,
  'thu': 4,
  'fri': 5,
  'sat': 6,
  'sun': 7,
};

/// [n] with a leading zero, for example `07`.
String twoDigits(int n) => n.toString().padLeft(2, '0');

String formatDate(DateTime d) =>
    '${d.year}-${twoDigits(d.month)}-${twoDigits(d.day)}';

/// The HH:MM of [d].
String hhmm(DateTime d) => '${twoDigits(d.hour)}:${twoDigits(d.minute)}';

/// The day [n] calendar days after the day of [d]. A [Duration] of one day
/// is not one calendar day when the clock changes.
DateTime addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

/// The number of calendar days from the day of [from] to the day of [to].
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

final _time = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$');
final _iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
final _dayMonth = RegExp(r'^(\d{1,2})\.(\d{1,2})\.?$');
final _minutes = RegExp(r'^(\d+)(m|h)$');

DateTime? _validDate(int y, int m, int d) {
  final date = DateTime(y, m, d);
  return date.month == m && date.day == d ? date : null;
}

/// Reads a date, a time, a duration, a reminder and a list from [text]. The
/// rest is the title. A list tag with no matching list stays in the title.
/// [defaultListId] is the list for a text with no list tag. Null is Inbox.
QuickAdd parseQuickAdd(
  String text,
  DateTime now,
  List<ListRef> lists, {
  String? defaultListId,
}) {
  final today = DateTime(now.year, now.month, now.day);
  final words = text
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  final title = <String>[];
  DateTime? date;
  String? time;
  int? duration;
  int? reminder;
  String? listId;

  for (var i = 0; i < words.length; i++) {
    final word = words[i];
    final lower = word.toLowerCase();

    // "remind 15m before"
    if (lower == 'remind' &&
        i + 2 < words.length &&
        words[i + 2].toLowerCase() == 'before') {
      final m = _minutes.firstMatch(words[i + 1].toLowerCase());
      if (m != null) {
        reminder = int.parse(m[1]!) * (m[2] == 'h' ? 60 : 1);
        i += 2;
        continue;
      }
    }
    if (lower.startsWith('#') && lower.length > 1) {
      final name = lower.substring(1);
      final match = lists.where(
        (l) => l.name.toLowerCase().replaceAll(' ', '') == name,
      );
      if (match.isNotEmpty) {
        listId = match.first.id;
        continue;
      }
    }
    if (date == null) {
      if (lower == 'today') {
        date = today;
        continue;
      }
      if (lower == 'tomorrow') {
        date = addDays(today, 1);
        continue;
      }
      final weekday = _weekdays[lower];
      if (weekday != null) {
        date = addDays(today, (weekday - today.weekday) % 7);
        continue;
      }
      final iso = _iso.firstMatch(word);
      if (iso != null) {
        date = _validDate(
          int.parse(iso[1]!),
          int.parse(iso[2]!),
          int.parse(iso[3]!),
        );
        if (date != null) continue;
      }
      final dm = _dayMonth.firstMatch(word);
      if (dm != null) {
        var d = _validDate(today.year, int.parse(dm[2]!), int.parse(dm[1]!));
        if (d != null && d.isBefore(today)) {
          d = _validDate(today.year + 1, d.month, d.day);
        }
        if (d != null) {
          date = d;
          continue;
        }
      }
    }
    final t = _time.firstMatch(word);
    if (time == null && t != null) {
      time = '${twoDigits(int.parse(t[1]!))}:${t[2]}';
      continue;
    }
    final m = _minutes.firstMatch(lower);
    if (duration == null && m != null) {
      duration = int.parse(m[1]!) * (m[2] == 'h' ? 60 : 1);
      continue;
    }
    title.add(word);
  }

  // A time with no date is for today.
  if (time != null && date == null) date = today;
  final inbox = lists.where((l) => l.isInbox);
  return QuickAdd(
    title: title.join(' '),
    listId: listId ?? defaultListId ?? (inbox.isEmpty ? null : inbox.first.id),
    date: date == null ? null : formatDate(date),
    time: time,
    durationMin: duration,
    reminderMin: reminder,
  );
}
