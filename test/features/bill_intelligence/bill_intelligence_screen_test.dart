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
  testWidgets('requires review and total match before confirmation', (tester) async {
    BillOcrDraft? confirmed;
    await tester.pumpWidget(MaterialApp(
      home: BillIntelligenceScreen(
        ocrText: 'Bread 100.00\nMilk 200.00\nGrand Total 300.00',
        onConfirm: (draft) => confirmed = draft,
      ),
    ));

    await revealConfirmation(tester);
    expect(confirmationButton(tester).onPressed, isNull);

    await tester.scrollUntilVisible(
      find.byType(CheckboxListTile).at(0),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(CheckboxListTile).at(0));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byType(CheckboxListTile).at(1),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(CheckboxListTile).at(1));
    await tester.pump();

    await revealConfirmation(tester);
    expect(confirmationButton(tester).onPressed, isNotNull);
    await tester.tap(find.text('Confirm verified items'));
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

    await tester.scrollUntilVisible(
      find.text('SHOP NAME'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('SHOP NAME'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Confirm verified items'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(confirmationButton(tester).onPressed, isNull);

    await tester.scrollUntilVisible(
      find.byTooltip('Mark as non-item text'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Mark as non-item text'));
    await tester.pump();

    await tester.scrollUntilVisible(
      find.byType(CheckboxListTile).first,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Confirm verified items'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(confirmationButton(tester).onPressed, isNotNull);
  });

  testWidgets('mismatched bill total prevents confirmation', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: BillIntelligenceScreen(
        ocrText: 'Soap 100.00\nGrand Total 110.00',
        onConfirm: (_) {},
      ),
    ));

    await tester.scrollUntilVisible(
      find.byType(CheckboxListTile).first,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pump();

    await tester.scrollUntilVisible(
      find.textContaining('does not match the bill total'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('does not match the bill total'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Confirm verified items'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(confirmationButton(tester).onPressed, isNull);
  });
}
