import 'package:finance_app/bill_item.dart';
import 'package:finance_app/entry.dart';
import 'package:finance_app/features/bill_intelligence/bill_capture_screen.dart';
import 'package:finance_app/features/bill_intelligence/bill_expense_save_screen.dart';
import 'package:finance_app/features/bill_intelligence/bill_intelligence.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('saves verified bill as one expense with item rows', (tester) async {
    final draft = BillOcrDraft(
      rawText: 'Rice 200.00\nMilk 100.00\nGrand Total 300.00',
      items: const [
        BillItemDraft(
          id: 'ocr-1',
          description: 'Rice',
          category: 'Food',
          quantity: 2,
          unitPriceCents: 10000,
          amountCents: 20000,
          verified: true,
        ),
        BillItemDraft(
          id: 'ocr-2',
          description: 'Milk',
          category: 'Food',
          quantity: 1,
          unitPriceCents: 10000,
          amountCents: 10000,
          verified: true,
        ),
      ],
      unresolvedLines: [],
      billTotalCents: 30000,
    );
    Entry? savedEntry;
    List<BillItemRecord>? savedItems;

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => BillExpenseSaveScreen(
                      result: BillIntelligenceResult(
                        draft: draft,
                        billFileName: 'receipt.jpg',
                      ),
                      saveBillExpense: (entry, items) async {
                        savedEntry = entry;
                        savedItems = items;
                      },
                    ),
                  ),
                );
              },
              child: const Text('Open save form'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Open save form'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Save verified expense'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Save verified expense'));
    await tester.pumpAndSettle();

    expect(savedEntry, isNotNull);
    expect(savedEntry!.isIncome, isFalse);
    expect(savedEntry!.amountCents, 30000);
    expect(savedEntry!.billFile, 'receipt.jpg');
    expect(savedItems, hasLength(2));
    expect(savedItems!.fold<int>(0, (sum, item) => sum + item.amountCents),
        savedEntry!.amountCents);
    expect(savedItems!.map((item) => item.description), ['Rice', 'Milk']);
    expect(savedItems!.every((item) => item.entryId == savedEntry!.id), isTrue);
  });
}
