import 'package:finance_app/records/accounting/accounting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const accounts = <String, LedgerAccount>{
    'bank': LedgerAccount(id: 'bank', name: 'Test Bank', kind: AccountKind.bank, openingBalanceCents: 500000),
    'wallet': LedgerAccount(id: 'wallet', name: 'Test Wallet', kind: AccountKind.wallet),
    'ipay': LedgerAccount(id: 'ipay', name: 'Test iPay', kind: AccountKind.wallet),
    'card-a': LedgerAccount(id: 'card-a', name: 'Test Card A', kind: AccountKind.creditCard),
    'card-b': LedgerAccount(id: 'card-b', name: 'Test Card B', kind: AccountKind.creditCard),
    'receivable': LedgerAccount(id: 'receivable', name: 'Loan receivable', kind: AccountKind.loanReceivable),
    'payable': LedgerAccount(id: 'payable', name: 'Loan payable', kind: AccountKind.loanPayable),
  };

  LedgerTransaction tx(TransactionKind kind, int cents, {
    String? source, String? destination, String id = 'test', String? related,
  }) => LedgerTransaction(
    id: id,
    kind: kind,
    amountCents: cents,
    date: '2030-01-02',
    sourceAccountId: source,
    destinationAccountId: destination,
    relatedTransactionId: related,
  );

  test('card purchase increases only the selected card debt and spending', () {
    final result = AccountingRules.evaluate(
      tx(TransactionKind.cardPurchase, 25000, source: 'card-b'), accounts);
    expect(result.accountDeltas.single.accountId, 'card-b');
    expect(result.accountDeltas.single.balanceDeltaCents, 25000);
    expect(result.spendingDeltaCents, 25000);
    expect(accounts['card-a']!.openingBalanceCents, 0);
  });

  test('card payment reduces bank and selected card debt, not spending', () {
    final result = AccountingRules.evaluate(
      tx(TransactionKind.cardPayment, 10000, source: 'bank', destination: 'card-b'), accounts);
    expect(result.accountDeltas.map((d) => d.balanceDeltaCents), [-10000, -10000]);
    expect(result.spendingDeltaCents, 0);
  });

  test('card interest and fees increase debt and spending', () {
    final result = AccountingRules.evaluate(
      tx(TransactionKind.cardInterestOrFee, 500, destination: 'card-a'), accounts);
    expect(result.accountDeltas.single.balanceDeltaCents, 500);
    expect(result.spendingDeltaCents, 500);
  });

  test('wallet transfer chain is not spending; transfer fee is spending', () {
    final first = AccountingRules.evaluate(
      tx(TransactionKind.internalTransfer, 100000, source: 'bank', destination: 'wallet'), accounts);
    final second = AccountingRules.evaluate(
      tx(TransactionKind.internalTransfer, 60000, source: 'wallet', destination: 'ipay'), accounts);
    final finalPayment = AccountingRules.evaluate(
      tx(TransactionKind.expense, 40000, source: 'ipay'), accounts);
    final fee = AccountingRules.evaluate(
      tx(TransactionKind.bankFee, 500, source: 'bank'), accounts);
    expect(first.spendingDeltaCents + second.spendingDeltaCents, 0);
    expect(finalPayment.spendingDeltaCents, 40000);
    expect(fee.spendingDeltaCents, 500);
  });

  test('loan given and repayment received are balance-sheet movements', () {
    final lent = AccountingRules.evaluate(
      tx(TransactionKind.loanGiven, 200000, source: 'bank', destination: 'receivable'), accounts);
    final repaid = AccountingRules.evaluate(
      tx(TransactionKind.loanRepaymentReceived, 200000, source: 'receivable', destination: 'bank'), accounts);
    expect(lent.spendingDeltaCents, 0);
    expect(lent.incomeDeltaCents, 0);
    expect(lent.accountDeltas.map((d) => d.balanceDeltaCents), [-200000, 200000]);
    expect(repaid.spendingDeltaCents, 0);
    expect(repaid.incomeDeltaCents, 0);
    expect(repaid.accountDeltas.map((d) => d.balanceDeltaCents), [200000, -200000]);
  });

  test('loan received is liability, not income; repayment reduces liability', () {
    final received = AccountingRules.evaluate(
      tx(TransactionKind.loanReceived, 50000, source: 'payable', destination: 'bank'), accounts);
    final repaid = AccountingRules.evaluate(
      tx(TransactionKind.loanRepaymentMade, 10000, source: 'bank', destination: 'payable'), accounts);
    expect(received.incomeDeltaCents, 0);
    expect(received.accountDeltas.map((d) => d.balanceDeltaCents), [50000, 50000]);
    expect(repaid.accountDeltas.map((d) => d.balanceDeltaCents), [-10000, -10000]);
  });

  test('gifts and shared-expense contributions are distinct from loans', () {
    final gift = AccountingRules.evaluate(
      tx(TransactionKind.giftReceived, 10000, destination: 'bank'), accounts);
    final mealShare = AccountingRules.evaluate(
      tx(TransactionKind.sharedExpenseContribution, 5000, destination: 'bank', related: 'trip-expense-1'), accounts);
    final unclassified = AccountingRules.evaluate(
      tx(TransactionKind.unclassifiedReceipt, 7000, destination: 'bank'), accounts);
    expect(gift.incomeDeltaCents, 10000);
    expect(mealShare.incomeDeltaCents, 0);
    expect(mealShare.spendingDeltaCents, -5000);
    expect(unclassified.incomeDeltaCents, 0);
  });

  test('unclassified outgoing payment is not automatically spending', () {
    final result = AccountingRules.evaluate(
      tx(TransactionKind.unclassifiedPayment, 8000, source: 'bank'), accounts);
    expect(result.spendingDeltaCents, 0);
    expect(result.incomeDeltaCents, 0);
  });

  test('card statement first and bank statement second creates one payment pair', () {
    final reconciler = StatementReconciler();
    final card = StatementObservation(
      id: 'card-line-1', accountId: 'card-b', accountKind: StatementAccountKind.creditCard,
      direction: StatementDirection.credit, amountCents: 10000, date: '2030-01-02',
      description: 'Payment received', reference: 'REF-7788', relatedAccountId: 'bank',
    );
    final bank = StatementObservation(
      id: 'bank-line-1', accountId: 'bank', accountKind: StatementAccountKind.bankOrWallet,
      direction: StatementDirection.debit, amountCents: 10000, date: '2030-01-03',
      description: 'Credit card payment', reference: 'REF-7788', relatedAccountId: 'card-b',
    );
    expect(reconciler.import([card]).cardPaymentPairs, isEmpty);
    final result = reconciler.import([bank]);
    expect(result.cardPaymentPairs, hasLength(1));
    expect(result.cardPaymentPairs.single.amountCents, 10000);
  });

  test('bank statement first and card statement second creates one payment pair', () {
    final reconciler = StatementReconciler();
    final bank = StatementObservation(
      id: 'bank-line-2', accountId: 'bank', accountKind: StatementAccountKind.bankOrWallet,
      direction: StatementDirection.debit, amountCents: 10000, date: '2030-01-03',
      description: 'Credit card payment', reference: 'REF-7789', relatedAccountId: 'card-a',
    );
    final card = StatementObservation(
      id: 'card-line-2', accountId: 'card-a', accountKind: StatementAccountKind.creditCard,
      direction: StatementDirection.credit, amountCents: 10000, date: '2030-01-02',
      description: 'Payment received', reference: 'REF-7789', relatedAccountId: 'bank',
    );
    expect(reconciler.import([bank]).cardPaymentPairs, isEmpty);
    final result = reconciler.import([card]);
    expect(result.cardPaymentPairs, hasLength(1));
  });

  test('re-importing both statements twice is idempotent', () {
    final reconciler = StatementReconciler();
    final bank = StatementObservation(
      id: 'bank-line-3', accountId: 'bank', accountKind: StatementAccountKind.bankOrWallet,
      direction: StatementDirection.debit, amountCents: 10000, date: '2030-01-03',
      description: 'Credit card payment', reference: 'REF-7790', relatedAccountId: 'card-a',
    );
    final card = StatementObservation(
      id: 'card-line-3', accountId: 'card-a', accountKind: StatementAccountKind.creditCard,
      direction: StatementDirection.credit, amountCents: 10000, date: '2030-01-02',
      description: 'Payment received', reference: 'REF-7790', relatedAccountId: 'bank',
    );
    final first = reconciler.import([bank, card]);
    expect(first.cardPaymentTransactions, hasLength(1));
    expect(first.cardPaymentTransactions.single.kind, TransactionKind.cardPayment);
    expect(first.cardPaymentTransactions.single.sourceAccountId, 'bank');
    expect(first.cardPaymentTransactions.single.destinationAccountId, 'card-a');
    final again = reconciler.import([bank, card]);
    expect(again.added, 0);
    expect(again.duplicates, 2);
    expect(again.cardPaymentPairs, isEmpty);
  });

  test('matching amount and date alone never pairs unrelated lines', () {
    final reconciler = StatementReconciler();
    final bank = StatementObservation(
      id: 'bank-line-4', accountId: 'bank', accountKind: StatementAccountKind.bankOrWallet,
      direction: StatementDirection.debit, amountCents: 10000, date: '2030-01-03',
      description: 'Transfer to another person', reference: '',
    );
    final card = StatementObservation(
      id: 'card-line-4', accountId: 'card-a', accountKind: StatementAccountKind.creditCard,
      direction: StatementDirection.credit, amountCents: 10000, date: '2030-01-03',
      description: 'Payment received', reference: '',
    );
    reconciler.import([bank, card]);
    expect(reconciler.import([]).cardPaymentPairs, isEmpty);
  });

  test('multiple exact candidates are not auto-paired', () {
    final reconciler = StatementReconciler();
    final bank = StatementObservation(
      id: 'bank-line-5', accountId: 'bank', accountKind: StatementAccountKind.bankOrWallet,
      direction: StatementDirection.debit, amountCents: 10000, date: '2030-01-03',
      description: 'Credit card payment', reference: 'REF-DUP',
    );
    final cardA = StatementObservation(
      id: 'card-line-5a', accountId: 'card-a', accountKind: StatementAccountKind.creditCard,
      direction: StatementDirection.credit, amountCents: 10000, date: '2030-01-03',
      description: 'Payment received', reference: 'REF-DUP',
    );
    final cardB = StatementObservation(
      id: 'card-line-5b', accountId: 'card-b', accountKind: StatementAccountKind.creditCard,
      direction: StatementDirection.credit, amountCents: 10000, date: '2030-01-03',
      description: 'Payment received', reference: 'REF-DUP',
    );
    reconciler.import([bank, cardA, cardB]);
    expect(reconciler.import([]).cardPaymentPairs, isEmpty);
  });
}
