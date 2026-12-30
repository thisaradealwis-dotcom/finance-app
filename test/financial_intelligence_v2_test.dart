import 'package:flutter_test/flutter_test.dart';

import 'package:finance_app/ai/financial_intelligence_v2.dart';
import 'package:finance_app/entry.dart';
import 'package:finance_app/matching.dart';

Entry record(String id, String date, int cents, {
  String note = 'Groceries',
  String category = 'Food',
  bool income = false,
  bool deleted = false,
}) => Entry(
  id: id, date: date, amountCents: cents, note: note, category: category,
  isIncome: income, updatedAt: 1, deleted: deleted,
);

Link transfer(String id, String account, String date, int cents, {
  required bool moneyIn,
  String status = 'transfer',
  String ref = '',
  String description = 'Own account transfer',
  String entryId = '',
}) => Link(
  id: id, account: account, date: date, cents: cents, moneyIn: moneyIn,
  status: status, ref: ref, description: description, entryId: entryId, updatedAt: 1,
);

void main() {
  const engine = FinancialIntelligenceV2Engine();

  group('recurring payments', () {
    test('detects a monthly subscription-like pattern and next expected date', () {
      final snapshot = engine.analyse(
        entries: [
          record('r1', '2026-01-05', 150000, note: 'Video subscription 1001', category: 'Entertainment'),
          record('r2', '2026-02-05', 152000, note: 'Video subscription 1002', category: 'Entertainment'),
          record('r3', '2026-03-05', 151000, note: 'Video subscription 1003', category: 'Entertainment'),
        ],
        links: const [], accounts: const [], asOf: DateTime(2026, 3, 10),
      );
      expect(snapshot.recurringPayments, hasLength(1));
      final candidate = snapshot.recurringPayments.single;
      expect(candidate.kind, RecurringPaymentKind.subscription);
      expect(candidate.cadence, PaymentCadence.monthly);
      expect(candidate.occurrences, 3);
      expect(candidate.typicalAmountCents, 151000);
      expect(candidate.nextExpectedDate, DateTime(2026, 4, 4));
      expect(candidate.confidence, greaterThanOrEqualTo(0.70));
      expect(snapshot.expectedRecurringPaymentsNext30DaysCount, 1);
    });

    test('detects recurring outgoing account transfers separately from payments', () {
      final snapshot = engine.analyse(
        entries: const [],
        links: [
          transfer('t1', 'Current account', '2026-01-05', 50000,
              moneyIn: false, description: 'Standing order to savings'),
          transfer('t2', 'Current account', '2026-02-05', 50000,
              moneyIn: false, description: 'Standing order to savings'),
          transfer('t3', 'Current account', '2026-03-05', 50000,
              moneyIn: false, description: 'Standing order to savings'),
        ],
        accounts: const [],
        asOf: DateTime(2026, 3, 10),
      );
      expect(snapshot.recurringPayments, hasLength(1));
      expect(snapshot.recurringPayments.single.kind, RecurringPaymentKind.recurringTransfer);
      expect(snapshot.recurringPayments.single.sourceAccount, 'Current account');
      expect(snapshot.expectedRecurringPaymentsNext30DaysCount, 0);
      expect(snapshot.expectedRecurringTransfersNext30DaysCount, 1);
      expect(snapshot.expectedRecurringTransfersNext30DaysCents, 50000);
    });

    test('accepts variable monthly utilities but rejects irregular timing', () {
      final snapshot = engine.analyse(
        entries: [
          record('u1', '2026-01-01', 80000, note: 'Electricity account 11', category: 'Utilities'),
          record('u2', '2026-02-01', 110000, note: 'Electricity account 22', category: 'Utilities'),
          record('u3', '2026-03-02', 90000, note: 'Electricity account 33', category: 'Utilities'),
          record('x1', '2026-01-01', 100000, note: 'One-off service', category: 'Other'),
          record('x2', '2026-02-20', 100000, note: 'One-off service', category: 'Other'),
          record('x3', '2026-05-20', 100000, note: 'One-off service', category: 'Other'),
        ],
        links: const [], accounts: const [], asOf: DateTime(2026, 3, 10),
      );
      expect(snapshot.recurringPayments, hasLength(1));
      expect(snapshot.recurringPayments.every((item) => item.kind == RecurringPaymentKind.recurringBill), isTrue);
    });


    test('preserves Sinhala merchant labels when grouping recurring bills', () {
      final snapshot = engine.analyse(
        entries: [
          record('si1', '2026-01-05', 80000, note: 'විදුලි බිල 01', category: 'Utilities'),
          record('si2', '2026-02-05', 85000, note: 'විදුලි බිල 02', category: 'Utilities'),
          record('si3', '2026-03-05', 82000, note: 'විදුලි බිල 03', category: 'Utilities'),
          record('ta1', '2026-01-06', 80000, note: 'மின்சார கட்டணம் 01', category: 'Utilities'),
          record('ta2', '2026-02-06', 85000, note: 'மின்சார கட்டணம் 02', category: 'Utilities'),
          record('ta3', '2026-03-06', 82000, note: 'மின்சார கட்டணம் 03', category: 'Utilities'),
        ],
        links: const [],
        accounts: const [],
        asOf: DateTime(2026, 3, 10),
      );
      expect(snapshot.recurringPayments, hasLength(2));
      expect(snapshot.recurringPayments.every((item) => item.kind == RecurringPaymentKind.recurringBill), isTrue);
    });

    test('does not use deleted or future entries as recurrence evidence', () {
      final snapshot = engine.analyse(
        entries: [
          record('a', '2026-01-05', 10000, note: 'Membership 1', category: 'Entertainment'),
          record('b', '2026-02-05', 10000, note: 'Membership 2', category: 'Entertainment'),
          record('c', '2026-03-05', 10000, note: 'Membership 3', category: 'Entertainment', deleted: true),
          record('d', '2026-04-05', 10000, note: 'Membership 4', category: 'Entertainment'),
        ],
        links: const [], accounts: const [], asOf: DateTime(2026, 3, 10),
      );
      expect(snapshot.recurringPayments, isEmpty);
    });
  });

  group('transfers', () {
    test('pairs confirmed opposite-direction lines and exposes unmatched lines', () {
      final snapshot = engine.analyse(
        entries: const [],
        links: [
          transfer('out1', 'Bank account', '2026-03-01', 500000, moneyIn: false, ref: 'R1'),
          transfer('in1', 'Savings account', '2026-03-02', 500000, moneyIn: true, ref: 'R1'),
          transfer('out2', 'Bank account', '2026-03-03', 20000, moneyIn: false),
          transfer('ask1', 'Bank account', '2026-03-04', 30000, moneyIn: false,
              status: 'ask', description: 'Online transfer to savings'),
          transfer('matched1', 'Savings account', '2026-03-05', 40000, moneyIn: true,
              status: 'matched', description: 'Own account transfer', entryId: 'existing'),
        ],
        accounts: const [], asOf: DateTime(2026, 3, 10),
      );
      expect(snapshot.transfers.confirmedLineCount, 3);
      expect(snapshot.transfers.pairs, hasLength(1));
      expect(snapshot.transfers.pairs.single.amountCents, 500000);
      expect(snapshot.transfers.unpairedConfirmedCount, 1);
      expect(snapshot.transfers.outflowCents, 520000);
      expect(snapshot.transfers.inflowCents, 500000);
      expect(snapshot.transfers.reviewCandidates, hasLength(2));
    });

    test('does not pair ambiguous same-value incoming lines', () {
      final snapshot = engine.analyse(
        entries: const [],
        links: [
          transfer('out', 'Bank', '2026-03-01', 10000, moneyIn: false),
          transfer('in1', 'Savings A', '2026-03-02', 10000, moneyIn: true),
          transfer('in2', 'Savings B', '2026-03-02', 10000, moneyIn: true),
        ],
        accounts: const [], asOf: DateTime(2026, 3, 10),
      );
      expect(snapshot.transfers.pairs, isEmpty);
      expect(snapshot.transfers.unpairedConfirmedCount, 3);
    });
  });

  group('debt analysis', () {
    test('estimates payoff only when a loan rate and fixed payment are known', () {
      final snapshot = engine.analyse(
        entries: [
          record('jan-income', '2026-01-10', 500000, income: true, category: 'Salary'),
          record('feb-income', '2026-02-10', 500000, income: true, category: 'Salary'),
          record('mar-income', '2026-03-10', 500000, income: true, category: 'Salary'),
        ],
        links: const [],
        accounts: [
          {
            'id': 'loan1', 'name': 'Vehicle loan', 'account_type': 'loan',
            'outstanding_cents': 1000000, 'interest_rate_bps': 1200,
            'monthly_payment_cents': 100000, 'active': 1,
          },
        ],
        asOf: DateTime(2026, 4, 15),
      );
      final debt = snapshot.debt;
      expect(debt.totalOutstandingCents, 1000000);
      expect(debt.estimatedMonthlyInterestCents, 10000);
      expect(debt.debtServiceRatio, closeTo(0.2, 0.001));
      expect(debt.accounts.single.estimatedPayoffMonths, greaterThan(0));
      expect(debt.accounts.single.estimatedTotalInterestCents, greaterThan(0));
    });

    test('does not invent rates or treat a card minimum as a fixed instalment', () {
      final snapshot = engine.analyse(
        entries: const [], links: const [],
        accounts: [
          {
            'id': 'card1', 'name': 'Card', 'account_type': 'creditCard',
            'outstanding_cents': 200000, 'interest_rate_bps': null,
            'minimum_payment_cents': 15000, 'active': 1,
          },
          {
            'id': 'loan1', 'name': 'Loan', 'account_type': 'loan',
            'outstanding_cents': 500000, 'interest_rate_bps': null,
            'monthly_payment_cents': null, 'active': 1,
          },
        ],
        asOf: DateTime(2026, 4, 15),
      );
      expect(snapshot.debt.accountsMissingInterestRate, 2);
      expect(snapshot.debt.accountsMissingPaymentAmount, 1);
      expect(snapshot.debt.currentCardMinimumsCents, 15000);
      expect(snapshot.debt.scheduledMonthlyPaymentsCents, 0);
      expect(snapshot.debt.debtServiceRatio, isNull);
      expect(snapshot.debt.accounts.firstWhere((a) => a.accountType == 'creditCard')
          .monthlyPaymentCents, isNull);
    });
  });

  group('spending intelligence', () {
    test('compares partial months fairly and flags a robust category outlier', () {
      final snapshot = engine.analyse(
        entries: [
          record('jan', '2026-01-10', 1000),
          record('feb', '2026-02-10', 1000),
          record('mar', '2026-03-10', 1000),
          record('n1', '2026-04-01', 1000),
          record('n2', '2026-04-03', 1000),
          record('n3', '2026-04-05', 1000),
          record('n4', '2026-04-07', 1000),
          record('n5', '2026-04-09', 1000),
          record('high', '2026-04-15', 10000),
        ],
        links: const [], accounts: const [], asOf: DateTime(2026, 4, 20),
      );
      expect(snapshot.unusualExpenses, hasLength(1));
      expect(snapshot.unusualExpenses.single.entryId, 'high');
      final food = snapshot.spendingTrends.singleWhere((t) => t.category == 'Food');
      expect(food.currentMonthToDateCents, 15000);
      expect(food.previousMonthToDateCents, 1000);
      expect(food.threeMonthAverageCents, 1000);
      expect(food.aboveRecentAverage, isTrue);
    });

    test('excludes linked confirmed transfers from expense totals', () {
      final snapshot = engine.analyse(
        entries: [
          record('transfer-entry', '2026-03-01', 50000, note: 'Own transfer'),
          record('shop-entry', '2026-03-02', 10000, note: 'Groceries'),
        ],
        links: [
          transfer('transfer-line', 'Bank', '2026-03-01', 50000,
              moneyIn: false, entryId: 'transfer-entry'),
        ],
        accounts: const [], asOf: DateTime(2026, 3, 10),
      );
      expect(snapshot.spendingTrends.single.currentMonthToDateCents, 10000);
    });
  });
  test('excludes invalid dates and reports the excluded count', () {
    final snapshot = engine.analyse(
      entries: [
        record('bad', 'not-a-date', 5000),
        record('future', '2026-04-01', 6000),
        record('valid', '2026-03-01', 7000),
      ],
      links: const [],
      accounts: const [],
      asOf: DateTime(2026, 3, 10),
    );
    expect(snapshot.invalidDateCount, 1);
    expect(snapshot.spendingTrends.single.currentMonthToDateCents, 7000);
  });

  test('does not estimate payoff when the payment cannot cover interest', () {
    final snapshot = engine.analyse(
      entries: const [],
      links: const [],
      accounts: [
        {
          'id': 'loan1', 'name': 'High-rate loan', 'account_type': 'loan',
          'outstanding_cents': 1000000, 'interest_rate_bps': 24000,
          'monthly_payment_cents': 1000, 'active': 1,
        },
      ],
      asOf: DateTime(2026, 4, 15),
    );
    expect(snapshot.debt.accounts.single.estimatedPayoffMonths, isNull);
    expect(snapshot.debt.accounts.single.estimatedTotalInterestCents, isNull);
  });

  test('analyses a 10,000-entry synthetic ledger within a bounded time', () {
    final entries = List<Entry>.generate(10000, (index) {
      final month = 1 + (index % 11);
      final day = 1 + ((index ~/ 11) % 28);
      final monthText = month.toString().padLeft(2, '0');
      final dayText = day.toString().padLeft(2, '0');
      return record(
        'synthetic-' + index.toString(),
        '2026-' + monthText + '-' + dayText,
        1000 + (index % 50000),
        note: 'Merchant ' + (index % 40).toString(),
        category: 'Category ' + (index % 10).toString(),
      );
    });
    final stopwatch = Stopwatch()..start();
    final snapshot = engine.analyse(
      entries: entries,
      links: const [],
      accounts: const [],
      asOf: DateTime(2026, 12, 29),
    );
    stopwatch.stop();
    expect(snapshot.spendingTrends, isNotEmpty);
    expect(snapshot.invalidDateCount, 0);
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 10)));
  });

  test('pairs 5,000 statement transfers without quadratic full-ledger scans', () {
    String dateText(DateTime date) =>
        date.year.toString().padLeft(4, '0') + '-' +
        date.month.toString().padLeft(2, '0') + '-' +
        date.day.toString().padLeft(2, '0');
    final links = <Link>[];
    final origin = DateTime(2026, 1, 1);
    for (var i = 0; i < 5000; i++) {
      final date = origin.add(Duration(days: i % 300));
      final ref = 'reference-' + i.toString();
      final amount = 10000 + i;
      links.add(transfer('out-' + i.toString(), 'Bank ' + (i % 10).toString(),
          dateText(date), amount, moneyIn: false, ref: ref));
      links.add(transfer('in-' + i.toString(), 'Savings ' + (i % 10).toString(),
          dateText(date.add(const Duration(days: 1))), amount, moneyIn: true, ref: ref));
    }
    final stopwatch = Stopwatch()..start();
    final snapshot = engine.analyse(
      entries: const [],
      links: links,
      accounts: const [],
      asOf: DateTime(2026, 12, 29),
    );
    stopwatch.stop();
    expect(snapshot.transfers.pairs, hasLength(5000));
    expect(snapshot.transfers.unpairedConfirmedCount, 0);
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 10)));
  });

}
