import 'package:demo_project/dummy_login_page.dart';
import 'package:demo_project/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> logIn(WidgetTester tester, String password) async {
    await tester.enterText(find.byType(TextField).first, DummyLoginPage.email);
    await tester.enterText(find.byType(TextField).last, password);
    await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
    await tester.pump();
  }

  testWidgets('wrong password stays on the login page', (tester) async {
    await tester.pumpWidget(const MyApp());
    await logIn(tester, 'wrong');

    expect(find.text('Wrong email or password.'), findsOneWidget);
    expect(find.byIcon(Icons.upload_file), findsNothing);
  });

  testWidgets('demo user can log in and log out', (tester) async {
    await tester.pumpWidget(const MyApp());
    await logIn(tester, DummyLoginPage.password);
    expect(find.byIcon(Icons.upload_file), findsOneWidget);

    await tester.tap(find.byIcon(Icons.logout));
    await tester.pump();
    expect(find.text('Demo Login'), findsOneWidget);
  });
}
