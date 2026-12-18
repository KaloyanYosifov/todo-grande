import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../data/auth/auth_client.dart';
import '../components/components.dart';

/// One button that opens the login page of the auth service.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.auth, required this.onLoggedIn});

  final AuthClient auth;
  final VoidCallback onLoggedIn;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _login() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.auth.login();
      if (widget.auth.status.value == AuthStatus.loggedIn) widget.onLoggedIn();
    } on http.ClientException {
      _showError();
    } on AuthException {
      _showError();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError() {
    if (mounted) {
      setState(() => _error = 'Cannot reach the login server. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) => TgPage(
    TgPageProps(
      title: '',
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: TgPanel(
              TgPanelProps(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 36, 28, 28),
                  child: ValueListenableBuilder(
                    valueListenable: widget.auth.status,
                    builder: (context, status, _) => _body(status),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _body(AuthStatus status) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const TgBrand(
        TgBrandProps(
          title: 'Todo Grande',
          subtitle: 'Tasks, notes and a calendar for two',
          large: true,
        ),
      ),
      const SizedBox(height: 28),
      if (status == AuthStatus.failed) ...[
        const TgAlert(
          TgAlertProps(
            message: 'Your login ended. Log in again.',
            tone: TgTone.warning,
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (_error != null) ...[
        TgAlert(TgAlertProps(message: _error!, tone: TgTone.danger)),
        const SizedBox(height: 12),
      ],
      TgButton(
        TgButtonProps(label: 'Log in', onPressed: _busy ? null : _login),
      ),
    ],
  );
}
