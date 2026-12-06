import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_scope.dart';
import '../../app/router.dart';
import '../../data/auth/session.dart';
import '../../data/db/app_database.dart';
import '../../data/repos/settings_repo.dart';
import '../components/components.dart';
import '../shell.dart';
import 'task_sheet.dart' show confirm;

const _tzMarker = 'todo_grande.timeZoneSet';

/// Sets the time zone of the user to the device zone once per user on this
/// device. Later changes are the user's choice.
Future<void> applyDeviceTimeZone(
  SettingsRepo repo,
  Future<String> Function() deviceZone,
  SecureStore store,
) async {
  final settings = await repo.settings();
  if (settings == null) return;
  final marker = '$_tzMarker.${settings.userId}';
  if (await store.read(marker) != null) return;
  final zone = await deviceZone();
  if (zone.isNotEmpty && zone != settings.timeZone)
    await repo.setTimeZone(zone);
  await store.write(marker, zone);
}

String _googleReason(String? reason) => switch (reason) {
  'denied' || 'access_denied' => 'Google access was not given.',
  _ => 'Google did not connect (${reason ?? 'unknown'}). Try again.',
};

/// Google Calendar, the shown calendars and the time zone.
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
      if (mounted)
        setState(() => _error = 'The server cannot be reached. Try again.');
    }
  }

  Future<void> _connect(AppServices s) =>
      _run(() async => s.openUrl(await s.google.connect()));

  Widget _google(AppServices s, GoogleStatusRow? status) {
    final connectButton = TgButton(
      TgButtonProps(
        label: 'Connect Google',
        semanticsLabel: 'Connect Google',
        onPressed: () => _connect(s),
      ),
    );
    switch (status?.status) {
      case 'revoked':
        return TgAlert(
          TgAlertProps(
            message: 'Google access was revoked. Tasks do not reach Google.',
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
        );
      case 'ok':
        final last = DateTime.tryParse(status?.lastSyncedAt ?? '')?.toLocal();
        return StreamBuilder<List<CalendarRow>>(
          stream: s.calendar.watchCalendars(),
          builder: (context, snap) {
            final calendars = snap.data ?? const <CalendarRow>[];
            final app = calendars.where((c) => c.isAppCalendar).firstOrNull;
            return TgGroup(
              TgGroupProps(
                title: 'Google Calendar',
                children: [
                  TgItemRow(
                    TgItemRowProps(
                      title: 'Google: connected',
                      subtitle: last == null
                          ? null
                          : 'Last sync ${last.toString().substring(0, 16)}',
                    ),
                  ),
                  TgItemRow(
                    TgItemRowProps(
                      title: 'Tasks go to: ${app?.name ?? 'Todo Grande'}',
                    ),
                  ),
                  if (status?.error != null)
                    TgAlert(
                      TgAlertProps(
                        message: status!.error!,
                        tone: TgTone.warning,
                      ),
                    ),
                  for (final c in calendars.where((c) => !c.isAppCalendar))
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: TgSwitch(
                        TgSwitchProps(
                          value: c.shown,
                          label: 'Show ${c.name}',
                          onChanged: (v) => s.calendar.setShown(c.id, v),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Wrap(
                      spacing: 8,
                      children: [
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
                                action: 'Disconnect',
                              )) {
                                await _run(s.google.disconnect);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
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
              const TgItemRow(
                TgItemRowProps(
                  title: 'Dated tasks can go to your Google calendar.',
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: connectButton,
                ),
              ),
            ],
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return TgPage(
      TgPageProps(
        title: 'Settings',
        header: const PhoneSyncLabel(),
        body: ListView(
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
            StreamBuilder<GoogleStatusRow?>(
              stream: s.settings.watchGoogleStatus(),
              builder: (context, snap) => _google(s, snap.data),
            ),
            StreamBuilder<UserSettingsRow?>(
              stream: s.settings.watchSettings(),
              builder: (context, snap) => TgGroup(
                TgGroupProps(
                  title: 'Account',
                  children: [
                    TgItemRow(
                      TgItemRowProps(
                        title: 'Time zone',
                        trailing: snap.data?.timeZone ?? '',
                      ),
                    ),
                    TgItemRow(
                      TgItemRowProps(
                        title: 'Sync problems',
                        semanticsLabel: 'Sync problems',
                        onTap: () => _openProblems(context),
                      ),
                    ),
                    TgItemRow(
                      TgItemRowProps(
                        title: 'Log out',
                        semanticsLabel: 'Log out',
                        onTap: () => s.auth.logout(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openProblems(BuildContext context) => context.go(Routes.syncProblems);
}
