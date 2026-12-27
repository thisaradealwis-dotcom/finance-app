import 'package:finance_app/screens/workspace_center_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';

void main() {
  testWidgets('workspace centre explains local-first and prototype status', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: WorkspaceCenterScreen()));

    expect(find.text('Workspace & sharing'), findsOneWidget);
    expect(find.text('Personal workspace'), findsOneWidget);
    expect(find.text('Family workspace'), findsOneWidget);
    expect(find.text('This phone is the primary data store'), findsOneWidget);
    expect(find.text('Google Drive backup'), findsOneWidget);
    expect(find.text('Prototype only. Existing personal finance functions continue to use the current local database. Family sharing, cloud sync and automatic Google Drive backup are not available yet.'), findsOneWidget);
  });

  testWidgets('members tab shows invitation preview without sending an invite', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: WorkspaceCenterScreen()));
    await tester.tap(find.text('Members'));
    await tester.pumpAndSettle();

    expect(find.text('OWNER'), findsWidgets);
    expect(find.text('ADMIN'), findsOneWidget);
    expect(find.text('MEMBER'), findsOneWidget);
    expect(find.text('READ_ONLY'), findsOneWidget);
    expect(find.text('Invite a family member'), findsOneWidget);
    await tester.tap(find.text('Preview invitation'));
    await tester.pumpAndSettle();
    expect(find.text('This is a UI preview only. The secure workspace, invitation, Google Drive and synchronisation services are not connected yet. No data will be shared or uploaded from this screen.'), findsOneWidget);
  });

  testWidgets('device tab explains device linking is not active', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: WorkspaceCenterScreen()));
    await tester.tap(find.text('Devices'));
    await tester.pumpAndSettle();

    expect(find.text('This phone'), findsOneWidget);
    expect(find.text('Add another device'), findsOneWidget);
    expect(find.text('DESIGN REQUIRED'), findsOneWidget);
  });
}
