import 'package:finance_app/debt/debt_payoff/debt_payoff.dart';
import 'package:finance_app/core/screens/complete_modules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('saved accounts become debts without inventing missing values', () {
    final debts = debtsFromAccounts([
      {'id': 'a', 'account_type': 'creditCard', 'name': 'Made-up card',
       'outstanding_cents': 50000, 'interest_rate_bps': null,
       'minimum_payment_cents': 2500, 'monthly_payment_cents': 9999, 'due_day': 10},
      {'id': 'b', 'account_type': 'lease', 'name': 'Made-up lease',
       'outstanding_cents': 70000, 'interest_rate_bps': 1200,
       'minimum_payment_cents': null, 'monthly_payment_cents': 7000, 'due_day': null},
      {'id': 'c', 'account_type': 'loan', 'name': 'Paid loan',
       'outstanding_cents': 0},
    ]);

    expect(debts.map((d) => d.id), ['a', 'b']);
    expect(debts.first.kind, DebtKind.creditCard);
    expect(debts.first.annualRateBps, isNull);
    expect(debts.first.requiredPaymentCents, 2500);
    expect(debts.last.kind, DebtKind.lease);
    expect(debts.last.requiredPaymentCents, 7000);
    expect(debts.last.dueDay, isNull);
  });
}
