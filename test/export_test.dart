import 'package:finance_app/records/models/entry.dart';
import 'package:finance_app/records/export/export.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('CSV export protects formulas after leading whitespace', () {
    final record = Entry(
      id: 'csv-1',
      isIncome: false,
      amountCents: 100,
      category: 'Food',
      date: '2026-12-27',
      note: '\t=1+1',
      updatedAt: 1,
    );
    final csv = toCsv([record]);
    expect(csv, contains('"\'\t=1+1"'));
  });

  test('CSV export retains ordinary quoted text safely', () {
    final record = Entry(
      id: 'csv-2',
      isIncome: false,
      amountCents: 100,
      category: 'Food',
      date: '2026-12-27',
      note: 'Shop "A", receipt',
      updatedAt: 1,
    );
    expect(toCsv([record]), contains('"Shop ""A"", receipt"'));
  });
}
