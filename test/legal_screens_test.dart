import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/core/screens/legal_screens.dart';

void main() {
  testWidgets('privacy policy is reachable and clearly marked as draft', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PrivacyPolicyScreen()));
    expect(find.text('Privacy policy'), findsOneWidget);
    expect(find.textContaining('DRAFT — Not ready for public release.'), findsOneWidget);

    // ListView builds distant sections lazily; scroll them into view before
    // asserting that the policy exposes the required content.
    final scrollable = find.byType(Scrollable).first;
    final storageHeading = find.text('Where information is stored and sent');
    await tester.scrollUntilVisible(storageHeading, 300, scrollable: scrollable);
    expect(storageHeading, findsOneWidget);

    final permissionsHeading = find.text('Permissions');
    await tester.scrollUntilVisible(permissionsHeading, 300, scrollable: scrollable);
    expect(permissionsHeading, findsOneWidget);
  });

  testWidgets('terms explain the app is not a financial adviser', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: TermsScreen()));
    expect(find.text('Terms and conditions'), findsOneWidget);
    expect(find.textContaining('not a bank, payment service provider'), findsOneWidget);
    expect(find.text('No financial, tax or professional advice'), findsOneWidget);
  });
}
