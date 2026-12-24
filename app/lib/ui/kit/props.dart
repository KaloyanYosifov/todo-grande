import 'package:flutter/widgets.dart';

/// The props of the generic components. A kit builds a component from its
/// props only, so the props hold everything that a look needs.

/// A round button holds one short sign, for example ‹, › or +.
/// A soft danger button is the second answer of a question. A danger text
/// button starts a question. A chip is a small quick choice.
enum TgButtonVariant {
  primary,
  secondary,
  text,
  danger,
  dangerSoft,
  dangerText,
  chip,
  round,
}

enum TgTone { neutral, info, success, warning, danger }

/// The kind of the sync label. Each kit picks the dot color from it.
enum TgSyncKind { synced, syncing, offline, notSynced, attention, error }

/// A color key of a calendar item: `task`, `work`, `personal`, or a
/// `#RRGGBB` color from Google.
typedef TgColorKey = String;

class TgButtonProps {
  const TgButtonProps({
    required this.label,
    required this.onPressed,
    this.variant = TgButtonVariant.primary,
    this.icon,
    this.semanticsLabel,
    this.shortcut,
    this.selected = false,
  });

  /// Marks the chosen chip, or a round button that is on.
  final bool selected;
  final String label;
  final VoidCallback? onPressed;
  final TgButtonVariant variant;
  final IconData? icon;
  final String? semanticsLabel;

  /// The key that does the same, shown as a hint, for example "N".
  final String? shortcut;
}

class TgTextFieldProps {
  const TgTextFieldProps({
    required this.label,
    this.controller,
    this.hint,
    this.obscure = false,
    this.onChanged,
    this.onSubmitted,
    this.keyboardType,
    this.autofocus = false,
    this.maxLines = 1,
    this.errorText,
    this.focusNode,
    this.showLabel = true,
    this.prefixIcon,
    this.bare = false,
    this.heading = false,
  });

  /// The field is the title of a sheet and has the size of a title.
  final bool heading;
  final String label;
  final TextEditingController? controller;
  final String? hint;
  final bool obscure;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputType? keyboardType;
  final bool autofocus;

  /// Null means no limit (a multi-line editor).
  final int? maxLines;
  final String? errorText;
  final FocusNode? focusNode;
  final bool showLabel;

  /// An icon at the start of a one-line field, for example a search glass.
  final IconData? prefixIcon;

  /// A bare field has no frame, for a value in a form row. A bare multi-line
  /// field grows with its text.
  final bool bare;
}

class TgCheckboxProps {
  const TgCheckboxProps({
    required this.value,
    required this.onChanged,
    required this.label,
    this.round = false,
  });

  final bool round;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String label;
}

class TgSwitchProps {
  const TgSwitchProps({
    required this.value,
    required this.onChanged,
    required this.label,
    this.text,
    this.icon,
  });

  /// Shows before the label in a sheet.
  final IconData? icon;
  final bool value;
  final ValueChanged<bool>? onChanged;

  /// The name for a screen reader, and the visible text when [text] is null.
  final String label;
  final String? text;
}

class TgBadgeProps {
  const TgBadgeProps({required this.text, this.tone = TgTone.neutral});

  final String text;
  final TgTone tone;
}

class TgAlertProps {
  const TgAlertProps({
    required this.message,
    this.tone = TgTone.info,
    this.actions = const [],
  });

  final String message;
  final TgTone tone;
  final List<Widget> actions;
}

class TgEmptyProps {
  const TgEmptyProps({required this.message, this.action});

  final String message;
  final Widget? action;
}

class TgTabsProps {
  const TgTabsProps({
    required this.tabs,
    required this.selected,
    required this.onSelect,
    required this.label,
    this.semanticsLabels,
    this.expand = false,
  });

  /// The tabs share the full width in equal parts.
  final bool expand;

  final List<String> tabs;
  final int selected;
  final ValueChanged<int> onSelect;
  final String label;

  /// The names of the tabs for a screen reader, when the tab text is short.
  final List<String>? semanticsLabels;
}

class TgItemRowProps {
  const TgItemRowProps({
    required this.title,
    this.subtitle,
    this.trailing,
    this.trailingTone = TgTone.neutral,
    this.trailingIcon,
    this.leading,
    this.onTap,
    this.semanticsLabel,
    this.done = false,
    this.selected = false,
    this.actions = const [],
    this.inline = false,
    this.subtitleIcon,
    this.subtitleAlert,
  });

  final String title;
  final String? subtitle;

  /// A small icon before the subtitle, for example for a repeat.
  final IconData? subtitleIcon;

  /// A text after the subtitle in the danger color.
  final String? subtitleAlert;

