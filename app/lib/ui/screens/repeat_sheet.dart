import 'package:flutter/material.dart' hide RepeatMode;

import '../../app/app_scope.dart';
import '../../data/repos/lists_repo.dart';
import '../../domain/quick_add.dart' show formatDate;
import '../../domain/repeat.dart';
import '../calendar/month_view.dart' show monthShort;
import '../calendar/week_view.dart' show dayName;
import '../components/components.dart';
import '../shell.dart' show isPhone;
import '../widgets/sheet_dialog.dart';
import '../widgets/when_picker.dart';

/// A rule and the two people of its turns.
class RepeatSetting {
  const RepeatSetting({required this.rule, this.assigneeId, this.turnWithId});

  final RepeatRule rule;
  final String? assigneeId;

  /// The person of every second date, or null with no turns.
  final String? turnWithId;
}

enum ChangeScope { only, later }

enum SkipOrStop { skip, stop }

/// "Sat 26 Dec".
String _day(DateTime d) => '${dayName(d)} ${d.day} ${monthShort(d.month)}';

/// "19 Dec".
String _short(String date) {
  final d = DateTime.parse(date);
  return '${d.day} ${monthShort(d.month)}';
}

/// Opens the Repeat screen for a task on [start], over the task sheet: a
/// dialog on a wide screen, a bottom sheet on a phone. It returns null for
/// Back. [weekStart] is a [DateTime] weekday.
Future<RepeatSetting?> showRepeatSheet(
  BuildContext context, {
  required DateTime start,
  RepeatRule? rule,
  String? assigneeId,
  String? turnWithId,
  List<Member> members = const [],
  int weekStart = DateTime.monday,
}) {
  return showSheet<RepeatSetting>(
    context: context,
    builder: (_) => RepeatSheet(
      start: start,
      rule: rule,
      assigneeId: assigneeId,
      turnWithId: turnWithId,
      members: members,
      weekStart: weekStart,
    ),
  );
}

/// Asks if a change of a repeat task is for [date] only or also for the
/// later dates.
Future<ChangeScope?> askChangeScope(
  BuildContext context, {
  required String date,
  required String title,
  required String words,
}) => ask(
  context,
  icon: Icons.edit_calendar_outlined,
  question: 'Which dates do you want to change?',
  text: '$title repeats $words.',
  answers: [
    Answer('Only ${_short(date)}', ChangeScope.only),
    Answer(
      '${_short(date)} and later',
      ChangeScope.later,
      variant: TgButtonVariant.secondary,
    ),
  ],
);

/// Asks if the user skips [date] or stops the repeat.
Future<SkipOrStop?> askSkipOrStop(
  BuildContext context, {
  required String date,
}) => ask(
  context,
  icon: Icons.repeat,
  question: 'Skip this date or stop the repeat?',
  text:
      'If you stop it, all open dates go away. The dates that you finished '
      'stay.',
  answers: [
    Answer('Skip ${_short(date)}', SkipOrStop.skip),
    const Answer(
      'Stop the repeat',
      SkipOrStop.stop,
      variant: TgButtonVariant.dangerSoft,
    ),
  ],
);

class RepeatSheet extends StatefulWidget {
  const RepeatSheet({
    super.key,
    required this.start,
    this.rule,
    this.assigneeId,
    this.turnWithId,
    this.members = const [],
    this.weekStart = DateTime.monday,
  });

  final DateTime start;
  final RepeatRule? rule;
  final String? assigneeId;
  final String? turnWithId;
  final List<Member> members;
  final int weekStart;

  @override
  State<RepeatSheet> createState() => _RepeatSheetState();
}

