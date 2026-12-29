import 'package:flutter_test/flutter_test.dart';

import 'package:finance_app/ai/financial_intelligence.dart';
import 'package:finance_app/due.dart';
import 'package:finance_app/entry.dart';

void main() {
  const engine = FinancialIntelligenceEngine();
  final asOf = DateTime(2026, 12, 29);

  Entry entry(
    String id,
    bool isIncome,
    int cents,
    String date, {
    String category = 'Food',
    String note = '',
    bool deleted = false,
  }) =>
      Entry(
        id: id,
        isIncome: isIncome,
        amountCents: cents,
        category: category,
        date: date,
        note: note,
        updatedAt: 1,
        deleted: deleted,
      );

  test('empty ledger has no invented financial values', () {
    final snapshot = engine.analyse(
      entries: [],
      dues: [],
      accounts: [],
      asOf: asOf,
    );

    expect(snapshot.incomeCents, 0);
    expect(snapshot.expenseCents, 0);
    expect(snapshot.savingsRate, isNull);
    expect(snapshot.insights.single.id, 'no-ledger-data');
    expect(snapshot.projectedNextMonthExpenseCents, isNull);
  });

  test('deleted and future-dated entries are excluded', () {
    final snapshot = engine.analyse(
      entries: [
        entry('income', true, 100000, '2026-12-01'),
        entry('expense', false, 25000, '2026-12-02'),
        entry('deleted', false, 900000, '2026-12-03', deleted: true),
        entry('future', true, 700000, '2027-01-01'),
      ],
      dues: [],
      accounts: [],
      asOf: asOf,
    );

    expect(snapshot.incomeCents, 100000);
    expect(snapshot.expenseCents, 25000);
    expect(snapshot.netCents, 75000);
    expect(snapshot.savingsRate, 0.75);
  });

  test('invalid dates are excluded and surfaced as a data-quality insight', () {
    final snapshot = engine.analyse(
      entries: [
        entry('valid', true, 100000, '2026-12-01'),
        entry('invalid', false, 30000, '2026-19-45'),
        entry('malformed', false, 30000, 'not-a-date'),
      ],
      dues: [],
      accounts: [],
      asOf: asOf,
    );

    expect(snapshot.incomeCents, 100000);
    expect(snapshot.expenseCents, 0);
    expect(snapshot.invalidDateCount, 2);
    expect(
      snapshot.insights.any((insight) => insight.id == 'invalid-transaction-dates'),
      isTrue,
    );
  });

  test('negative cash flow is flagged with exact evidence', () {
    final snapshot = engine.analyse(
      entries: [
        entry('income', true, 10000, '2026-12-01'),
        entry('expense', false, 20000, '2026-12-02'),
      ],
      dues: [],
      accounts: [],
      asOf: asOf,
    );

    final insight = snapshot.insights.singleWhere(
      (item) => item.id == 'negative-cash-flow',
    );
    expect(snapshot.netCents, -10000);
    expect(insight.evidence['net_cents'], -10000);
  });

  test('monthly totals are separated from lifetime totals', () {
    final snapshot = engine.analyse(
      entries: [
        entry('old-income', true, 500000, '2026-10-01'),
        entry('old-expense', false, 100000, '2026-10-02'),
        entry('prior-income', true, 200000, '2026-11-01'),
        entry('prior-expense', false, 80000, '2026-11-02'),
        entry('this-income', true, 150000, '2026-12-01'),
        entry('this-expense', false, 50000, '2026-12-02'),
      ],
      dues: [],
      accounts: [],
      asOf: asOf,
    );

    expect(snapshot.incomeCents, 850000);
    expect(snapshot.expenseCents, 230000);
    expect(snapshot.currentMonthIncomeCents, 150000);
    expect(snapshot.currentMonthExpenseCents, 50000);
    expect(snapshot.previousMonthIncomeCents, 200000);
    expect(snapshot.previousMonthExpenseCents, 80000);
    expect(snapshot.monthsWithData, 3);
  });

  test('three complete months produce a transparent run-rate average', () {
    final snapshot = engine.analyse(
      entries: [
        entry('oct-i', true, 300000, '2026-10-01'),
        entry('oct-e', false, 100000, '2026-10-02'),
        entry('nov-i', true, 330000, '2026-11-01'),
        entry('nov-e', false, 110000, '2026-11-02'),
        entry('dec-i', true, 360000, '2026-12-01'),
        entry('dec-e', false, 120000, '2026-12-02'),
        entry('jan-i', true, 390000, '2027-01-01'),
      ],
      dues: [],
      accounts: [],
      asOf: DateTime(2027, 1, 15),
    );

    expect(snapshot.projectedNextMonthIncomeCents, 330000);
    expect(snapshot.projectedNextMonthExpenseCents, 110000);
  });

  test('run-rate is withheld when one of the three complete months has no data', () {
    final snapshot = engine.analyse(
      entries: [
        entry('oct', true, 300000, '2026-10-01'),
        entry('dec', false, 100000, '2026-12-02'),
      ],
      dues: [],
      accounts: [],
      asOf: DateTime(2027, 1, 15),
    );

    expect(snapshot.projectedNextMonthIncomeCents, isNull);
    expect(snapshot.projectedNextMonthExpenseCents, isNull);
  });

  test('recurring expense candidates require repeated similar records', () {
    final snapshot = engine.analyse(
      entries: [
        entry('rent-1', false, 80000, '2026-09-01', category: 'Rent', note: 'Apartment rent'),
        entry('rent-2', false, 80000, '2026-10-01', category: 'Rent', note: 'Apartment rent'),
        entry('rent-3', false, 82000, '2026-11-01', category: 'Rent', note: 'Apartment rent'),
        entry('rent-4', false, 80000, '2026-12-01', category: 'Rent', note: 'Apartment rent'),
      ],
      dues: [],
      accounts: [],
      asOf: asOf,
    );

    expect(snapshot.recurringExpenses, hasLength(1));
    expect(snapshot.recurringExpenses.single.category, 'Rent');
    expect(snapshot.recurringExpenses.single.occurrences, 4);
    expect(snapshot.recurringExpenses.single.averageIntervalDays, 30);
  });

  test('different amounts do not become recurring candidates', () {
    final snapshot = engine.analyse(
      entries: [
        entry('a', false, 10000, '2026-09-01', note: 'Internet bill'),
        entry('b', false, 50000, '2026-10-01', note: 'Internet bill'),
        entry('c', false, 10000, '2026-11-01', note: 'Internet bill'),
      ],
      dues: [],
      accounts: [],
      asOf: asOf,
    );

    expect(snapshot.recurringExpenses, isEmpty);
  });

  test('overdue and upcoming unpaid commitments are separated', () {
    final snapshot = engine.analyse(
      entries: [],
      dues: [
        Due(
          id: 'old',
          title: 'Old',
          amountCents: 5000,
          date: DateTime(2026, 12, 20),
          updatedAt: 1,
        ),
        Due(
          id: 'soon',
          title: 'Soon',
          amountCents: 7000,
          date: DateTime(2027, 1, 5),
          updatedAt: 1,
        ),
        Due(
          id: 'paid',
          title: 'Paid',
          amountCents: 9000,
          date: DateTime(2026, 12, 20),
          paid: true,
          updatedAt: 1,
        ),
      ],
      accounts: [],
      asOf: asOf,
    );

    expect(snapshot.overdueDuesCents, 5000);
    expect(snapshot.upcomingDuesCents, 7000);
  });

  test('only active debt accounts contribute and missing rates are not assumed', () {
    final snapshot = engine.analyse(
      entries: [],
      dues: [],
      accounts: [
        {'active': 1, 'outstanding_cents': 500000, 'interest_rate_bps': null},
        {'active': 1, 'outstanding_cents': 200000, 'interest_rate_bps': 1800},
        {'active': 0, 'outstanding_cents': 900000, 'interest_rate_bps': null},
      ],
      asOf: asOf,
    );

    expect(snapshot.outstandingDebtCents, 700000);
    expect(snapshot.accountsMissingInterestRate, 1);
  });

  test('missing interest rates are counted only for positive outstanding debt', () {
    final snapshot = engine.analyse(
      entries: [],
      dues: [],
      accounts: [
        {'active': 1, 'outstanding_cents': 0, 'interest_rate_bps': null},
      ],
      asOf: asOf,
    );

    expect(snapshot.outstandingDebtCents, 0);
    expect(snapshot.accountsMissingInterestRate, 0);
  });

  test('confirmed interest rates rank debts highest-rate first', () {
    final snapshot = engine.analyse(
      entries: [],
      dues: [],
      accounts: [
        {
          'active': 1,
          'account_type': 'loan',
          'outstanding_cents': 500000,
          'interest_rate_bps': 1800,
          'monthly_payment_cents': 25000,
        },
        {
          'active': 1,
          'account_type': 'creditCard',
          'outstanding_cents': 200000,
          'interest_rate_bps': 3200,
          'minimum_payment_cents': 10000,
        },
      ],
      asOf: asOf,
    );

    expect(snapshot.debtPriorities, hasLength(2));
    expect(snapshot.debtPriorities.first.accountType, 'creditCard');
    expect(snapshot.debtPriorities.first.interestRateBps, 3200);
    expect(snapshot.debtPriorities.last.accountType, 'loan');
  });

  test('debt priority ranking is withheld when any active debt rate is missing', () {
    final snapshot = engine.analyse(
      entries: [],
      dues: [],
      accounts: [
        {'active': 1, 'account_type': 'loan', 'outstanding_cents': 500000, 'interest_rate_bps': 1800},
        {'active': 1, 'account_type': 'lease', 'outstanding_cents': 200000, 'interest_rate_bps': null},
      ],
      asOf: asOf,
    );

    expect(snapshot.debtPriorities, isEmpty);
    expect(snapshot.accountsMissingInterestRate, 1);
  });

}
