import 'package:flutter/material.dart';

import '../../data/auth/auth_client.dart';
import '../components/components.dart';
import 'login_screen.dart' show authErrorText;

/// Finishes an invite: the password, the TOTP secret and code, then the
/// recovery codes.
class InviteScreen extends StatefulWidget {
  const InviteScreen({
    super.key,
    required this.auth,
    required this.token,
    required this.onDone,
  });

  final AuthClient auth;
  final String token;
  final VoidCallback onDone;

  @override
  State<InviteScreen> createState() => _InviteScreenState();
}

class _InviteScreenState extends State<InviteScreen> {
  final _password = TextEditingController();
  final _code = TextEditingController();
  InviteSetup? _setup;
  List<String>? _codes;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = authErrorText(e.code));
    } on Object {
      if (mounted)
        setState(() => _error = 'The server cannot be reached. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<Widget> _step() {
    final codes = _codes;
    if (codes != null) {
      return [
        const Text(
          'Save these recovery codes. Each one logs you in once without the app.',
        ),
        const SizedBox(height: 12),
        for (final code in codes)
          SelectableText(
            code,
            style: const TextStyle(fontFamily: 'DroidSansMono'),
          ),
        const SizedBox(height: 12),
        TgButton(
          TgButtonProps(label: 'Saved, continue', onPressed: widget.onDone),
        ),
      ];
    }
    final setup = _setup;
    if (setup != null) {
      return [
        const Text(
          'Add this key to your authenticator app, then enter the code.',
        ),
        const SizedBox(height: 8),
        SelectableText(
          setup.secret,
          style: const TextStyle(fontFamily: 'DroidSansMono'),
        ),
        const SizedBox(height: 4),
        SelectableText(setup.otpauthUrl),
        const SizedBox(height: 12),
        TgTextField(
          TgTextFieldProps(
            label: 'Code',
            controller: _code,
            keyboardType: TextInputType.number,
          ),
        ),
        const SizedBox(height: 12),
        TgButton(
          TgButtonProps(
            label: 'Confirm',
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final codes = await widget.auth.confirmInvite(
                      widget.token,
                      _code.text.trim(),
                    );
                    setState(() => _codes = codes);
                  }),
          ),
        ),
      ];
    }
    return [
      TgTextField(
        TgTextFieldProps(
          label: 'Password',
          controller: _password,
          obscure: true,
        ),
      ),
      const SizedBox(height: 12),
      TgButton(
        TgButtonProps(
          label: 'Set password',
          onPressed: _busy
              ? null
              : () => _run(() async {
                  final setup = await widget.auth.acceptInvite(
                    widget.token,
                    _password.text,
                  );
                  setState(() => _setup = setup);
                }),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => TgPage(
    TgPageProps(
      title: 'Join Todo Grande',
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null) ...[
                  TgAlert(TgAlertProps(message: _error!, tone: TgTone.danger)),
                  const SizedBox(height: 12),
                ],
                ..._step(),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
