import 'package:finance_app/features/tax_reporting/tax_reporting_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _scrollTo(
  WidgetTester tester,
  Finder finder, {
  double delta = 300,
}) async {
  await tester.scrollUntilVisible(
    finder,
    delta,
    scrollable: find.byType(Scrollable).first,
  );
}

Finder _employmentField() => find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.labelText == 'Employment income',
    );

Future<void> _tapCalculateTax(WidgetTester tester) async {
  tester.testTextInput.hide();
  await tester.pumpAndSettle();
  final button = find.text('Calculate tax estimate');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('does not assume personal-relief eligibility by default', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: TaxReportingScreen()),
    );

    await _scrollTo(tester, find.byType(CheckboxListTile));
    final reliefToggle = tester.widget<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(reliefToggle.value, isFalse);

    await _scrollTo(tester, find.text('Employment income'));
    await tester.enterText(_employmentField(), '3,600,000');
    await _scrollTo(tester, find.text('Calculate tax estimate'));
    await _tapCalculateTax(tester);

    expect(find.text('LKR 816,000.00'), findsAtLeastNWidgets(1));
  });

  testWidgets('shows the tax year and accepts an annual income estimate', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: TaxReportingScreen()),
    );

    expect(find.text('Tax report'), findsOneWidget);
    expect(find.text('2026/2027'), findsOneWidget);

    await _scrollTo(tester, find.text('Employment income'));
    final employmentField = _employmentField();
    expect(employmentField, findsOneWidget);
    await tester.enterText(employmentField, '3,600,000');
    final reliefToggle = find.byType(CheckboxListTile);
    await _scrollTo(tester, reliefToggle);
    await tester.tap(reliefToggle);
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.text('Calculate tax estimate'));
    await tester.tap(find.text('Calculate tax estimate'));
    await tester.pumpAndSettle();

    expect(find.text('Estimated tax summary'), findsOneWidget);
    expect(find.text('LKR 222,000.00'), findsAtLeastNWidgets(1));
  });

  testWidgets('rejects malformed currency input and clears previous result', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: TaxReportingScreen()),
    );

    await _scrollTo(tester, find.text('Employment income'));
    final employmentField = _employmentField();
    await tester.enterText(employmentField, '3,600,000');

    await _scrollTo(tester, find.text('Calculate tax estimate'));
    await tester.tap(find.text('Calculate tax estimate'));
    await tester.pumpAndSettle();
    expect(find.text('Estimated tax summary'), findsOneWidget);

    await _scrollTo(tester, find.text('Employment income'), delta: -300);
    await tester.enterText(employmentField, '3,60,000');

    await _scrollTo(tester, find.text('Calculate tax estimate'));
    await tester.tap(find.text('Calculate tax estimate'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Enter valid LKR amounts'), findsOneWidget);
    expect(find.text('Estimated tax summary'), findsNothing);
  });

  testWidgets('explains how assessable investment income and withholding credits are entered', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: TaxReportingScreen()));
    await _scrollTo(tester, find.text('Investment income'));
    expect(find.textContaining('Enter gross assessable investment income only'), findsOneWidget);
    await _scrollTo(tester, find.text('APIT / non-final AIT or WHT tax credits'));
    expect(find.textContaining('Do not include final withholding tax'), findsOneWidget);
  });
  testWidgets('calculates qualifying foreign service income at the IRD special rate', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: TaxReportingScreen()));

    await _scrollTo(tester, find.text('Qualifying foreign-service income (gross profit)'));
    await tester.enterText(
      find.byWidgetPredicate((widget) =>
          widget is TextField &&
          widget.decoration?.labelText == 'Qualifying foreign-service income (gross profit)'),
      '2,000,000',
    );
    await _scrollTo(tester, find.text('Taxable foreign-service income after reliefs'));
    await tester.enterText(
      find.byWidgetPredicate((widget) =>
          widget is TextField &&
          widget.decoration?.labelText == 'Taxable foreign-service income after reliefs'),
      '2,000,000',
    );
    await _scrollTo(tester, find.text('Calculate tax estimate'));
    await tester.tap(find.text('Calculate tax estimate'));
    await tester.pumpAndSettle();

    expect(find.text('LKR 210,000.00'), findsAtLeastNWidgets(1));
    expect(find.textContaining('6% / 15%'), findsOneWidget);
  });

  testWidgets('requires foreign-income taxable allocation instead of silently using progressive rates', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: TaxReportingScreen()));

    await _scrollTo(tester, find.text('Qualifying foreign-source income (gross)'));
    await tester.enterText(
      find.byWidgetPredicate((widget) =>
          widget is TextField &&
          widget.decoration?.labelText == 'Qualifying foreign-source income (gross)'),
      '1,500,000',
    );
    await _scrollTo(tester, find.text('Calculate tax estimate'));
    await tester.tap(find.text('Calculate tax estimate'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Confirm the taxable foreign-service and foreign-source amounts after reliefs'), findsOneWidget);
    expect(find.text('Estimated tax summary'), findsNothing);
  });

}
