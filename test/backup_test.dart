import 'package:finance_app/backup.dart';
import 'package:finance_app/due.dart';
import 'package:finance_app/entry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Made-up data.
  final entry = Entry(
    id: 'a',
    isIncome: true,
    amountCents: 100000,
    category: 'Salary',
    date: '2026-01-31',
    note: 'quote " and, comma',
    taxCents: 500,
    updatedAt: 7,
  );
  final due = Due(id: 'd', title: 'Lease', amountCents: 5000, date: DateTime(2026, 2, 5), updatedAt: 3);

  test('a backup reads back exactly', () {
    final copy = Backup.decode(Backup([entry], [due]).encode());
    expect(copy.entries.single.toMap(), entry.toMap());
    expect(copy.dues.single.toMap(), due.toMap());
  });

  test('format 2 backup preserves financial accounts, payments and recurring bills', () {
    final account = {
      'id': 'card-1', 'account_type': 'creditCard', 'name': 'Visa',
      'provider': 'Example Bank', 'original_amount_cents': 200000,
      'outstanding_cents': 150000, 'credit_limit_cents': 500000,
      'monthly_payment_cents': null, 'interest_rate_bps': 3200,
      'statement_day': 20, 'due_day': 10, 'start_date': '2026-01-01',
      'end_date': null, 'active': 1, 'updated_at': 100,
    };
    final payment = {
      'id': 'pay-1', 'account_id': 'card-1', 'amount_cents': 50000,
      'payment_date': '2026-02-01', 'reference': 'REF-1',
      'note': 'Card repayment', 'updated_at': 101,
    };
    final recurring = {
      'id': 'rent', 'title': 'House rent', 'amount_cents': 750000,
      'due_day': 31, 'minimum_cents': null, 'next_due_date': '2026-03-31',
      'active': 1, 'updated_at': 102,
    };
    final copy = Backup.decode(Backup([entry], [due],
      financialAccounts: [account], accountPayments: [payment],
      recurringBills: [recurring]).encode());
    expect(copy.financialAccounts, [account]);
    expect(copy.accountPayments, [payment]);
    expect(copy.recurringBills, [recurring]);
  });

  test('format 3 backup preserves monthly income and category plans', () {
    final plans = [
      {'month': '2026-03', 'category': '__income_target__',
        'amount_cents': 25000000, 'updated_at': 200},
      {'month': '2026-03', 'category': 'Food',
        'amount_cents': 500000, 'updated_at': 201},
    ];
    final copy = Backup.decode(Backup([entry], [due],
      monthlyBudgets: plans).encode());
    expect(copy.monthlyBudgets, plans);
  });

  test('rejects malformed monthly budget data', () {
    final invalid = Backup([entry], [due], monthlyBudgets: [
      {'month': '2026-13', 'category': 'Food',
        'amount_cents': 500000, 'updated_at': 1},
    ]).encode();
    expect(() => Backup.decode(invalid), throwsFormatException);
  });

  test('rejects oversized transaction text in imported backups', () {
    final oversized = Entry(
      id: 'oversized-note',
      isIncome: false,
      amountCents: 100,
      category: 'Food',
      date: '2026-01-31',
      note: List<String>.filled(501, 'x').join(),
      updatedAt: 1,
    );
    expect(
      () => Backup.decode(Backup([oversized], []).encode()),
      throwsFormatException,
    );
  });

  test('rejects cut off, foreign or damaged text', () {
    final text = Backup([entry], [due]).encode();
    for (final wrong in [
      '',
      'hello',
      '[]',
      text.substring(0, text.length - 5),
      text.replaceFirst('100000', '-1'),
      text.replaceFirst('2026-01-31', '2026-02-31'),
      text.replaceFirst('"a"', '5'),
    ]) {
      expect(() => Backup.decode(wrong), throwsFormatException, reason: wrong);
    }
  });
}
