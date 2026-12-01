import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:demo_project/main.dart';

void main() {
  testWidgets('Upload page shows an upload button', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());

    expect(find.text('Upload'), findsWidgets);
    expect(find.byIcon(Icons.upload_file), findsOneWidget);
  });
}
