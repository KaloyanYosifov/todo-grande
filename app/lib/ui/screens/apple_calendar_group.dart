import 'package:flutter/material.dart';

import '../../app/app_scope.dart';
import '../../data/api/google_api.dart' show ApiException;
import '../../data/db/app_database.dart';
import '../../domain/quick_add.dart' show hhmm;
import '../components/components.dart';
import '../widgets/sheet_dialog.dart';
import '../widgets/watch.dart';

String _errorText(Object error) => switch (error) {
  ApiException(code: 'invalid_apple_id') =>
    'Enter the email of your Apple Account.',
  ApiException(code: 'not_app_password') =>
    'This is not an app-specific password. It has 16 letters, for example '
        'abcd-efgh-ijkl-mnop.',
  ApiException(code: 'apple_login_refused') =>
    'Apple refused the login. Check the email and the app-specific password.',
  ApiException(code: 'apple_error') =>
    'iCloud did not answer correctly. Try again later.',
  ApiException(code: 'rate_limited') =>
    'Too many tries. Wait a minute and try again.',
  _ => 'The server cannot be reached. Try again.',
};

/// The Apple Calendar connection and its calendars, in the settings.
class AppleCalendarGroup extends StatefulWidget {
  const AppleCalendarGroup({super.key});

  @override
  State<AppleCalendarGroup> createState() => _AppleCalendarGroupState();
}

class _AppleCalendarGroupState extends State<AppleCalendarGroup> {
  final _appleId = TextEditingController();
  final _password = TextEditingController();
  bool _formOpen = false;
  bool _busy = false;

  /// The api accepted the login, and the new status is not synced yet.
  bool _accepted = false;
  String? _error;

  @override
  void dispose() {
    _appleId.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<bool> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      return true;
    } on Object catch (e) {
      if (mounted) setState(() => _error = _errorText(e));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect(AppServices s) async {
    final ok = await _run(
      () => s.apple.connect(
        appleId: _appleId.text.trim(),
        password: _password.text,
      ),
    );
    if (!ok || !mounted) return;
    _password.clear();
    setState(() {
      _formOpen = false;
      _accepted = true;
    });
  }

  Future<void> _disconnect(AppServices s) async {
    if (!await confirm(
      context,
      'Disconnect Apple Calendar?',
      text:
          'The events stay in iCloud. To end the access, delete the '
          'app-specific password in your Apple Account.',
      action: 'Disconnect',
      icon: Icons.link_off,
    )) {
      return;
    }
    if (await _run(s.apple.disconnect) && mounted) {
      setState(() => _accepted = false);
    }
  }

  Widget _pad(Widget child) =>
      Padding(padding: const EdgeInsets.all(14), child: child);

  Widget _alert(String message, TgTone tone) =>
      _pad(TgAlert(TgAlertProps(message: message, tone: tone)));

  Widget _buttons(List<Widget> children) =>
      _pad(Wrap(spacing: 8, runSpacing: 8, children: children));

  List<Widget> _form(AppServices s, {required bool canCancel}) => [
    _pad(
      const Text(
        'Apple needs an app-specific password. Open account.apple.com, select '
        'Sign-In and Security, then App-Specific Passwords, and make one for '
        'Todo Grande. Do not use your normal password. Apple does not limit '
        'this password to one calendar. Todo Grande changes only the calendar '
        'that it makes.',
      ),
    ),
    _pad(
      TgTextField(
        TgTextFieldProps(
          label: 'Apple Account email',
          controller: _appleId,
          keyboardType: TextInputType.emailAddress,
        ),
      ),
    ),
    _pad(
      TgTextField(
        TgTextFieldProps(
          label: 'App-specific password',
          controller: _password,
          obscure: true,
          onSubmitted: (_) => _busy ? null : _connect(s),
        ),
      ),
    ),
    _buttons([
      TgButton(
        TgButtonProps(
          label: _busy ? 'Connecting' : 'Connect',
          semanticsLabel: 'Log in to Apple Calendar',
          onPressed: _busy ? null : () => _connect(s),
        ),
      ),
      if (canCancel)
        TgButton(
          TgButtonProps(
            label: 'Cancel',
            semanticsLabel: 'Cancel Apple Calendar',
            variant: TgButtonVariant.text,
            onPressed: () => setState(() {
              _formOpen = false;
              _error = null;
              _password.clear();
            }),
          ),
        ),
    ]),
  ];

  List<Widget> _connected(AppServices s, AppleStatusRow status) {
    final last = DateTime.tryParse(status.lastSyncedAt ?? '')?.toLocal();
    return [
      TgFormRow(
        TgFormRowProps(
          label: 'Account',
          child: Text(
            last == null ? 'Connected' : 'Connected · synced ${hhmm(last)}',
          ),
        ),
      ),
      const TgFormRow(
        TgFormRowProps(
          label: 'Tasks go to',
          child: Text('Todo Grande (made by the app)'),
        ),
      ),
      if (status.error != null) _alert(status.error!, TgTone.warning),
      Watch<List<CalendarRow>>(
        stream: () => s.calendar.watchCalendars(),
        builder: (context, snap) => Column(
          children: [
            for (final c in snap.data ?? const <CalendarRow>[])
              if (c.provider == 'apple' && !c.isAppCalendar)
                TgSwitch(
                  TgSwitchProps(
                    value: c.shown,
                    label: 'Show ${c.name} from Apple',
                    text: c.name,
                    onChanged: (v) => s.calendar.setShown(c.id, v),
                  ),
                ),
          ],
        ),
      ),
      _buttons([
        TgButton(
          TgButtonProps(
            label: 'Sync now',
            semanticsLabel: 'Sync Apple Calendar now',
            variant: TgButtonVariant.secondary,
            onPressed: _busy ? null : () => _run(s.apple.syncNow),
          ),
        ),
        TgButton(
          TgButtonProps(
            label: 'Disconnect',
            semanticsLabel: 'Disconnect Apple Calendar',
            variant: TgButtonVariant.text,
            onPressed: _busy ? null : () => _disconnect(s),
          ),
        ),
      ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Watch<AppleStatusRow?>(
      stream: () => s.settings.watchAppleStatus(),
      builder: (context, snap) {
        final status = snap.data;
        if (status?.status == 'ok') _accepted = false;
        final needsLogin =
            status?.status == 'revoked' || status?.status == 'error';
        return TgGroup(
          TgGroupProps(
            title: 'Apple Calendar',
            children: [
              if (_error != null) _alert(_error!, TgTone.danger),
              if (status?.status == 'ok')
                ..._connected(s, status!)
              else if (_accepted)
                _alert(
                  'Apple Calendar connected. The calendars show in a moment.',
                  TgTone.success,
                )
              else ...[
                if (needsLogin)
                  _alert(
                    status?.error ?? 'Connect Apple Calendar again.',
                    TgTone.danger,
                  )
                else
                  const TgFormRow(
                    TgFormRowProps(
                      label: 'Account',
                      child: Text('Not connected'),
                    ),
                  ),
                if (needsLogin || _formOpen)
                  ..._form(s, canCancel: !needsLogin)
                else
                  _buttons([
                    TgButton(
                      TgButtonProps(
                        label: 'Connect Apple Calendar',
                        semanticsLabel: 'Connect Apple Calendar',
                        onPressed: () => setState(() => _formOpen = true),
                      ),
                    ),
                  ]),
              ],
            ],
          ),
        );
      },
    );
  }
}
