import 'package:finance_app/entry.dart';
import 'package:finance_app/features/tax_reporting/tax_from_records.dart';
import 'package:flutter_test/flutter_test.dart';

Entry income(String id, String date, String category, int cents,
        {int tax = 0, bool deleted = false, bool isIncome = true}) =>
    Entry(
        id: id,
        isIncome: isIncome,
        amountCents: cents,
        category: category,
        date: date,
        taxCents: tax,
        deleted: deleted,
        updatedAt: 1);

void main() {
  test('counts only income from 1 April to 31 March', () {
    final records = TaxRecords.of([
      income('a', '2025-03-31', 'Salary', 100),
      income('b', '2025-04-01', 'Salary', 200, tax: 20),
      income('c', '2026-03-31', 'Salary', 300, tax: 30),
      income('d', '2026-04-01', 'Salary', 400),
      income('e', '2025-06-01', 'Salary', 500, deleted: true),
      income('f', '2025-06-01', 'Food', 600, isIncome: false),
    ], 2025);
    expect(records.totals.single.cents, 550);
    expect(records.totals.single.taxCents, 50);
    expect(records.totals.single.count, 2);
    expect(records.months, 2);
  });

  test('keeps refunds and other income out unless chosen', () {
    expect(taxableByDefault.contains('Refund or cashback'), isFalse);
    expect(taxableByDefault.contains('Other income'), isFalse);
    expect(taxFieldOf('Bonus or commission'), 'employment');
    expect(taxFieldOf('Interest'), 'investment');
    expect(taxFieldOf('Dividends'), 'investment');
    expect(taxableByDefault.contains('Dividends'), isFalse);
  });
}
