import 'package:flutter/material.dart';
import 'package:todo_grande/ui/components/components.dart';

/// One sample of each generic component: the kit method, the props and the
/// widget.
typedef Sample = ({String method, Object props, Widget widget});

List<Sample> samples() {
  Sample s(String method, Object props, Widget widget) =>
      (method: method, props: props, widget: widget);
  final nav = [
    TgNavItem(label: 'Today', icon: Icons.today, onTap: () {}, selected: true),
    TgNavItem(label: 'Calendar', icon: Icons.calendar_month, onTap: () {}),
  ];
  final button = TgButtonProps(label: 'Save', onPressed: () {});
  final textField = TgTextFieldProps(
    label: 'Title',
    controller: TextEditingController(text: 'Buy milk'),
  );
  final checkbox = TgCheckboxProps(
    value: true,
    onChanged: (_) {},
    label: 'Done',
  );
  final toggle = TgSwitchProps(
    value: false,
    onChanged: (_) {},
    label: 'Work calendar',
  );
  const badge = TgBadgeProps(text: 'read only');
  const alert = TgAlertProps(
    message: 'Edited in 2 places',
    tone: TgTone.warning,
  );
  const empty = TgEmptyProps(message: 'Nothing for today');
  final tabs = TgTabsProps(
    tabs: const ['Day', 'Week', 'Month'],
    selected: 1,
    onSelect: (_) {},
    label: 'View',
  );
  final itemRow = TgItemRowProps(
    title: 'Buy milk',
    subtitle: 'Inbox',
    trailing: '18:00',
    onTap: () {},
  );
  const group = TgGroupProps(title: 'Today', children: [Text('row')]);
  const formRow = TgFormRowProps(label: 'Date', child: Text('Fri 11 Dec'));
  const sheet = TgSheetProps(title: 'Task', child: Text('body'));
  final question = TgQuestionProps(
    icon: Icons.delete_outline,
    question: 'Delete this list?',
    text: 'You cannot undo this.',
    actions: [TgButton(button)],
  );
  const summary = TgSummaryBoardProps(
    lines: [TgSummaryLine('Done', '2 of 5'), TgSummaryLine('Overdue', '1')],
  );
  const sync = TgSyncLabelProps(
    text: 'Offline · 1 pending',
    kind: TgSyncKind.offline,
  );
  final sideBar = TgSideBarProps(title: 'Todo Grande', items: nav);
  final navBar = TgNavBarProps(items: nav);
  const page = TgPageProps(title: 'Today', body: Text('body'));
  final block = TgEventBlockProps(
    title: 'Dentist',
    subtitle: '09:00',
    colorKey: 'task',
    onTap: () {},
  );
  final chip = TgEventChipProps(
    title: 'Standup',
    colorKey: 'work',
    onTap: () {},
  );
  final dayCell = TgDayCellProps(
    day: 7,
    semanticsLabel: 'Mon 7 Dec',
    isToday: true,
    moreCount: 2,
    onTap: () {},
  );
  const panel = TgPanelProps(child: SizedBox());
  final strip = TgWeekStripProps(
    letters: const ['M', 'T'],
    days: const ['7', '8'],
    semanticsLabels: const ['Mon 7', 'Tue 8'],
    selected: 0,
    onSelect: (_) {},
  );
  final toggle2 = TgCalendarToggleProps(
    name: 'Work',
    colorKey: 'work',
    value: true,
    onChanged: (_) {},
    semanticsLabel: 'Show Work',
  );
  final menu = TgMenuButtonProps(
    options: const ['All lists', 'Inbox'],
    selected: 0,
    onSelect: (_) {},
    semanticsLabel: 'Filter by list',
  );
  const brand = TgBrandProps(
    title: 'Todo Grande',
    subtitle: 'Tasks',
    large: true,
  );
  final select = TgSelectProps(
    options: const ['Inbox', 'Us'],
    selected: 0,
    onSelect: (_) {},
  );
  final weekdays = TgWeekdaysProps(
    selected: const {DateTime.saturday},
    onChanged: (_) {},
  );
  return [
    s('button', button, TgButton(button)),
    s('textField', textField, TgTextField(textField)),
    s('checkbox', checkbox, TgCheckbox(checkbox)),
    s('switch_', toggle, TgSwitch(toggle)),
    s('badge', badge, const TgBadge(badge)),
    s('alert', alert, const TgAlert(alert)),
    s('empty', empty, const TgEmpty(empty)),
    s('tabs', tabs, TgTabs(tabs)),
    s('itemRow', itemRow, TgItemRow(itemRow)),
    s('group', group, const TgGroup(group)),
    s('formRow', formRow, const TgFormRow(formRow)),
    s('sheet', sheet, const TgSheet(sheet)),
    s('question', question, TgQuestion(question)),
    s('summaryBoard', summary, const TgSummaryBoard(summary)),
    s('syncLabel', sync, const TgSyncLabel(sync)),
    s('sideBar', sideBar, TgSideBar(sideBar)),
    s('navBar', navBar, TgNavBar(navBar)),
    s('page', page, const TgPage(page)),
    s('eventBlock', block, TgEventBlock(block)),
    s('eventChip', chip, TgEventChip(chip)),
    s('dayCell', dayCell, TgDayCell(dayCell)),
    s('panel', panel, const TgPanel(panel)),
    s('weekStrip', strip, TgWeekStrip(strip)),
    s('calendarToggle', toggle2, TgCalendarToggle(toggle2)),
    s('menuButton', menu, TgMenuButton(menu)),
    s('brand', brand, const TgBrand(brand)),
    s('select', select, TgSelect(select)),
    s('weekdays', weekdays, TgWeekdays(weekdays)),
  ];
}
