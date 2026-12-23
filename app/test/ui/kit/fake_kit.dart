import 'package:flutter/widgets.dart';
import 'package:todo_grande/ui/kit/props.dart';
import 'package:todo_grande/ui/kit/tg_kit.dart';

/// A kit that records each call with its props and draws a plain text.
class FakeKit extends TgKit {
  FakeKit();

  final calls = <(String, Object)>[];

  Widget _record(String method, Object props) {
    calls.add((method, props));
    return Text('fake $method', textDirection: TextDirection.ltr);
  }

  @override
  Widget button(BuildContext context, TgButtonProps p) => _record('button', p);

  @override
  Widget textField(BuildContext context, TgTextFieldProps p) =>
      _record('textField', p);

  @override
  Widget checkbox(BuildContext context, TgCheckboxProps p) =>
      _record('checkbox', p);

  @override
  Widget switch_(BuildContext context, TgSwitchProps p) =>
      _record('switch_', p);

  @override
  Widget badge(BuildContext context, TgBadgeProps p) => _record('badge', p);

  @override
  Widget alert(BuildContext context, TgAlertProps p) => _record('alert', p);

  @override
  Widget empty(BuildContext context, TgEmptyProps p) => _record('empty', p);

  @override
  Widget tabs(BuildContext context, TgTabsProps p) => _record('tabs', p);

  @override
  Widget itemRow(BuildContext context, TgItemRowProps p) =>
      _record('itemRow', p);

  @override
  Widget group(BuildContext context, TgGroupProps p) => _record('group', p);

  @override
  Widget formRow(BuildContext context, TgFormRowProps p) =>
      _record('formRow', p);

  @override
  Widget sheet(BuildContext context, TgSheetProps p) => _record('sheet', p);

  @override
  Widget question(BuildContext context, TgQuestionProps p) =>
      _record('question', p);

  @override
  Widget summaryBoard(BuildContext context, TgSummaryBoardProps p) =>
      _record('summaryBoard', p);

  @override
  Widget syncLabel(BuildContext context, TgSyncLabelProps p) =>
      _record('syncLabel', p);

  @override
  Widget sideBar(BuildContext context, TgSideBarProps p) =>
      _record('sideBar', p);

  @override
  Widget navBar(BuildContext context, TgNavBarProps p) => _record('navBar', p);

  @override
  Widget page(BuildContext context, TgPageProps p) => _record('page', p);

  @override
  Widget eventBlock(BuildContext context, TgEventBlockProps p) =>
      _record('eventBlock', p);

  @override
  Widget eventChip(BuildContext context, TgEventChipProps p) =>
      _record('eventChip', p);

  @override
  Widget dayCell(BuildContext context, TgDayCellProps p) =>
      _record('dayCell', p);

  @override
  Widget panel(BuildContext context, TgPanelProps p) => _record('panel', p);

  @override
  Widget weekStrip(BuildContext context, TgWeekStripProps p) =>
      _record('weekStrip', p);

  @override
  Widget calendarToggle(BuildContext context, TgCalendarToggleProps p) =>
      _record('calendarToggle', p);

  @override
  Widget menuButton(BuildContext context, TgMenuButtonProps p) =>
      _record('menuButton', p);

  @override
  Widget brand(BuildContext context, TgBrandProps p) => _record('brand', p);

  @override
  Widget select(BuildContext context, TgSelectProps p) => _record('select', p);

  @override
  Widget weekdays(BuildContext context, TgWeekdaysProps p) =>
      _record('weekdays', p);
}
