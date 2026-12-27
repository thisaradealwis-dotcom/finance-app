import 'package:finance_app/screens/workspace_center_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('workspace screen shows local personal state and locked family state', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: WorkspaceCenterScreen()));
    expect(find.text('Workspace & sharing'), findsOneWidget);
    expect(find.text('Personal workspace'), findsOneWidget);
    expect(find.text('Family workspace'), findsOneWidget);
    expect(find.text('Private personal workspace'), findsOneWidget);
    expect(find.text('Google Drive backup'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('IMPLEMENTED').first,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('IMPLEMENTED'), findsNWidgets(2));
    await tester.scrollUntilVisible(
      find.text('IN PROGRESS'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('IN PROGRESS'), findsOneWidget);
  });

  testWidgets('members tab shows roles and keeps invitations disabled', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: WorkspaceCenterScreen()));
    await tester.tap(find.text('Members'));
    await tester.pumpAndSettle();
    expect(find.text('OWNER'), findsWidgets);
    expect(find.text('ADMIN'), findsOneWidget);
    expect(find.text('MEMBER'), findsOneWidget);
    expect(find.text('READ_ONLY'), findsOneWidget);
    expect(find.text('Family invitations'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Invitation flow locked'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Invitation flow locked'));
    await tester.pumpAndSettle();
    expect(find.text(
      'The local personal-workspace schema is in place. Family access is locked because repository isolation, device key exchange and encrypted synchronisation are not complete. No data will be shared or uploaded.',
    ), findsOneWidget);
  });

  testWidgets('device tab reports that key protection is not implemented', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: WorkspaceCenterScreen()));
    await tester.tap(find.text('Devices'));
    await tester.pumpAndSettle();
    expect(find.text('This phone'), findsOneWidget);
    expect(find.text('Add another device'), findsOneWidget);
    expect(find.text('Device key protection'), findsOneWidget);
    expect(find.text('NOT IMPLEMENTED'), findsOneWidget);
  });
}
