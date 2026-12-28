import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/features/bill_intelligence/bill_intelligence.dart';
import 'package:finance_app/features/bill_intelligence/bill_intelligence_screen.dart';

void main() {
  testWidgets('requires review and total match before confirmation', (tester) async {
    BillOcrDraft? confirmed;
    await tester.pumpWidget(MaterialApp(
      home: BillIntelligenceScreen(
        ocrText: 'Bread 100.00\nMilk 200.00\nGrand Total 300.00',
        onConfirm: (draft) => confirmed = draft,
      ),
    ));

    final confirm = find.text('Confirm verified items');
    expect(tester.widget<FilledButton>(find.ancestor(
      of: confirm,
      matching: find.byType(FilledButton),
    )).onPressed, isNull);

    final checks = find.byType(CheckboxListTile);
    await tester.ensureVisible(checks.at(0));
    await tester.tap(checks.at(0));
    await tester.pump();
    await tester.ensureVisible(find.byType(CheckboxListTile).at(1));
    await tester.tap(find.byType(CheckboxListTile).at(1));
    await tester.pump();

    final button = tester.widget<FilledButton>(find.ancestor(
      of: confirm,
      matching: find.byType(FilledButton),
    ));
    expect(button.onPressed, isNotNull);

    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pump();

    expect(confirmed, isNotNull);
    expect(confirmed!.canConfirm, isTrue);
    expect(confirmed!.itemsTotalCents, 30000);
  });

  testWidgets('unresolved OCR text must be reviewed before confirmation', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: BillIntelligenceScreen(
        ocrText: 'SHOP NAME\nSoap 100.00\nGrand Total 100.00',
        onConfirm: (_) {},
      ),
    ));

    expect(find.text('SHOP NAME'), findsOneWidget);
    final confirm = find.text('Confirm verified items');
    var button = tester.widget<FilledButton>(find.ancestor(
      of: confirm,
      matching: find.byType(FilledButton),
    ));
    expect(button.onPressed, isNull);

    await tester.tap(find.byTooltip('Mark as non-item text'));
    await tester.pump();
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pump();

    button = tester.widget<FilledButton>(find.ancestor(
      of: confirm,
      matching: find.byType(FilledButton),
    ));
    expect(button.onPressed, isNotNull);
  });

  testWidgets('mismatched bill total prevents confirmation', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: BillIntelligenceScreen(
        ocrText: 'Soap 100.00\nGrand Total 110.00',
        onConfirm: (_) {},
      ),
    ));

    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pump();

    expect(find.textContaining('does not match the bill total'), findsOneWidget);
    final confirm = find.text('Confirm verified items');
    final button = tester.widget<FilledButton>(find.ancestor(
      of: confirm,
      matching: find.byType(FilledButton),
    ));
    expect(button.onPressed, isNull);
  });
}
