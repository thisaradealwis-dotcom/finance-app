import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/due.dart';
import 'package:finance_app/entry.dart';
import 'package:finance_app/advisor/financial_insight_engine.dart';

Entry entry(String id, bool income, int cents, String date, {String category = 'Food', bool deleted = false}) => Entry(
  id: id, isIncome: income, amountCents: cents, category: category,
  date: date, updatedAt: 1, deleted: deleted,
);

void main() {
  const engine = FinancialInsightEngine();

  test('calculates income, expenses, net and savings rate', () {
    final result = engine.analyse(
      entries: [entry('i', true, 200000, '2026-12-01'), entry('e', false, 50000, '2026-12-02')],
      dues: const [], accounts: const [],
      asOf: DateTime(2026, 12, 29),
    );
    expect(result.snapshot.incomeCents, 200000);
    expect(result.snapshot.expenseCents, 50000);
    expect(result.snapshot.netCashFlowCents, 150000);
    expect(result.snapshot.savingsRatePercent, 75);
    expect(result.insights.any((i) => i.id == 'positive_cash_flow'), isTrue);
  });

  test('excludes deleted records and warns when expenses exceed income', () {
    final result = engine.analyse(
      entries: [
        entry('i', true, 100000, '2026-12-01'),
        entry('e', false, 140000, '2026-12-02'),
        entry('d', false, 999999, '2026-12-03', deleted: true),
      ],
      dues: const [], accounts: const [],
      asOf: DateTime(2026, 12, 29),
    );
    expect(result.snapshot.expenseCents, 140000);
    expect(result.insights.first.id, 'negative_cash_flow');
  });

  test('identifies upcoming unpaid commitments within 30 days', () {
    final result = engine.analyse(
      entries: [entry('i', true, 300000, '2026-12-01')],
      dues: [Due(id: 'd', title: 'Rent', amountCents: 80000,
        date: DateTime(2027, 1, 10), paid: false, updatedAt: 1)],
      accounts: const [],
      asOf: DateTime(2026, 12, 29),
    );
    expect(result.snapshot.upcomingDueCents, 80000);
    expect(result.insights.any((i) => i.id == 'upcoming_commitments'), isTrue);
  });

  test('reports data limitations when history or debt details are incomplete', () {
    final result = engine.analyse(
      entries: [entry('i', true, 100000, '2026-12-01')],
      dues: const [],
      accounts: const [{'active': 1, 'outstanding_cents': 50000, 'interest_rate_bps': null}],
      asOf: DateTime(2026, 12, 29),
    );
    expect(result.dataLimitations.length, greaterThanOrEqualTo(3));
    expect(result.snapshot.outstandingDebtCents, 50000);
  });

  test('empty ledger returns a safe setup insight', () {
    final result = engine.analyse(entries: const [], dues: const [], accounts: const [],
      asOf: DateTime(2026, 12, 29));
    expect(result.insights.single.id, 'no_transaction_data');
    expect(result.snapshot.savingsRatePercent, isNull);
  });
}
