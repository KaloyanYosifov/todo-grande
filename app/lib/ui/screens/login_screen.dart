import 'package:flutter/material.dart';

import '../../data/auth/auth_client.dart';
import '../components/components.dart';

/// The text for an auth error code.
String authErrorText(String code) => switch (code) {
  'invalid_credentials' => 'Wrong email or password.',
  'locked' => 'Too many tries. Wait 15 minutes.',
  'rate_limited' => 'Too many tries. Wait a minute.',
  'invalid_code' => 'Wrong code.',
  'mfa_invalid' => 'The login took too long. Start again.',
  'setup_incomplete' => 'Finish the invite first.',
  'password_too_short' => 'The password is too short.',
  'invite_used' => 'This invite was already used.',
  'invite_expired' => 'This invite expired. Ask for a new one.',
  'invite_invalid' => 'This invite is not valid.',
  _ => 'Something went wrong. Try again.',
};

/// Email and password, then a TOTP code when the account has one.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.auth, required this.onLoggedIn});

  final AuthClient auth;
  final VoidCallback onLoggedIn;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _totp = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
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

  Future<void> _login() async {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }
    await _run(_loginStep);
  }

  Future<void> _loginStep() async {
    final step = await widget.auth.login(_email.text.trim(), _password.text);
    if (step == LoginStep.totp) {
      setState(() => _totp = true);
    } else {
      widget.onLoggedIn();
    }
  }

  Future<void> _verify() => _run(() async {
    await widget.auth.loginTotp(_code.text.trim());
    widget.onLoggedIn();
  });

  @override
  Widget build(BuildContext context) {
    final fields = _totp
        ? [
            TgTextField(
              TgTextFieldProps(
                label: 'Code',
                controller: _code,
                keyboardType: TextInputType.number,
                autofocus: true,
                onSubmitted: (_) => _verify(),
              ),
            ),
            const SizedBox(height: 12),
            TgButton(
              TgButtonProps(label: 'Verify', onPressed: _busy ? null : _verify),
            ),
          ]
        : [
            TgTextField(
              TgTextFieldProps(
                label: 'Email',
                controller: _email,
                keyboardType: TextInputType.emailAddress,
              ),
            ),
            const SizedBox(height: 12),
            TgTextField(
              TgTextFieldProps(
                label: 'Password',
                controller: _password,
                obscure: true,
                onSubmitted: (_) => _login(),
              ),
            ),
            const SizedBox(height: 12),
            TgButton(
              TgButtonProps(label: 'Log in', onPressed: _busy ? null : _login),
            ),
          ];
    return TgPage(
      TgPageProps(
        title: 'Todo Grande',
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error != null) ...[
                    TgAlert(
                      TgAlertProps(message: _error!, tone: TgTone.danger),
                    ),
                    const SizedBox(height: 12),
                  ],
                  ...fields,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
