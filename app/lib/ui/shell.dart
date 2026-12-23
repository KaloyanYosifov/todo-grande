import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../app/app_scope.dart';
import '../app/router.dart';
import '../data/db/app_database.dart';
import '../data/repos/calendar_repo.dart' show providerName;
import '../data/sync/sync_state.dart';
import 'components/components.dart';
import 'screens/task_sheet.dart';
import 'widgets/watch.dart';

/// The width up to which the app uses the phone layout.
const phoneMaxWidth = 840.0;

bool isPhone(BuildContext context) =>
    MediaQuery.sizeOf(context).width < phoneMaxWidth;

/// The width of the content column on a wide screen; a phone uses the full
/// width.
double? pageWidth(BuildContext context) => isPhone(context) ? null : 680;

/// The body of a screen: a card on a wide screen, the bare body on a phone.
Widget pageBody(BuildContext context, Widget body) => isPhone(context)
    ? body
    : Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
        child: TgPanel(TgPanelProps(child: body)),
      );

/// The Google sync line under the app sync label in the side bar.
class GoogleSyncLabel extends StatelessWidget {
  const GoogleSyncLabel({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Watch<GoogleStatusRow?>(
      stream: () => s.settings.watchGoogleStatus(),
      builder: (context, snap) {
        final status = snap.data;
        final last = DateTime.tryParse(status?.lastSyncedAt ?? '')?.toLocal();
        return switch (status?.status) {
          'ok' => TgSyncLabel(
            TgSyncLabelProps(
              text: last == null
                  ? 'Google connected'
                  : 'Google synced ${timeAgo(s.now().difference(last))}',
              kind: TgSyncKind.synced,
            ),
          ),
          'revoked' => TgSyncLabel(
            TgSyncLabelProps(
              text: 'Google access revoked',
              kind: TgSyncKind.error,
              onTap: () => context.go(Routes.settings),
            ),
          ),
          _ => const SizedBox.shrink(),
        };
      },
    );
  }
}

/// The Apple sync line under the Google sync line.
class AppleSyncLabel extends StatelessWidget {
  const AppleSyncLabel({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Watch<AppleStatusRow?>(
      stream: () => s.settings.watchAppleStatus(),
      builder: (context, snap) {
        final status = snap.data;
        final last = DateTime.tryParse(status?.lastSyncedAt ?? '')?.toLocal();
        final (text, kind) = switch (status) {
          AppleStatusRow(status: 'ok', error: null) => (
            last == null
                ? 'Apple connected'
                : 'Apple synced ${timeAgo(s.now().difference(last))}',
            TgSyncKind.synced,
          ),
          AppleStatusRow(status: 'ok') => (
            'Apple does not sync now',
            TgSyncKind.attention,
          ),
          AppleStatusRow(status: 'revoked' || 'error') => (
            'Apple needs a new connection',
            TgSyncKind.error,
          ),
          _ => (null, TgSyncKind.synced),
        };
        if (text == null) return const SizedBox.shrink();
        return TgSyncLabel(
          TgSyncLabelProps(
            text: text,
            kind: kind,
            onTap: kind == TgSyncKind.synced
                ? null
                : () => context.go(Routes.settings),
          ),
        );
      },
    );
  }
}

/// The sync label from the app services.
class SyncLabel extends StatelessWidget {
  const SyncLabel({super.key});

  @override
  Widget build(BuildContext context) {
    final sync = AppScope.of(context).syncState;
    return ValueListenableBuilder<SyncState>(
      valueListenable: sync,
      builder: (context, s, _) => TgSyncLabel(
        TgSyncLabelProps(
          text: s.label,
          kind: s.kind,
          onTap: s.kind == TgSyncKind.attention
              ? () => context.go(Routes.syncProblems)
              : null,
        ),
      ),
    );
  }
}

/// The sync label under the header of a screen, on a phone only. On a wide
/// screen the side bar shows it.
class PhoneSyncLabel extends StatelessWidget {
  const PhoneSyncLabel({super.key});

  @override
  Widget build(BuildContext context) =>
      isPhone(context) ? const SyncLabel() : const SizedBox.shrink();
}

/// The frame around the screens: the side bar on a wide screen, the bottom
/// nav bar on a phone.
class Shell extends StatelessWidget {
  const Shell({
    super.key,
    required this.location,
    required this.child,
    this.listId,
  });

  final String location;
  final Widget child;

  /// The list that Today shows, from `?list=`.
  final String? listId;

  TgNavItem _item(
    BuildContext context,
    String label,
    IconData icon,
    String path, {
    List<String> subPages = const [],
    String? shortcut,
  }) => TgNavItem(
    label: label,
    icon: icon,
    shortcut: shortcut,
    selected:
        location.startsWith(path) ||
        subPages.any((p) => location.startsWith(p)),
    onTap: () => context.go(path),
  );

  List<TgNavItem> _items(BuildContext context, {required bool phone}) => [
    _item(
      context,
      'Today',
      Icons.wb_sunny_outlined,
      Routes.today,
      shortcut: phone ? null : '1',
    ),
    _item(
      context,
      'Calendar',
      Icons.calendar_month_outlined,
      Routes.calendar,
      shortcut: phone ? null : '2',
    ),
    _item(
      context,
      'Notes',
      Icons.description_outlined,
      Routes.notes,
      shortcut: phone ? null : '3',
    ),
    // On a phone, Settings opens from the Lists screen.
    if (phone)
      _item(
        context,
        'Lists',
        Icons.list,
        Routes.lists,
        subPages: const [Routes.settings, Routes.syncProblems],
      ),
  ];

