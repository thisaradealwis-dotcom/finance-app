import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/features/bill_intelligence/bill_intelligence.dart';
import 'package:finance_app/features/bill_intelligence/bill_intelligence_screen.dart';

FilledButton confirmationButton(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byType(FilledButton).last);

Future<void> revealConfirmation(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text('Confirm verified items'),
    250,
    scrollable: find.byType(Scrollable).first,
  );
}

void main() {
  testWidgets('shows a parsed negative discount amount for review', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: BillIntelligenceScreen(
        ocrText: 'Tea 180.00\nSubtotal 180.00\nDiscount 10.00\nGrand Total 170.00',
        onConfirm: (_) async => false,
      ),
    ));

    final amountField = tester.widget<TextFormField>(
      find.ancestor(
        of: find.text('Adjustment amount (LKR)'),
        matching: find.byType(TextFormField),
      ).first,
    );
    expect(amountField.initialValue, '-10.00');
  });

  testWidgets('requires review and total match before confirmation', (tester) async {
    BillOcrDraft? confirmed;
    await tester.pumpWidget(MaterialApp(
      home: BillIntelligenceScreen(
        ocrText: 'Bread 300.00\nGrand Total 300.00',
        onConfirm: (draft) async { confirmed = draft; return true; },
      ),
    ));

    await revealConfirmation(tester);
    expect(confirmationButton(tester).onPressed, isNull);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('bill-item-verify-ocr-1')),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('bill-item-verify-ocr-1')));
    await tester.pump();

    await revealConfirmation(tester);
    expect(confirmationButton(tester).onPressed, isNotNull);
    await tester.tap(find.text('Confirm verified items'));
    await tester.pump();

    expect(confirmed, isNotNull);
    expect(confirmed!.canConfirm, isTrue);
    expect(confirmed!.itemsTotalCents, 30000);
  });

  testWidgets('quantity and unit-price mismatch is shown and blocks confirmation', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: BillIntelligenceScreen(
        ocrText: 'Rice 2 x 150.00 350.00\nGrand Total 350.00',
        onConfirm: (_) async => false,
      ),
    ));

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('bill-item-verify-ocr-1')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.text('Quantity × unit price must equal the line total.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('bill-item-verify-ocr-1')));
    await tester.pump();
    await revealConfirmation(tester);
    expect(confirmationButton(tester).onPressed, isNull);
  });

  testWidgets('unresolved OCR text must be reviewed before confirmation', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: BillIntelligenceScreen(
        ocrText: 'SHOP NAME\nSoap 100.00\nGrand Total 100.00',
        onConfirm: (_) async => false,
      ),
    ));

    await tester.scrollUntilVisible(
      find.text('SHOP NAME'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('SHOP NAME'), findsOneWidget);
    await revealConfirmation(tester);
    expect(confirmationButton(tester).onPressed, isNull);

    await tester.scrollUntilVisible(
      find.byTooltip('Mark as non-item text'),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Mark as non-item text'));
    await tester.pump();

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('bill-item-verify-ocr-2')),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('bill-item-verify-ocr-2')));
    await tester.pump();
    await revealConfirmation(tester);
    expect(confirmationButton(tester).onPressed, isNotNull);
  });

  testWidgets('mismatched bill total prevents confirmation', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: BillIntelligenceScreen(
        ocrText: 'Soap 100.00\nGrand Total 110.00',
        onConfirm: (_) async => false,
      ),
    ));

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('bill-item-verify-ocr-1')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('bill-item-verify-ocr-1')));
    await tester.pump();

    await tester.scrollUntilVisible(
      find.textContaining('does not match the bill total'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('does not match the bill total'), findsOneWidget);
    await revealConfirmation(tester);
    expect(confirmationButton(tester).onPressed, isNull);
  });
}
