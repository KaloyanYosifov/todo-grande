import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_scope.dart';
import '../../app/router.dart';
import '../../data/db/app_database.dart';
import '../../data/repos/lists_repo.dart';
import '../../data/repos/settings_repo.dart';
import '../../data/sync/sync_state.dart';
import '../../domain/quick_add.dart' show hhmm;
import '../components/components.dart';
import '../shell.dart';
import '../widgets/sheet_dialog.dart';
import '../widgets/watch.dart';
import 'apple_calendar_group.dart';

/// Sets the time zone of the user to the device zone when the two differ.
Future<void> applyDeviceTimeZone(
  SettingsRepo repo,
  Future<String> Function() deviceZone,
) async {
  final settings = await repo.settings();
  if (settings == null) return;
  final zone = await deviceZone();
  if (zone.isNotEmpty && zone != settings.timeZone) {
    await repo.setTimeZone(zone);
  }
}

String _googleReason(String? reason) => switch (reason) {
  'denied' || 'access_denied' => 'Google access was not given.',
  _ => 'Google did not connect (${reason ?? 'unknown'}). Try again.',
};

/// The calendar connections, the shown calendars and the time zone.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.googleResult, this.googleReason});

  /// `connected` or `error`, from the redirect after the Google consent page.
  final String? googleResult;
  final String? googleReason;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String? _error;

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) setState(() => _error = null);
    } on Object {
      if (mounted) {
        setState(() => _error = 'The server cannot be reached. Try again.');
      }
    }
  }

  Future<void> _connect(AppServices s) =>
      _run(() async => s.openUrl(await s.google.connect()));

  /// Logout deletes the local data, so it asks first while changes wait
  /// for the upload.
  Future<void> _logout(AppServices s) async {
    final pending = s.syncState.value.pending;
    if (pending > 0 &&
        !await confirm(
          context,
          'Log out and lose changes?',
          text:
              '$pending ${pending == 1 ? 'change is' : 'changes are'} not on '
              'the server yet.',
          action: 'Log out',
          icon: Icons.logout,
        )) {
      return;
    }
    await s.auth.logout();
  }

  Widget _google(AppServices s, GoogleStatusRow? status) {
    Widget buttons(List<Widget> children) => Padding(
      padding: const EdgeInsets.all(14),
      child: Wrap(spacing: 8, runSpacing: 8, children: children),
    );
    switch (status?.status) {
      case 'revoked':
        return TgGroup(
          TgGroupProps(
            title: 'Google Calendar',
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: TgAlert(
                  TgAlertProps(
                    message:
                        'Google access was revoked. Tasks do not reach Google.',
                    tone: TgTone.danger,
                    actions: [
                      TgButton(
                        TgButtonProps(
                          label: 'Reconnect Google',
                          semanticsLabel: 'Reconnect Google',
                          onPressed: () => _connect(s),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      case 'ok':
        final last = DateTime.tryParse(status?.lastSyncedAt ?? '')?.toLocal();
        return Watch<List<CalendarRow>>(
          stream: () => s.calendar.watchCalendars(),
          builder: (context, snap) {
            final calendars = [
              for (final c in snap.data ?? const <CalendarRow>[])
                if (c.provider != 'apple') c,
            ];
            final app = calendars.where((c) => c.isAppCalendar).firstOrNull;
            return TgGroup(
              TgGroupProps(
                title: 'Google Calendar',
                children: [
                  TgFormRow(
                    TgFormRowProps(
                      label: 'Account',
                      child: Text(
                        last == null
                            ? 'Connected'
                            : 'Connected · synced ${hhmm(last)}',
                      ),
                    ),
                  ),
                  TgFormRow(
                    TgFormRowProps(
                      label: 'Tasks go to',
                      child: Text(
                        '${app?.name ?? 'Todo Grande'} (made by the app)',
                      ),
                    ),
                  ),
                  if (status?.error != null)
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: TgAlert(
                        TgAlertProps(
                          message: status!.error!,
                          tone: TgTone.warning,
                        ),
                      ),
                    ),
                  for (final c in calendars.where((c) => !c.isAppCalendar))
                    TgSwitch(
                      TgSwitchProps(
                        value: c.shown,
                        label: 'Show ${c.name}',
                        text: c.name,
                        onChanged: (v) => s.calendar.setShown(c.id, v),
                      ),
                    ),
                  buttons([
                    TgButton(
                      TgButtonProps(
                        label: 'Sync now',
                        semanticsLabel: 'Sync now',
                        variant: TgButtonVariant.secondary,
                        onPressed: () => _run(s.google.syncNow),
                      ),
                    ),
                    TgButton(
                      TgButtonProps(
                        label: 'Disconnect',
                        semanticsLabel: 'Disconnect Google',
                        variant: TgButtonVariant.text,
                        onPressed: () async {
                          if (await confirm(
                            context,
                            'Disconnect Google?',
                            text:
                                'Your tasks stay here. The events stay in '
                                'Google Calendar and no longer change.',
                            action: 'Disconnect',
                            icon: Icons.link_off,
                          )) {
                            await _run(s.google.disconnect);
                          }
                        },
                      ),
                    ),
                  ]),
                ],
              ),
            );
          },
        );
      default:
        return TgGroup(
          TgGroupProps(
            title: 'Google Calendar',
            children: [
              const TgFormRow(
                TgFormRowProps(label: 'Account', child: Text('Not connected')),
              ),
              buttons([
                TgButton(
                  TgButtonProps(
                    label: 'Connect Google',
                    semanticsLabel: 'Connect Google',
                    onPressed: () => _connect(s),
                  ),
                ),
              ]),
            ],
          ),
        );
    }
  }

  /// Each list with its members, and the invite row. Both open Lists.
  Widget _sharedLists(AppServices s) => Watch<List<ListRow>>(
    stream: () => s.lists.watchLists(),
    builder: (context, snap) => TgGroup(
      TgGroupProps(
        title: 'Shared lists',
        children: [
          for (final l in snap.data ?? const <ListRow>[])
            if (!l.isInbox)
              Watch<List<Member>>(
                stream: () => s.lists.watchMembers(l.id),
                inputs: [l.id],
                builder: (context, members) => TgFormRow(
                  TgFormRowProps(
                    label: l.name,
                    semanticsLabel: 'Members of ${l.name}',
                    onTap: () => context.go(Routes.lists),
                    child: Text(
                      [
                        for (final m in members.data ?? const <Member>[])
                          m.userId == s.userId() ? 'You' : m.name,
                      ].join(', '),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
          TgFormRow(
            TgFormRowProps(
              label: 'Invite',
              semanticsLabel: 'Make an invite link',
              onTap: () => context.go(Routes.lists),
              child: Text(
                'Make an invite link',
                style: TextStyle(color: Theme.of(context).colorScheme.primary),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final body = ListView(
      children: [
        if (widget.googleResult == 'connected')
          const TgAlert(
            TgAlertProps(message: 'Google connected', tone: TgTone.success),
          ),
        if (widget.googleResult == 'error')
          TgAlert(
            TgAlertProps(
              message: _googleReason(widget.googleReason),
              tone: TgTone.danger,
            ),
          ),
        if (_error != null)
          TgAlert(TgAlertProps(message: _error!, tone: TgTone.danger)),
        Watch<GoogleStatusRow?>(
          stream: () => s.settings.watchGoogleStatus(),
          builder: (context, snap) => _google(s, snap.data),
        ),
        const AppleCalendarGroup(),
        _sharedLists(s),
        TgGroup(
          TgGroupProps(
            title: 'Sync',
            children: [
              ValueListenableBuilder<SyncState>(
                valueListenable: s.syncState,
                builder: (context, sync, _) => TgFormRow(
                  TgFormRowProps(label: 'Status', child: Text(sync.label)),
                ),
              ),
              TgFormRow(
                TgFormRowProps(
                  label: 'Problems',
                  semanticsLabel: 'Sync problems',
                  onTap: () => context.go(Routes.syncProblems),
                  child: const Text('Sync problems'),
                ),
              ),
            ],
          ),
        ),
        Watch<UserSettingsRow?>(
          stream: () => s.settings.watchSettings(),
          builder: (context, snap) => TgGroup(
            TgGroupProps(
              title: 'Account',
              children: [
                TgFormRow(
                  TgFormRowProps(
                    label: 'Time zone',
                    child: Text(snap.data?.timeZone ?? ''),
                  ),
                ),
                TgFormRow(
                  TgFormRowProps(
                    label: 'Session',
                    semanticsLabel: 'Log out',
                    onTap: () => _logout(s),
                    child: const Text('Log out'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    return TgPage(
      TgPageProps(
        title: 'Settings',
        header: const PhoneSyncLabel(),
        maxWidth: pageWidth(context),
        body: pageBody(context, body),
      ),
    );
  }
}