  /// The calendars to show or hide, on the calendar screen.
  Widget _calendars(BuildContext context, AppServices services) =>
      Watch<List<CalendarRow>>(
        stream: () => services.calendar.watchCalendars(),
        builder: (context, snap) {
          // The tasks are the app calendar, and they always show.
          final calendars = [
            for (final c in snap.data ?? const <CalendarRow>[])
              if (!c.isAppCalendar) c,
          ];
          // Both providers can have a calendar with the same name.
          String label(CalendarRow c) =>
              calendars.where((o) => o.name == c.name).length > 1
              ? '${c.name} (${providerName(c.provider)})'
              : c.name;
          return TgGroup(
            TgGroupProps(
              title: 'Calendars',
              style: TgGroupStyle.label,
              children: [
                if (calendars.isEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TgButton(
                      TgButtonProps(
                        label: 'Connect a calendar',
                        semanticsLabel: 'Connect a calendar in Settings',
                        variant: TgButtonVariant.text,
                        onPressed: () => context.go(Routes.settings),
                      ),
                    ),
                  ),
                for (final c in calendars)
                  TgCalendarToggle(
                    TgCalendarToggleProps(
                      name: label(c),
                      colorKey: c.color ?? 'personal',
                      value: c.shown,
                      semanticsLabel: 'Show ${label(c)}',
                      onChanged: (v) => services.calendar.setShown(c.id, v),
                    ),
                  ),
              ],
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    if (isPhone(context)) {
      return Column(
        children: [
          Expanded(child: child),
          KeyedSubtree(
            key: const ValueKey('tg-nav-bar'),
            child: TgNavBar(TgNavBarProps(items: _items(context, phone: true))),
          ),
        ],
      );
    }
    final services = AppScope.of(context);
    final onCalendar = location.startsWith(Routes.calendar);
    final onNotes = location.startsWith(Routes.notes);
    return _ShellKeys(
      child: Row(
        children: [
          KeyedSubtree(
            key: const ValueKey('tg-side-bar'),
            child: Watch<List<NoteRow>>(
              stream: () => onNotes ? services.notes.watchNotes() : null,
              inputs: [onNotes],
              builder: (context, notes) => Watch<List<ListRow>>(
                stream: () => services.lists.watchLists(),
                builder: (context, snap) => TgSideBar(
                  TgSideBarProps(
                    title: 'Todo Grande',
                    subtitle: 'Tasks, notes, calendar',
                    items: _items(context, phone: false),
                    navGroups: [
                      if (onNotes)
                        TgNavGroup(
                          title: 'Notes',
                          items: [
                            for (final n
                                in (notes.data ?? const <NoteRow>[]).take(12))
                              TgNavItem(
                                label: n.title,
                                selected: location == Routes.note(n.id),
                                onTap: () => context.go(Routes.note(n.id)),
                              ),
                          ],
                        )
                      else if (!onCalendar)
                        TgNavGroup(
                          title: 'Lists',
                          items: [
                            for (final l in snap.data ?? const <ListRow>[])
                              TgNavItem(
                                label: l.name,
                                icon: l.ownerId == services.userId()
                                    ? Icons.list
                                    : Icons.people_outline,
                                selected:
                                    location == Routes.today && listId == l.id,
                                onTap: () => context.go(Routes.todayList(l.id)),
                              ),
                            TgNavItem(
                              label: 'Manage lists',
                              icon: Icons.tune,
                              selected: location == Routes.lists,
                              onTap: () => context.go(Routes.lists),
                            ),
                          ],
                        ),
                    ],
                    sections: [if (onCalendar) _calendars(context, services)],
                    actions: [
                      TgButton(
                        TgButtonProps(
                          label: '+ Task',
                          semanticsLabel: '+ Task',
                          shortcut: 'N',
                          onPressed: () => showTaskSheet(context),
                        ),
                      ),
                      if (!onCalendar)
                        TgButton(
                          TgButtonProps(
                            label: '+ Note',
                            semanticsLabel: '+ Note',
                            shortcut: 'M',
                            variant: TgButtonVariant.secondary,
                            onPressed: () =>
                                context.go('${Routes.notes}?new=1'),
                          ),
                        ),
                    ],
                    footerItems: [
                      _item(
                        context,
                        'Settings',
                        Icons.settings_outlined,
                        Routes.settings,
                        subPages: const [Routes.syncProblems],
                      ),
                    ],
                    footer: [
                      const Padding(
                        padding: EdgeInsets.fromLTRB(20, 4, 12, 4),
                        child: SyncLabel(),
                      ),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(20, 0, 12, 4),
                        child: GoogleSyncLabel(),
                      ),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(20, 0, 12, 14),
                        child: AppleSyncLabel(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// The keys of the wide layout: 1, 2 and 3 open Today, Calendar and Notes,
/// N opens a new task and M a new note. A key in a text field stays text.
class _ShellKeys extends StatefulWidget {
  const _ShellKeys({required this.child});

  final Widget child;

  @override
  State<_ShellKeys> createState() => _ShellKeysState();
}

class _ShellKeysState extends State<_ShellKeys> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _typing() {
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus == null) return false;
    return focus.widget is EditableText ||
        focus.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return false;
    }
    // A sheet or a dialog over the shell keeps its keys.
    if (!(ModalRoute.of(context)?.isCurrent ?? true) || _typing()) return false;
    final VoidCallback? action = switch (event.logicalKey) {
      LogicalKeyboardKey.digit1 => () => context.go(Routes.today),
      LogicalKeyboardKey.digit2 => () => context.go(Routes.calendar),
      LogicalKeyboardKey.digit3 => () => context.go(Routes.notes),
      LogicalKeyboardKey.keyN => () => showTaskSheet(context),
      LogicalKeyboardKey.keyM => () => context.go('${Routes.notes}?new=1'),
      _ => null,
    };
    action?.call();
    return action != null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
