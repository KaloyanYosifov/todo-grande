import 'package:flutter/widgets.dart';

import 'props.dart';
import 'tg_kit_scope.dart';

/// A theme kit. It builds each generic component from its props. To add a
/// theme, write a class that implements [TgKit] and give it to [TgKitScope].
/// The compiler then lists each component that the new kit still lacks.
abstract class TgKit {
  const TgKit();

  /// The kit of the nearest [TgKitScope].
  static TgKit of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<TgKitScope>();
    assert(scope != null, 'No TgKitScope above this context');
    return scope!.kit;
  }

  Widget button(BuildContext context, TgButtonProps p);

  Widget textField(BuildContext context, TgTextFieldProps p);

  Widget checkbox(BuildContext context, TgCheckboxProps p);

  Widget switch_(BuildContext context, TgSwitchProps p);

  Widget badge(BuildContext context, TgBadgeProps p);

  Widget alert(BuildContext context, TgAlertProps p);

  Widget empty(BuildContext context, TgEmptyProps p);

  Widget tabs(BuildContext context, TgTabsProps p);

  Widget itemRow(BuildContext context, TgItemRowProps p);

  Widget group(BuildContext context, TgGroupProps p);

  Widget formRow(BuildContext context, TgFormRowProps p);

  Widget sheet(BuildContext context, TgSheetProps p);

  Widget question(BuildContext context, TgQuestionProps p);

  Widget summaryBoard(BuildContext context, TgSummaryBoardProps p);

  Widget syncLabel(BuildContext context, TgSyncLabelProps p);

  Widget sideBar(BuildContext context, TgSideBarProps p);

  Widget navBar(BuildContext context, TgNavBarProps p);

  Widget page(BuildContext context, TgPageProps p);

  Widget eventBlock(BuildContext context, TgEventBlockProps p);

  Widget eventChip(BuildContext context, TgEventChipProps p);

  Widget dayCell(BuildContext context, TgDayCellProps p);

  Widget panel(BuildContext context, TgPanelProps p);

  Widget brand(BuildContext context, TgBrandProps p);

  Widget select(BuildContext context, TgSelectProps p);

  Widget weekStrip(BuildContext context, TgWeekStripProps p);

  Widget calendarToggle(BuildContext context, TgCalendarToggleProps p);

  Widget menuButton(BuildContext context, TgMenuButtonProps p);

  Widget weekdays(BuildContext context, TgWeekdaysProps p);
}
