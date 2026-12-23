import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';

import '../../domain/quick_add.dart'
    show addDays, daysBetween, formatDate, twoDigits;
import '../calendar/month_view.dart' show monthShort;
import '../calendar/week_view.dart' show dayName;
import '../components/components.dart';
import 'sheet_dialog.dart';

/// A task date (`YYYY-MM-DD`) with an optional time (`HH:MM`). A null date
/// means no date.
class When {
  const When(this.date, this.time);

  final String? date;
  final String? time;
}

DateTime? _parseDate(String? date) =>
    date == null ? null : DateTime.tryParse(date);

/// The words for a date and time, for example "Tomorrow, 18:00" or "Mon 7 Dec".
String describeWhen(String? date, String? time, DateTime now) {
  final d = _parseDate(date);
  if (d == null) return 'No date';
  final days = daysBetween(now, d);
  final day = switch (days) {
    0 => 'Today',
    1 => 'Tomorrow',
    -1 => 'Yesterday',
    _ =>
      '${dayName(d)} ${d.day} ${monthShort(d.month)}${d.year == now.year ? '' : ' ${d.year}'}',
  };
  return time == null ? day : '$day, $time';
}

/// Opens the date and time picker. It returns null for Cancel, and a [When]
/// with a null date for "No date". [weekStart] is a [DateTime] weekday.
Future<When?> showWhenPicker(
  BuildContext context, {
  String? date,
  String? time,
  required DateTime now,
  int weekStart = DateTime.monday,
}) => showSheetDialog<When>(
  context: context,
  builder: (_) =>
      _WhenPicker(date: date, time: time, now: now, weekStart: weekStart),
);

/// The English Material texts with the first day of the week of the user.
class _WeekStartLocalizations extends DefaultMaterialLocalizations {
  const _WeekStartLocalizations(this.weekStart);

  final int weekStart;

  // Material counts from Sunday = 0.
  @override
  int get firstDayOfWeekIndex => weekStart % 7;
}

class _WeekStartDelegate extends LocalizationsDelegate<MaterialLocalizations> {
  const _WeekStartDelegate(this.weekStart);

  final int weekStart;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      SynchronousFuture(_WeekStartLocalizations(weekStart));

  @override
  bool shouldReload(_WeekStartDelegate old) => old.weekStart != weekStart;
}

class _WhenPicker extends StatefulWidget {
  const _WhenPicker({
    required this.date,
    required this.time,
    required this.now,
    required this.weekStart,
  });

  final String? date;
  final String? time;
  final DateTime now;
  final int weekStart;

  @override
  State<_WhenPicker> createState() => _WhenPickerState();
}

class _WhenPickerState extends State<_WhenPicker> {
  late DateTime _day;
  int? _hour;
  int? _minute;

  DateTime get _today =>
      DateTime(widget.now.year, widget.now.month, widget.now.day);

  @override
  void initState() {
    super.initState();
    final d = _parseDate(widget.date);
    _day = d == null ? _today : DateTime(d.year, d.month, d.day);
    final t = widget.time;
    if (t != null && t.length >= 5) {
      _hour = int.tryParse(t.substring(0, 2));
      _minute = int.tryParse(t.substring(3, 5));
    }
  }

  void _addTime() {
    // The next full hour, or 09:00 on another day.
    final now = widget.now;
    final next = _day == _today && now.hour < 23 ? now.hour + 1 : 9;
    setState(() {
      _hour = next;
      _minute = 0;
    });
  }

  When _result() => When(
    formatDate(_day),
    _hour == null || _minute == null
        ? null
        : '${twoDigits(_hour!)}:${twoDigits(_minute!)}',
  );

  Widget _shortcut(String label, DateTime day) => TgButton(
    TgButtonProps(
      label: label,
      variant: TgButtonVariant.chip,
      selected: day == _day,
      onPressed: () => setState(() => _day = day),
    ),
  );

  Widget _time() {
    final hour = _hour;
    final minute = _minute;
    if (hour == null || minute == null) {
      return TgFormRow(
        TgFormRowProps(
          label: 'Time',
          icon: Icons.schedule,
          semanticsLabel: 'Add time',
          onTap: _addTime,
          child: const Text('+ Add time'),
        ),
      );
    }
    final minutes = {for (var m = 0; m < 60; m += 5) m, minute}.toList()
      ..sort();
    return TgFormRow(
      TgFormRowProps(
        label: 'Time',
        icon: Icons.schedule,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TgSelect(
              key: const ValueKey('when-hour'),
              TgSelectProps(
                semanticsLabel: 'Hour',
                expand: false,
                options: [for (var h = 0; h < 24; h++) twoDigits(h)],
                selected: hour,
                onSelect: (h) => setState(() => _hour = h),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: Text(':'),
            ),
            TgSelect(
              key: const ValueKey('when-minute'),
              TgSelectProps(
                semanticsLabel: 'Minute',
                expand: false,
                options: [for (final m in minutes) twoDigits(m)],
                selected: minutes.indexOf(minute),
                onSelect: (i) => setState(() => _minute = minutes[i]),
              ),
            ),
            const SizedBox(width: 8),
            TgButton(
              TgButtonProps(
                label: '×',
                semanticsLabel: 'Remove time',
                variant: TgButtonVariant.round,
                onPressed: () => setState(() {
                  _hour = null;
                  _minute = null;
                }),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final today = _today;
    final first = DateTime(today.year - 5);
    final last = DateTime(today.year + 10, 12, 31);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: TgSheet(
        TgSheetProps(
          title: describeWhen(_result().date, _result().time, widget.now),
          onClose: () => Navigator.of(context).pop(),
          tags: [
            _shortcut('Today', today),
            _shortcut('Tomorrow', addDays(today, 1)),
            _shortcut('Next week', addDays(today, 7)),
          ],
          startAction: TgButton(
            TgButtonProps(
              label: 'No date',
              semanticsLabel: 'Remove date',
              variant: TgButtonVariant.text,
              onPressed: () =>
                  Navigator.of(context).pop(const When(null, null)),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Localizations.override(
                  context: context,
                  delegates: [_WeekStartDelegate(widget.weekStart)],
                  child: CalendarDatePicker(
                    // A shortcut changes the day, and the calendar only reads it once.
                    key: ValueKey(_day),
                    initialDate: _day.isBefore(first) || _day.isAfter(last)
                        ? today
                        : _day,
                    firstDate: first,
                    lastDate: last,
                    currentDate: today,
                    onDateChanged: (d) =>
                        setState(() => _day = DateTime(d.year, d.month, d.day)),
                  ),
                ),
              ),
              TgGroup(TgGroupProps(title: '', children: [_time()])),
            ],
          ),
          actions: [
            TgButton(
              TgButtonProps(
                label: 'Cancel',
                variant: TgButtonVariant.text,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            TgButton(
              TgButtonProps(
                label: 'Done',
                semanticsLabel: 'Done: pick date',
                onPressed: () => Navigator.of(context).pop(_result()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
