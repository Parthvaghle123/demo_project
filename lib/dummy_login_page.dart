import 'package:flutter/material.dart';

/// DEMO ONLY: a fake login for showing the UI flow. It checks one fixed
/// user on the phone, creates no TenBox account and gives no login token.
/// It is not shown in release builds.
class DummyLoginPage extends StatefulWidget {
  const DummyLoginPage({super.key, required this.onLoggedIn});

  static const email = 'demo@example.com';
  static const password = 'demo1234';

  final VoidCallback onLoggedIn;

  @override
  State<DummyLoginPage> createState() => _DummyLoginPageState();
}

class _DummyLoginPageState extends State<DummyLoginPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _login() {
    if (_email.text.trim().toLowerCase() == DummyLoginPage.email &&
        _password.text == DummyLoginPage.password) {
      widget.onLoggedIn();
    } else {
      setState(() => _error = 'Wrong email or password.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: colors.inversePrimary,
        title: const Text('Demo Login'),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _password,
                obscureText: true,
                onSubmitted: (_) => _login(),
                decoration: const InputDecoration(
                  labelText: 'Password',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: colors.error)),
              ],
              const SizedBox(height: 24),
              FilledButton(onPressed: _login, child: const Text('Log in')),
              const SizedBox(height: 16),
              const Text(
                'Demo user: ${DummyLoginPage.email} / ${DummyLoginPage.password}',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
