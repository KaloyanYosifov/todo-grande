import 'package:flutter/widgets.dart';

/// The props of the generic components. A kit builds a component from its
/// props only, so the props hold everything that a look needs.

/// A round button holds one short sign, for example ‹, › or +.
enum TgButtonVariant { primary, secondary, text, danger, round }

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
  });

  final String label;
  final VoidCallback? onPressed;
  final TgButtonVariant variant;
  final IconData? icon;
  final String? semanticsLabel;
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
  });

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
}

class TgCheckboxProps {
  const TgCheckboxProps({
    required this.value,
    required this.onChanged,
    required this.label,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String label;
}

class TgSwitchProps {
  const TgSwitchProps({
    required this.value,
    required this.onChanged,
    required this.label,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String label;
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
    this.leading,
    this.onTap,
    this.semanticsLabel,
    this.done = false,
    this.selected = false,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final String? trailing;
  final Widget? leading;
  final VoidCallback? onTap;
  final String? semanticsLabel;

  /// A selected row marks the open screen, for example in the side bar.
  final bool selected;

  /// A done row shows its title struck through.
  final bool done;
  final List<Widget> actions;
}

class TgGroupProps {
  const TgGroupProps({required this.title, required this.children});

  final String title;
  final List<Widget> children;
}

class TgFormRowProps {
  const TgFormRowProps({required this.label, required this.child});

  final String label;
  final Widget child;
}

class TgSheetProps {
  const TgSheetProps({
    required this.title,
    required this.child,
    this.actions = const [],
  });

  final String title;
  final Widget child;
  final List<Widget> actions;
}

class TgSummaryLine {
  const TgSummaryLine(this.label, this.value, {this.tone = TgTone.neutral});

  final String label;
  final String value;
  final TgTone tone;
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
    required this.icon,
    required this.onTap,
    this.selected = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool selected;
}

class TgSideBarProps {
  const TgSideBarProps({
    required this.title,
    required this.items,
    this.sections = const [],
    this.actions = const [],
    this.footerItems = const [],
    this.footer = const [],
  });

  final String title;
  final List<TgNavItem> items;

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
  });

  final String title;
  final Widget body;

  /// Shows at the right end of the title row.
  final List<Widget> actions;

  /// Shows right after the title, for example the previous and next buttons.
  final List<Widget> navigation;

  /// Shows under the title, for example the sync label on a phone.
  final Widget? header;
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

  /// A dashed border marks a task that Google moved in the last 24 hours.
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
