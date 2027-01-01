import 'package:finance_app/bills/services/bills.dart';
import 'package:finance_app/records/models/entry.dart';
import 'package:flutter_test/flutter_test.dart';

Entry expense(String id, String date, int cents,
        {String bill = '', String category = 'Food'}) =>
    Entry(
        id: id,
        isIncome: false,
        amountCents: cents,
        category: category,
        date: date,
        billFile: bill,
        updatedAt: 1);

void main() {
  test('offers payments of the same amount near the date, nearest first', () {
    final found = billCandidates([
      expense('far', '2026-05-01', 500),
      expense('near', '2026-05-09', 500),
      expense('same', '2026-05-10', 500),
      expense('has', '2026-05-10', 500, bill: 'x.jpg'),
      expense('other', '2026-05-10', 501),
    ], 500, DateTime(2026, 5, 10));
    expect([for (final e in found) e.id], ['same', 'near']);
  });

  test('lists recent expenses without a bill', () {
    final waiting = billsToMatch([
      expense('old', '2026-01-01', 1),
      expense('wait', '2026-05-01', 2),
      expense('loan', '2026-05-01', 3, category: 'Loan or lease payment'),
      expense('skip', '2026-05-02', 4),
    ], {'skip'}, DateTime(2026, 5, 10));
    expect(waiting.single.id, 'wait');
  });
}
