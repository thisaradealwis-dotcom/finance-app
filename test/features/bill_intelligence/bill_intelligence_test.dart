import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/features/bill_intelligence/bill_intelligence.dart';

void main() {
  group('BillTextParser', () {
    test('extracts item descriptions, LKR amounts and grand total', () {
      final draft = BillTextParser().parse('''
Fresh milk 450.00
Bread 220.00
Grand Total 670.00
''');

      expect(draft.items, hasLength(2));
      expect(draft.items[0].description, 'Fresh milk');
      expect(draft.items[0].amountCents, 45000);
      expect(draft.items[1].amountCents, 22000);
      expect(draft.billTotalCents, 67000);
      expect(draft.itemsTotalCents, 67000);
      expect(draft.allItemsVerified, isFalse);
      expect(draft.canConfirm, isFalse);
    });

    test('extracts quantity, unit price and line total', () {
      final draft = BillTextParser().parse('''
Rice 2 x 150.00 300.00
Grand Total 300.00
''');

      expect(draft.items, hasLength(1));
      expect(draft.items.single.quantity, 2);
      expect(draft.items.single.unitPriceCents, 15000);
      expect(draft.items.single.amountCents, 30000);
    });

    test('blocks confirmation when quantity times unit price differs from line total', () {
      final parsed = BillTextParser().parse('''
Rice 2 x 150.00 350.00
Grand Total 350.00
''');
      final checked = parsed.copyWith(items: [
        parsed.items.single.copyWith(verified: true),
      ]);

      expect(checked.totalMatches, isTrue);
      expect(checked.items.single.lineTotalConsistent, isFalse);
      expect(checked.canConfirm, isFalse);
    });

    test('allows a verified manual item without a unit price', () {
      final draft = BillOcrDraft(
        rawText: 'manual entry',
        items: [
          const BillItemDraft(
            id: 'manual-1',
            description: 'Manual item',
            amountCents: 12500,
            verified: true,
          ),
        ],
        unresolvedLines: const [],
        billTotalCents: 12500,
      );

      expect(draft.items.single.lineTotalConsistent, isTrue);
      expect(draft.canConfirm, isTrue);
    });

    test('blocks a zero-value bill total that the expense ledger cannot store', () {
      final draft = BillOcrDraft(
        rawText: 'Item and full discount',
        items: [
          const BillItemDraft(
            id: 'item-1',
            description: 'Item',
            amountCents: 10000,
            verified: true,
          ),
          const BillItemDraft(
            id: 'discount-1',
            description: 'Full discount',
            amountCents: -10000,
            isAdjustment: true,
            verified: true,
          ),
        ],
        unresolvedLines: const [],
        billTotalCents: 0,
      );

      expect(draft.totalMatches, isTrue);
      expect(draft.allItemsVerified, isTrue);
      expect(draft.canConfirm, isFalse);
    });

    test('keeps tax and discount as adjustments, not purchased products', () {
      final draft = BillTextParser().parse('''
Tea 180.00
Subtotal 180.00
Discount 10.00
VAT 0.00
Grand Total 170.00
''');

      expect(draft.items, hasLength(2));
      expect(draft.items.first.description, 'Tea');
      expect(draft.items.last.isAdjustment, isTrue);
      expect(draft.items.last.amountCents, -1000);
      expect(draft.itemsTotalCents, 17000);
      expect(draft.billTotalCents, 17000);
      expect(draft.totalMatches, isTrue);
      final verified = draft.copyWith(
        items: [
          for (final item in draft.items) item.copyWith(verified: true),
        ],
      );
      expect(verified.canConfirm, isTrue);
    });

    test('includes VAT and service charge adjustments in the bill total', () {
      final draft = BillTextParser().parse('''
Rice 1,000.00
VAT 150.00
Service Charge 50.00
Grand Total 1,200.00
''');

      expect(draft.items, hasLength(3));
      expect(draft.items[1].isAdjustment, isTrue);
      expect(draft.items[1].amountCents, 15000);
      expect(draft.items[2].isAdjustment, isTrue);
      expect(draft.items[2].amountCents, 5000);
      expect(draft.totalMatches, isTrue);
    });

    test('retains uncertain lines for manual review', () {
      final draft = BillTextParser().parse('''
STORE NAME
Eggs 650.00
Grand Total 650.00
''');

      expect(draft.unresolvedLines, ['STORE NAME']);
      expect(draft.canConfirm, isFalse);
    });

    test('supports comma-grouped amounts and currency labels', () {
      final draft = BillTextParser().parse('''
Chicken Rs. 1,250.50
Grand Total LKR 1,250.50
''');

      expect(draft.items.single.amountCents, 125050);
      expect(draft.billTotalCents, 125050);
    });

    test('confirmation requires valid, verified items and exact total', () {
      final parsed = BillTextParser().parse('''
Soap 100.00
Grand Total 100.00
''');
      final checked = parsed.copyWith(items: [
        parsed.items.single.copyWith(verified: true),
      ]);

      expect(checked.canConfirm, isTrue);
      expect(
        checked.copyWith(billTotalCents: 10100).canConfirm,
        isFalse,
      );
      expect(
        checked.copyWith(items: [
          parsed.items.single.copyWith(
            description: '',
            verified: true,
          ),
        ]).canConfirm,
        isFalse,
      );
      expect(
        checked.copyWith(items: [
          parsed.items.single.copyWith(
            verified: true,
            amountValid: false,
          ),
        ]).canConfirm,
        isFalse,
      );
      expect(
        checked.copyWith(items: [
          parsed.items.single.copyWith(
            verified: true,
            quantityValid: false,
          ),
        ]).canConfirm,
        isFalse,
      );
      expect(
        checked.copyWith(items: [
          parsed.items.single.copyWith(
            verified: true,
            unitPriceValid: false,
          ),
        ]).canConfirm,
        isFalse,
      );
    });

    test('does not mistake total-like product names or item counts for bill totals', () {
      final draft = BillTextParser().parse('''
Total care soap 120.00
Total items 1
Grand Total 120.00
''');

      expect(draft.items.single.description, 'Total care soap');
      expect(draft.billTotalCents, 12000);
      expect(draft.unresolvedLines, isEmpty);
      expect(draft.canConfirm, isFalse);
    });

    test('keeps quantity lines without a printed line total unresolved', () {
      final draft = BillTextParser().parse('''
Rice 2 x 150.00
Grand Total 300.00
''');

      expect(draft.items, isEmpty);
      expect(draft.unresolvedLines, ['Rice 2 x 150.00']);
      expect(draft.canConfirm, isFalse);
    });

    test('recognizes total payable labels', () {
      final draft = BillTextParser().parse('''
Soap 120.00
Total payable Rs. 120.00
''');

      expect(draft.billTotalCents, 12000);
      expect(draft.items.single.amountCents, 12000);
    });

    test('does not extract standalone date and time metadata as items', () {
      final draft = BillTextParser().parse('''
28/12/2026
10:45 AM
Bread 200.00
Grand Total 200.00
''');

      expect(draft.items, hasLength(1));
      expect(draft.items.single.description, 'Bread');
      expect(draft.billTotalCents, 20000);
      expect(draft.unresolvedLines, isEmpty);
    });

    test('extracts quantity columns without an x separator', () {
      final draft = BillTextParser().parse('''
Rice 2 150.00 300.00
Grand Total 300.00
''');

      expect(draft.items, hasLength(1));
      expect(draft.items.single.description, 'Rice');
      expect(draft.items.single.quantity, 2);
      expect(draft.items.single.unitPriceCents, 15000);
      expect(draft.items.single.amountCents, 30000);
    });

    test('does not treat incomplete quantity columns as one item amount', () {
      final draft = BillTextParser().parse('''
Rice 2 150.00
Grand Total 300.00
''');

      expect(draft.items, isEmpty);
      expect(draft.unresolvedLines, ['Rice 2 150.00']);
    });

    test('keeps fractional quantity lines for manual review', () {
      final draft = BillTextParser().parse('''
Milk 0.5 x 400.00 200.00
Grand Total 200.00
''');

      expect(draft.items, isEmpty);
      expect(draft.unresolvedLines, ['Milk 0.5 x 400.00 200.00']);
    });
  });
}
