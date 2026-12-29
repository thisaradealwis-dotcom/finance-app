import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/due.dart';
import 'package:finance_app/entry.dart';
import 'package:finance_app/ai/financial_intelligence.dart';

void main() {
  Entry entry(String id, bool income, int cents, String date,
          {String category = 'Food', bool deleted = false}) =>
      Entry(id: id, isIncome: income, amountCents: cents, category: category,
        date: date, updatedAt: 1, deleted: deleted);

  test('empty ledger produces no fabricated totals', () {
    final result = const FinancialIntelligenceEngine().analyse(
      entries: [], dues: [], accounts: [], asOf: DateTime(2026, 12, 29));
    expect(result.incomeCents, 0);
    expect(result.savingsRate, isNull);
    expect(result.insights.single.id, 'no-ledger-data');
  });

  test('excludes deleted rows and calculates exact cash flow', () {
    final result = const FinancialIntelligenceEngine().analyse(
      entries: [
        entry('i', true, 100000, '2026-12-01'),
        entry('e', false, 25000, '2026-12-02'),
        entry('d', false, 900000, '2026-12-03', deleted: true),
      ], dues: [], accounts: [], asOf: DateTime(2026, 12, 29));
    expect(result.incomeCents, 100000);
    expect(result.expenseCents, 25000);
    expect(result.netCents, 75000);
    expect(result.savingsRate, 0.75);
  });

  test('negative cash flow is flagged with numeric evidence', () {
    final result = const FinancialIntelligenceEngine().analyse(
      entries: [entry('i', true, 10000, '2026-12-01'),
        entry('e', false, 20000, '2026-12-02')],
      dues: [], accounts: [], asOf: DateTime(2026, 12, 29));
    expect(result.insights.any((i) => i.id == 'negative-cash-flow'), isTrue);
  });

  test('due dates distinguish overdue and upcoming obligations', () {
    final result = const FinancialIntelligenceEngine().analyse(
      entries: [entry('i', true, 100000, '2026-12-01')],
      dues: [
        Due(id: 'old', title: 'Old bill', amountCents: 5000,
          date: DateTime(2026, 12, 20), paid: false, updatedAt: 1),
        Due(id: 'soon', title: 'Upcoming', amountCents: 7000,
          date: DateTime(2027, 1, 5), paid: false, updatedAt: 1),
      ], accounts: [], asOf: DateTime(2026, 12, 29));
    expect(result.overdueDuesCents, 5000);
    expect(result.upcomingDuesCents, 7000);
  });

  test('does not assume missing debt interest rates', () {
    final result = const FinancialIntelligenceEngine().analyse(
      entries: [entry('i', true, 100000, '2026-12-01')],
      dues: [], accounts: [{
        'active': 1, 'outstanding_cents': 500000, 'interest_rate_bps': null,
      }], asOf: DateTime(2026, 12, 29));
    expect(result.outstandingDebtCents, 500000);
    expect(result.accountsMissingInterestRate, 1);
    expect(result.insights.any((i) => i.id == 'missing-interest-rates'), isTrue);
  });
}