class _RepeatSheetState extends State<RepeatSheet> {
  late RepeatMode _mode = widget.rule?.mode ?? RepeatMode.fixed;
  late RepeatUnit _unit = widget.rule?.unit ?? RepeatUnit.week;
  late int _every = widget.rule?.every ?? 1;
  late Set<int> _weekdays = widget.rule?.weekdays.isNotEmpty ?? false
      ? widget.rule!.weekdays
      : {widget.start.weekday};
  late final int _monthDay = widget.rule?.monthDay ?? widget.start.day;
  late DateTime? _endDate = widget.rule?.endDate;
  late bool _turns = widget.turnWithId != null;
  String? _first;
  String? _then;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_first != null) return;
    final ids = [for (final m in widget.members) m.userId];
    final me = AppScope.of(context).userId();
    final first = widget.assigneeId ?? me;
    _first = ids.contains(first) || ids.isEmpty ? first : ids.first;
    _then = widget.turnWithId;
  }

  /// The second person: the chosen one, or the first other member.
  String? get _second {
    final others = [
      for (final m in widget.members)
        if (m.userId != _first) m.userId,
    ];
    return others.contains(_then) ? _then : others.firstOrNull;
  }

  RepeatRule get _rule {
    final fixed = _mode == RepeatMode.fixed;
    return RepeatRule(
      mode: _mode,
      unit: _unit,
      every: _every,
      weekdays: fixed && _unit == RepeatUnit.week ? _weekdays : const {},
      monthDay: fixed && (_unit == RepeatUnit.month || _unit == RepeatUnit.year)
          ? _monthDay
          : null,
      endDate: _endDate,
    );
  }

  bool get _endValid => _endDate == null || !_endDate!.isBefore(widget.start);

  void _set() {
    if (!_endValid) return;
    Navigator.of(context).pop(
      RepeatSetting(
        rule: _rule,
        assigneeId: _turns ? _first : widget.assigneeId,
        turnWithId: _turns ? _second : null,
      ),
    );
  }

  Future<void> _pickEnd() async {
    final s = AppScope.of(context);
    final end = _endDate;
    final picked = await showWhenPicker(
      context,
      date: end == null ? null : formatDate(end),
      now: s.now(),
      weekStart: widget.weekStart,
    );
    if (picked == null || !mounted) return;
    setState(
      () =>
          _endDate = picked.date == null ? null : DateTime.parse(picked.date!),
    );
  }

  String _name(String? userId) {
    if (userId == AppScope.of(context).userId()) return 'You';
    return widget.members.where((m) => m.userId == userId).firstOrNull?.name ??
        '';
  }

  /// The number and the unit of the row [label].
  Widget _often(String label) {
    final numbers = [for (var n = 1; n <= 30; n++) n, if (_every > 30) _every];
    final plural = _every == 1 ? '' : 's';
    return TgFormRow(
      TgFormRowProps(
        label: label,
        icon: _mode == RepeatMode.fixed ? Icons.repeat : Icons.hourglass_empty,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TgSelect(
              key: const ValueKey('repeat-every'),
              TgSelectProps(
                semanticsLabel: label,
                expand: false,
                options: [for (final n in numbers) '$n'],
                selected: numbers.indexOf(_every),
                onSelect: (i) => setState(() => _every = numbers[i]),
              ),
            ),
            const SizedBox(width: 12),
            TgSelect(
              key: const ValueKey('repeat-unit'),
              TgSelectProps(
                semanticsLabel: 'Unit',
                expand: false,
                options: [
                  for (final u in RepeatUnit.values) '${u.name}$plural',
                ],
                selected: _unit.index,
                onSelect: (i) => setState(() => _unit = RepeatUnit.values[i]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _person(String label, String key, String? value, List<Member> from) =>
      TgFormRow(
        TgFormRowProps(
          label: label,
          child: TgSelect(
            key: ValueKey(key),
            TgSelectProps(
              semanticsLabel: label,
              options: [for (final m in from) _name(m.userId)],
              selected: from.indexWhere((m) => m.userId == value),
              onSelect: (i) => setState(() {
                if (key == 'repeat-first') {
                  _first = from[i].userId;
                } else {
                  _then = from[i].userId;
                }
              }),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final fixed = _mode == RepeatMode.fixed;
    final rule = _rule;
    final members = widget.members;
    final end = _endDate;
    final now = s.now();
    final today = DateTime(now.year, now.month, now.day);
    return TgSheet(
      TgSheetProps(
        title: 'Repeat',
        onClose: () => Navigator.of(context).pop(),
        closeLabel: 'Back',
        actions: [
          if (!isPhone(context))
            TgButton(
              TgButtonProps(
                label: 'Cancel',
                variant: TgButtonVariant.text,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
          TgButton(
            TgButtonProps(
              label: 'Set',
              semanticsLabel: 'Set repeat',
              onPressed: _set,
            ),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              child: TgTabs(
                TgTabsProps(
                  label: 'Repeat mode',
                  expand: true,
                  tabs: const ['Fixed days', 'After done'],
                  selected: _mode.index,
                  onSelect: (i) => setState(() => _mode = RepeatMode.values[i]),
                ),
              ),
            ),
            TgGroup(
              TgGroupProps(
                title: fixed ? '' : 'How long after you finish',
                children: [
                  _often(fixed ? 'Every' : 'Wait'),
                  if (fixed && _unit == RepeatUnit.week)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: TgWeekdays(
                        TgWeekdaysProps(
                          selected: _weekdays,
                          weekStart: widget.weekStart,
                          onChanged: (days) => setState(() => _weekdays = days),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            TgGroup(
              TgGroupProps(
                title: '',
                children: [
                  TgFormRow(
                    TgFormRowProps(
                      label: 'Ends',
                      icon: Icons.flag_outlined,
                      semanticsLabel:
                          'Ends: ${end == null ? 'Never' : _day(end)}',
                      onTap: _pickEnd,
                      child: Text(end == null ? 'Never' : _day(end)),
                    ),
                  ),
                  if (!_endValid)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: TgAlert(
                        TgAlertProps(
                          message: 'Choose a date after the first date',
                          tone: TgTone.danger,
                        ),
                      ),
                    ),
                  if (members.length > 1)
                    TgSwitch(
                      TgSwitchProps(
                        label: 'Take turns',
                        icon: Icons.group_outlined,
                        value: _turns,
                        onChanged: (v) => setState(() => _turns = v),
                      ),
                    ),
                  if (members.length > 1 && _turns) ...[
                    _person('First', 'repeat-first', _first, members),
                    if (members.length > 2)
                      _person('Then', 'repeat-then', _second, [
                        for (final m in members)
                          if (m.userId != _first) m,
                      ]),
                  ],
                ],
              ),
            ),
            if (fixed)
              TgGroup(
                TgGroupProps(
                  title: 'Next dates',
                  children: [
                    for (final (n, d)
                        in rule.datesAfter(widget.start).take(3).indexed)
                      TgFormRow(
                        TgFormRowProps(
                          label: _day(d),
                          child: Text(
                            _turns
                                ? _name(repeatAssignee(n + 1, _first, _second))
                                : '',
                          ),
                        ),
                      ),
                  ],
                ),
              )
            else
              TgGroup(
                TgGroupProps(
                  title: 'Next date',
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'If you finish it today, the next date is '
                        '${_day(addWait(today, _unit, _every))}.',
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
