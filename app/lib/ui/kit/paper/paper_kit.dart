import 'package:flutter/widgets.dart';

import '../props.dart';
import '../tg_kit.dart';
import 'paper_alert.dart';
import 'paper_badge.dart';
import 'paper_brand.dart';
import 'paper_button.dart';
import 'paper_calendar_toggle.dart';
import 'paper_checkbox.dart';
import 'paper_day_cell.dart';
import 'paper_empty.dart';
import 'paper_event_block.dart';
import 'paper_event_chip.dart';
import 'paper_form_row.dart';
import 'paper_group.dart';
import 'paper_item_row.dart';
import 'paper_menu_button.dart';
import 'paper_nav_bar.dart';
import 'paper_page.dart';
import 'paper_panel.dart';
import 'paper_question.dart';
import 'paper_select.dart';
import 'paper_sheet.dart';
import 'paper_side_bar.dart';
import 'paper_summary_board.dart';
import 'paper_switch.dart';
import 'paper_sync_label.dart';
import 'paper_tabs.dart';
import 'paper_week_strip.dart';
import 'paper_weekdays.dart';
import 'paper_text_field.dart';

/// The paper look of the money tracker: paper texture, 1 px lines, a
/// chalkboard summary and the mono font.
class PaperKit extends TgKit {
  const PaperKit();

  @override
  Widget button(BuildContext context, TgButtonProps p) =>
      paperButton(context, p);

  @override
  Widget textField(BuildContext context, TgTextFieldProps p) =>
      paperTextField(context, p);

  @override
  Widget checkbox(BuildContext context, TgCheckboxProps p) =>
      paperCheckbox(context, p);

  @override
  Widget switch_(BuildContext context, TgSwitchProps p) =>
      paperSwitch(context, p);

  @override
  Widget badge(BuildContext context, TgBadgeProps p) => paperBadge(context, p);

  @override
  Widget alert(BuildContext context, TgAlertProps p) => paperAlert(context, p);

  @override
  Widget empty(BuildContext context, TgEmptyProps p) => paperEmpty(context, p);

  @override
  Widget tabs(BuildContext context, TgTabsProps p) => paperTabs(context, p);

  @override
  Widget itemRow(BuildContext context, TgItemRowProps p) =>
      paperItemRow(context, p);

  @override
  Widget group(BuildContext context, TgGroupProps p) => paperGroup(context, p);

  @override
  Widget formRow(BuildContext context, TgFormRowProps p) =>
      paperFormRow(context, p);

  @override
  Widget sheet(BuildContext context, TgSheetProps p) => paperSheet(context, p);

  @override
  Widget question(BuildContext context, TgQuestionProps p) =>
      paperQuestion(context, p);

  @override
  Widget summaryBoard(BuildContext context, TgSummaryBoardProps p) =>
      paperSummaryBoard(context, p);

  @override
  Widget syncLabel(BuildContext context, TgSyncLabelProps p) =>
      paperSyncLabel(context, p);

  @override
  Widget sideBar(BuildContext context, TgSideBarProps p) =>
      paperSideBar(context, p);

  @override
  Widget navBar(BuildContext context, TgNavBarProps p) =>
      paperNavBar(context, p);

  @override
  Widget page(BuildContext context, TgPageProps p) => paperPage(context, p);

  @override
  Widget eventBlock(BuildContext context, TgEventBlockProps p) =>
      paperEventBlock(context, p);

  @override
  Widget eventChip(BuildContext context, TgEventChipProps p) =>
      paperEventChip(context, p);

  @override
  Widget dayCell(BuildContext context, TgDayCellProps p) =>
      paperDayCell(context, p);

  @override
  Widget panel(BuildContext context, TgPanelProps p) => paperPanel(context, p);

  @override
  Widget brand(BuildContext context, TgBrandProps p) => paperBrand(context, p);

  @override
  Widget select(BuildContext context, TgSelectProps p) =>
      paperSelect(context, p);

  @override
  Widget weekStrip(BuildContext context, TgWeekStripProps p) =>
      paperWeekStrip(context, p);

  @override
  Widget calendarToggle(BuildContext context, TgCalendarToggleProps p) =>
      paperCalendarToggle(context, p);

  @override
  Widget menuButton(BuildContext context, TgMenuButtonProps p) =>
      paperMenuButton(context, p);

  @override
  Widget weekdays(BuildContext context, TgWeekdaysProps p) =>
      paperWeekdays(context, p);
}
