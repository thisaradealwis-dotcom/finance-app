import 'package:finance_app/screens/workspace_center_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> scrollToBottom(WidgetTester tester) async {
  final list = find.byType(ListView).first;
  for (var i = 0; i < 8; i++) {
    await tester.drag(list, const Offset(0, -500));
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('workspace screen shows local personal state and locked family state', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: WorkspaceCenterScreen()));
    expect(find.text('Workspace & sharing'), findsOneWidget);
    expect(find.text('Personal workspace'), findsOneWidget);
    expect(find.text('Family workspace'), findsOneWidget);
    expect(find.text('Private personal workspace'), findsOneWidget);
    expect(find.text('Google Drive backup'), findsOneWidget);
    await scrollToBottom(tester);
    expect(find.text('IMPLEMENTED'), findsNWidgets(3));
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
    await tester.drag(find.byType(ListView).first, const Offset(0, -450));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Invitation flow locked'));
    await tester.pumpAndSettle();
    expect(find.text(
      'The local Store now scopes records, account permissions and bill-photo encryption to the personal workspace. Family access remains locked until all export/restore paths, device key exchange, revocation and encrypted synchronisation are validated. No data will be shared or uploaded.',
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
