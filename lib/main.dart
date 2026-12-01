import 'package:flutter/material.dart';

import 'dummy_login_page.dart';
import 'r2_demo_page.dart';
import 'upload_service.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key, this.uploadService});

  final FileUploader? uploadService;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'R2 Upload Demo',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: _DemoSession(uploadService: uploadService),
    );
  }
}

/// Switches between the dummy login and the R2 demo upload page.
class _DemoSession extends StatefulWidget {
  const _DemoSession({this.uploadService});

  final FileUploader? uploadService;

  @override
  State<_DemoSession> createState() => _DemoSessionState();
}

class _DemoSessionState extends State<_DemoSession> {
  bool _loggedIn = false;

  @override
  Widget build(BuildContext context) {
    if (!_loggedIn) {
      return DummyLoginPage(onLoggedIn: () => setState(() => _loggedIn = true));
    }
    return R2DemoPage(
      uploadService: widget.uploadService,
      onLogout: () {
        ScaffoldMessenger.of(context).clearSnackBars();
        setState(() => _loggedIn = false);
      },
    );
  }
}