  /// An inline row has no line under it and shows the subtitle after the
  /// title, for example a task line in a note.
  final bool inline;
  final String? trailing;

  /// The color of the trailing text, for example danger for an overdue date.
  final TgTone trailingTone;

  /// An icon at the end, in the trailing tone, for example a check mark.
  final IconData? trailingIcon;
  final Widget? leading;
  final VoidCallback? onTap;
  final String? semanticsLabel;

  /// A selected row marks the open screen, for example in the side bar.
  final bool selected;

  /// A done row shows its title struck through.
  final bool done;
  final List<Widget> actions;
}

/// A question with a few answers, for example before a delete.
class TgQuestionProps {
  const TgQuestionProps({
    required this.icon,
    required this.question,
    required this.actions,
    this.text,
    this.tone = TgTone.neutral,
  });

  final IconData icon;

  /// Danger for an answer that the user cannot undo.
  final TgTone tone;
  final String question;

  /// What the answers do.
  final String? text;

  /// The answers, the main one first.
  final List<Widget> actions;
}

/// A band is a full-width title strip. A label is a small title, for
/// example in the side bar.
enum TgGroupStyle { band, label }

class TgGroupProps {
  const TgGroupProps({
    required this.title,
    required this.children,
    this.style = TgGroupStyle.band,
  });

  final String title;
  final List<Widget> children;
  final TgGroupStyle style;
}

class TgFormRowProps {
  const TgFormRowProps({
    required this.label,
    required this.child,
    this.icon,
    this.onTap,
    this.semanticsLabel,
  });

  final String label;

  /// Shows before the label in a sheet.
  final IconData? icon;
  final Widget child;

  /// A row with a tap shows a chevron, for example to open a picker.
  final VoidCallback? onTap;
  final String? semanticsLabel;
}

class TgSheetProps {
  const TgSheetProps({
    required this.title,
    required this.child,
    this.titleField,
    this.leading,
    this.tags = const [],
    this.actions = const [],
    this.startAction,
    this.onClose,
    this.closeLabel = 'Close',
  });

  final String title;
  final Widget child;

  /// Shows in place of [title], which then only names the sheet.
  final Widget? titleField;

  /// Shows before the title, for example a checkbox.
  final Widget? leading;

  /// Small choices under the title.
  final List<Widget> tags;

  /// Buttons under the content, the main one last.
  final List<Widget> actions;

  /// A quiet button away from [actions], for example Delete.
  final Widget? startAction;

  /// Shows a close button after the title.
  final VoidCallback? onClose;
  final String closeLabel;
}

class TgSummaryLine {
  const TgSummaryLine(
    this.label,
    this.value, {
    this.tone = TgTone.neutral,
    this.sub = false,
  });

  final String label;
  final String value;
  final TgTone tone;

  /// A sub line belongs to the line above it and shows smaller.
  final bool sub;
}

class TgSummaryBoardProps {
  const TgSummaryBoardProps({required this.lines});

  final List<TgSummaryLine> lines;
}

class TgSyncLabelProps {
  const TgSyncLabelProps({required this.text, required this.kind, this.onTap});

  final String text;
  final TgSyncKind kind;
  final VoidCallback? onTap;
}

class TgNavItem {
  const TgNavItem({
    required this.label,
    this.icon,
    required this.onTap,
    this.selected = false,
    this.shortcut,
  });

  final String label;

  /// Null shows the label alone, for example a note title.
  final IconData? icon;
  final VoidCallback onTap;
  final bool selected;

  /// The key that opens the item, shown as a hint, for example "1".
  final String? shortcut;
}

/// A titled group of nav items in the side bar, for example the lists.
class TgNavGroup {
  const TgNavGroup({required this.title, required this.items});

  final String title;
  final List<TgNavItem> items;
}

class TgSideBarProps {
  const TgSideBarProps({
    required this.title,
    required this.items,
    this.subtitle,
    this.navGroups = const [],
    this.sections = const [],
    this.actions = const [],
    this.footerItems = const [],
    this.footer = const [],
  });

  final String title;
  final String? subtitle;
  final List<TgNavItem> items;

  /// Groups of nav items under the items.
  final List<TgNavGroup> navGroups;

  /// Nav items at the bottom, above the footer.
  final List<TgNavItem> footerItems;

  /// Extra blocks under the items, for example the lists or the calendars.
  final List<Widget> sections;
  final List<Widget> actions;
  final List<Widget> footer;
}

class TgNavBarProps {
  const TgNavBarProps({required this.items});

  final List<TgNavItem> items;
}

class TgPageProps {
  const TgPageProps({
    required this.title,
    required this.body,
    this.actions = const [],
    this.navigation = const [],
    this.header,
    this.maxWidth,
    this.titleOptions = const [],
  });

