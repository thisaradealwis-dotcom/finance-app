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
      rawText: 'Rice 200.00\nMilk 100.00\nDiscount 10.00\nGrand Total 290.00',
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
        BillItemDraft(
          id: 'ocr-3',
          description: 'Discount',
          category: 'Other',
          amountCents: -1000,
          isAdjustment: true,
          verified: true,
        ),
      ],
      unresolvedLines: [],
      billTotalCents: 29000,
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
    expect(savedEntry, isNull);
    expect(savedItems, isNull);
    await tester.tap(find.text('Save verified expense'));
    await tester.pumpAndSettle();

    expect(savedEntry, isNotNull);
    expect(savedEntry!.isIncome, isFalse);
    expect(savedEntry!.amountCents, 29000);
    expect(savedEntry!.billFile, 'receipt.jpg');
    expect(savedItems, hasLength(3));
    expect(savedItems!.fold<int>(0, (sum, item) => sum + item.amountCents),
        savedEntry!.amountCents);
    expect(savedItems!.map((item) => item.description), ['Rice', 'Milk', 'Discount']);
    expect(savedItems!.last.amountCents, -1000);
    expect(savedItems!.last.isAdjustment, isTrue);
    expect(savedItems!.every((item) => item.entryId == savedEntry!.id), isTrue);
  });
}
