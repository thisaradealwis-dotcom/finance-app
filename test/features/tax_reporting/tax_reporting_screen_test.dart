import 'package:finance_app/features/tax_reporting/tax_reporting_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows the tax year and accepts an annual income estimate', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: TaxReportingScreen()),
    );

    expect(find.text('Tax report'), findsOneWidget);
    expect(find.text('2026/2027'), findsOneWidget);
    expect(find.text('Calculate tax estimate'), findsOneWidget);

    final employmentField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Employment income',
    );
    await tester.ensureVisible(employmentField);
    await tester.enterText(employmentField, '3,600,000');
    await tester.ensureVisible(find.text('Calculate tax estimate'));
    await tester.tap(find.text('Calculate tax estimate'));
    await tester.pumpAndSettle();

    expect(find.text('Estimated tax summary'), findsOneWidget);
    expect(find.text('LKR 222,000.00'), findsOneWidget);
  });

  testWidgets('rejects malformed currency input and clears previous result', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: TaxReportingScreen()),
    );

    final employmentField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Employment income',
    );
    await tester.ensureVisible(employmentField);
    await tester.enterText(employmentField, '3,600,000');
    await tester.ensureVisible(find.text('Calculate tax estimate'));
    await tester.tap(find.text('Calculate tax estimate'));
    await tester.pumpAndSettle();
    expect(find.text('Estimated tax summary'), findsOneWidget);

    await tester.ensureVisible(employmentField);
    await tester.enterText(employmentField, '3,60,000');
    await tester.ensureVisible(find.text('Calculate tax estimate'));
    await tester.tap(find.text('Calculate tax estimate'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Enter valid LKR amounts'), findsOneWidget);
    expect(find.text('Estimated tax summary'), findsNothing);
  });
}