  final String title;
  final Widget body;

  /// Other titles of this page. The title keeps the width of the widest one,
  /// so that [navigation] does not move when the title changes.
  final List<String> titleOptions;

  /// Shows at the right end of the title row.
  final List<Widget> actions;

  /// Shows right after the title, for example the previous and next buttons.
  final List<Widget> navigation;

  /// Shows under the title, for example the sync label on a phone.
  final Widget? header;

  /// A narrower page keeps the title and the body in a column of this width.
  final double? maxWidth;
}

class TgEventBlockProps {
  const TgEventBlockProps({
    required this.title,
    required this.colorKey,
    this.subtitle,
    this.detail,
    this.onTap,
    this.dashed = false,
    this.done = false,
    this.task = false,
  });

  final String title;
  final String? subtitle;

  /// A third line, for example the calendar name.
  final String? detail;
  final TgColorKey colorKey;
  final VoidCallback? onTap;

  /// A dashed border marks a task that a calendar moved in the last 24 hours.
  final bool dashed;
  final bool done;

  /// A task shows a check box sign before its title.
  final bool task;
}

class TgEventChipProps {
  const TgEventChipProps({
    required this.title,
    required this.colorKey,
    this.time,
    this.onTap,
    this.task = false,
    this.done = false,
  });

  final String title;
  final TgColorKey colorKey;

  /// The start time before the title, for a timed item.
  final String? time;
  final VoidCallback? onTap;

  /// A task shows a check box sign before its title.
  final bool task;
  final bool done;
}

class TgDayCellProps {
  const TgDayCellProps({
    required this.day,
    required this.semanticsLabel,
    this.label,
    this.isToday = false,
    this.inMonth = true,
    this.chips = const [],
    this.moreCount = 0,
    this.onTap,
  });

  final int day;

  /// Shows instead of the day number, for example "Nov 30".
  final String? label;
  final String semanticsLabel;
  final bool isToday;
  final bool inMonth;
  final List<Widget> chips;
  final int moreCount;
  final VoidCallback? onTap;
}

/// The app mark with its name. [large] is for a screen of its own, for
/// example the login.
class TgBrandProps {
  const TgBrandProps({required this.title, this.subtitle, this.large = false});

  final String title;
  final String? subtitle;
  final bool large;
}

/// A raised card, for example around the calendar grid.
class TgPanelProps {
  const TgPanelProps({required this.child});

  final Widget child;
}

/// The days of one week in a row, for a phone. Each day shows a letter over
/// its number.
class TgWeekStripProps {
  const TgWeekStripProps({
    required this.letters,
    required this.days,
    required this.semanticsLabels,
    required this.selected,
    required this.onSelect,
  });

  final List<String> letters;
  final List<String> days;
  final List<String> semanticsLabels;
  final int selected;
  final ValueChanged<int> onSelect;
}

/// Seven day buttons. A tap adds or removes a day, but the last selected day
/// stays.
class TgWeekdaysProps {
  const TgWeekdaysProps({
    required this.selected,
    required this.onChanged,
    this.weekStart = DateTime.monday,
  });

  /// [DateTime] weekdays.
  final Set<int> selected;
  final ValueChanged<Set<int>> onChanged;

  /// The first button, as a [DateTime] weekday.
  final int weekStart;
}

/// A calendar that the user can show or hide: a color mark, the name and a
/// check box.
class TgCalendarToggleProps {
  const TgCalendarToggleProps({
    required this.name,
    required this.colorKey,
    required this.value,
    required this.onChanged,
    required this.semanticsLabel,
  });

  final String name;
  final TgColorKey colorKey;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String semanticsLabel;
}

/// A small button that opens a menu of options, for example a list filter.
/// A choice of one option, as the value of a form row. [selected] is an
/// index in [options], or null for no choice.
class TgSelectProps {
  const TgSelectProps({
    required this.options,
    required this.selected,
    required this.onSelect,
    this.semanticsLabel,
    this.expand = true,
    this.chip = false,
  });

  /// A small rounded choice, for example under the title of a sheet.
  final bool chip;
  final List<String> options;
  final int? selected;
  final ValueChanged<int> onSelect;
  final String? semanticsLabel;

  /// Fills the width of the row, with the chevron at the end.
  final bool expand;
}

class TgMenuButtonProps {
  const TgMenuButtonProps({
    required this.options,
    required this.selected,
    required this.onSelect,
    required this.semanticsLabel,
  });

  final List<String> options;
  final int selected;
  final ValueChanged<int> onSelect;
  final String semanticsLabel;
}
