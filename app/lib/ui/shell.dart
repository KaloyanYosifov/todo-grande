import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../app/app_scope.dart';
import '../app/router.dart';
import '../data/db/app_database.dart';
import '../data/sync/sync_state.dart';
import 'components/components.dart';
import 'screens/task_sheet.dart';

/// The width up to which the app uses the phone layout.
const phoneMaxWidth = 840.0;

bool isPhone(BuildContext context) =>
    MediaQuery.sizeOf(context).width < phoneMaxWidth;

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
  const Shell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  TgNavItem _item(
    BuildContext context,
    String label,
    IconData icon,
    String path, {
    String? subPage,
  }) => TgNavItem(
    label: label,
    icon: icon,
    selected:
        location.startsWith(path) ||
        (subPage != null && location.startsWith(subPage)),
    onTap: () => context.go(path),
  );

  TgNavItem _settings(BuildContext context) => _item(
    context,
    'Settings',
    Icons.settings,
    Routes.settings,
    subPage: Routes.syncProblems,
  );

  List<TgNavItem> _items(BuildContext context, {required bool phone}) => [
    _item(context, 'Today', Icons.today, Routes.today),
    _item(context, 'Calendar', Icons.calendar_month, Routes.calendar),
    _item(context, 'Notes', Icons.notes, Routes.notes),
    if (phone) _item(context, 'Lists', Icons.list, Routes.lists),
    if (phone) _settings(context),
  ];

  /// The Google calendars to show or hide, on the calendar screen.
  Widget _calendars(BuildContext context, AppServices services) =>
      StreamBuilder<List<CalendarRow>>(
        stream: services.calendar.watchCalendars(),
        builder: (context, snap) {
          final calendars = snap.data ?? const <CalendarRow>[];
          return TgGroup(
            TgGroupProps(
              title: 'Calendars',
              children: [
                if (calendars.isEmpty)
                  TgItemRow(
                    TgItemRowProps(
                      title: 'No Google calendars',
                      subtitle: 'Connect Google in Settings',
                      semanticsLabel: 'Connect Google in Settings',
                      onTap: () => context.go(Routes.settings),
                    ),
                  ),
                for (final c in calendars)
                  TgCalendarToggle(
                    TgCalendarToggleProps(
                      name: c.name,
                      colorKey: c.isAppCalendar
                          ? 'task'
                          : c.color ?? 'personal',
                      value: c.shown,
                      semanticsLabel: 'Show ${c.name}',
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
    return Row(
      children: [
        KeyedSubtree(
          key: const ValueKey('tg-side-bar'),
          child: StreamBuilder<List<ListRow>>(
            stream: services.lists.watchLists(),
            builder: (context, snap) => TgSideBar(
              TgSideBarProps(
                title: 'Todo Grande',
                items: _items(context, phone: false),
                sections: [
                  if (location.startsWith(Routes.calendar))
                    _calendars(context, services)
                  else
                    TgGroup(
                      TgGroupProps(
                        title: 'Lists',
                        children: [
                          for (final l in snap.data ?? const <ListRow>[])
                            TgItemRow(
                              TgItemRowProps(
                                title: l.name,
                                semanticsLabel: l.name,
                                selected: location.startsWith(Routes.lists),
                                onTap: () => context.go(Routes.lists),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
                actions: [
                  TgButton(
                    TgButtonProps(
                      label: '+ Task',
                      semanticsLabel: '+ Task',
                      variant: TgButtonVariant.secondary,
                      onPressed: () => showTaskSheet(context),
                    ),
                  ),
                  if (!location.startsWith(Routes.calendar))
                    TgButton(
                      TgButtonProps(
                        label: '+ Note',
                        semanticsLabel: '+ Note',
                        variant: TgButtonVariant.secondary,
                        onPressed: () => context.go('${Routes.notes}?new=1'),
                      ),
                    ),
                ],
                footerItems: [_settings(context)],
                footer: [
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: SyncLabel(),
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}
