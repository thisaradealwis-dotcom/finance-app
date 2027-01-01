import 'dart:io';

import 'package:finance_app/core/store.dart';
import 'package:finance_app/records/accounting/accounting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database database;
  late Store store;
  late Directory billDirectory;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE financial_accounts (
              id TEXT PRIMARY KEY,
              account_type TEXT NOT NULL,
              name TEXT NOT NULL,
              outstanding_cents INTEGER NOT NULL,
              credit_limit_cents INTEGER,
              start_date TEXT NOT NULL,
              active INTEGER NOT NULL,
              updated_at INTEGER NOT NULL
            )
          ''');
          await Store.addAccountingTables(db);
        },
      ),
    );
    billDirectory = await Directory.systemTemp.createTemp('finance-accounting-');
    store = Store.testing(database, billDirectory);

    await store.saveAccountingAccount(
      id: 'bank-test',
      kind: AccountKind.bank,
      name: 'Synthetic Bank',
      openingBalanceCents: 200000,
    );
    await store.saveAccountingAccount(
      id: 'wallet-test',
      kind: AccountKind.wallet,
      name: 'Synthetic Wallet',
      openingBalanceCents: 0,
    );
    await store.saveAccountingAccount(
      id: 'wallet-two',
      kind: AccountKind.wallet,
      name: 'Synthetic Second Wallet',
      openingBalanceCents: 0,
    );
    await database.insert('financial_accounts', {
      'id': 'card-test',
      'account_type': 'creditCard',
      'name': 'Synthetic Card',
      'outstanding_cents': 0,
      'credit_limit_cents': 500000,
      'start_date': '2020-01-01',
      'active': 1,
      'updated_at': 1,
    });
    await store.saveAccountingAccount(
      id: 'loan-receivable-test',
      kind: AccountKind.loanReceivable,
      name: 'Money lent',
      openingBalanceCents: 0,
    );
    await store.saveAccountingAccount(
      id: 'loan-payable-test',
      kind: AccountKind.loanPayable,
      name: 'Money borrowed',
      openingBalanceCents: 0,
    );
  });

  tearDown(() async {
    await store.close();
    await billDirectory.delete(recursive: true);
  });

  LedgerTransaction tx(
    String id,
    TransactionKind kind,
    int cents, {
    String? source,
    String? destination,
    String? related,
    String channel = '',
    String date = '2030-01-02',
  }) => LedgerTransaction(
    id: id,
    kind: kind,
    amountCents: cents,
    date: date,
    sourceAccountId: source,
    destinationAccountId: destination,
    relatedTransactionId: related,
    paymentChannel: channel,
  );

  Future<int> balance(String id) async {
    final accounts = await store.accountingAccounts();
    return accounts.singleWhere((a) => a.id == id).balanceCents;
  }

  test('card purchase, card repayment and interest post to the selected accounts', () async {
    expect(await store.postAccountingTransaction(tx(
      'purchase-1', TransactionKind.cardPurchase, 25000, source: 'card-test')), isTrue);
    expect(await store.postAccountingTransaction(tx(
      'payment-1', TransactionKind.cardPayment, 10000,
      source: 'bank-test', destination: 'card-test')), isTrue);
    expect(await store.postAccountingTransaction(tx(
      'interest-1', TransactionKind.cardInterestOrFee, 500,
      destination: 'card-test')), isTrue);

    expect(await balance('bank-test'), 190000);
    expect(await balance('card-test'), 15500);
    final totals = await store.accountingTotals();
    expect(totals.spendingCents, 25500);
    expect(totals.incomeCents, 0);
  });

  test('multi-wallet transfers do not count as spending; fee does', () async {
    await store.postAccountingTransaction(tx(
      'bank-to-wallet', TransactionKind.internalTransfer, 100000,
      source: 'bank-test', destination: 'wallet-test'));
    await store.postAccountingTransaction(tx(
      'wallet-to-wallet', TransactionKind.internalTransfer, 60000,
      source: 'wallet-test', destination: 'wallet-two'));
    await store.postAccountingTransaction(tx(
      'external-payment', TransactionKind.expense, 40000, source: 'wallet-two'));
    await store.postAccountingTransaction(tx(
      'transfer-fee', TransactionKind.bankFee, 500, source: 'bank-test'));

    expect(await balance('bank-test'), 99500);
    expect(await balance('wallet-test'), 40000);
    expect(await balance('wallet-two'), 20000);
    expect((await store.accountingTotals()).spendingCents, 40500);
  });

  test('loans received and repayments are balance-sheet events, not income', () async {
    await store.postAccountingTransaction(tx(
      'loan-received', TransactionKind.loanReceived, 50000,
      source: 'loan-payable-test', destination: 'bank-test'));
    await store.postAccountingTransaction(tx(
      'loan-repayment', TransactionKind.loanRepaymentMade, 10000,
      source: 'bank-test', destination: 'loan-payable-test'));

    expect(await balance('bank-test'), 240000);
    expect(await balance('loan-payable-test'), 40000);
    expect((await store.accountingTotals()).incomeCents, 0);
    expect((await store.accountingTotals()).spendingCents, 0);
  });

  test('transactions before the opening balance date do not alter the current balance', () async {
    await store.saveAccountingAccount(
      id: 'later-start-bank',
      kind: AccountKind.bank,
      name: 'Bank tracked from later date',
      openingBalanceCents: 100000,
      openingDate: '2030-01-10',
    );
    await store.postAccountingTransaction(tx(
      'historic-expense-before-opening',
      TransactionKind.expense,
      5000,
      source: 'later-start-bank',
      date: '2030-01-05',
    ));
    expect(await balance('later-start-bank'), 100000);
    expect((await store.accountingTotals()).spendingCents, 5000);
  });

  test('payment channel is stored separately from the selected funding account', () async {
    await store.postAccountingTransaction(tx(
      'qr-expense', TransactionKind.expense, 1250,
      source: 'bank-test', channel: 'qr'));
    final rows = await store.accountingTransactions();
    expect(rows.single['payment_channel'], 'qr');
    expect(rows.single['source_account_id'], 'bank-test');
  });

  test('replaying a transaction ID never applies its balance changes twice', () async {
    final event = tx('once-only', TransactionKind.expense, 2500, source: 'bank-test');
    expect(await store.postAccountingTransaction(event), isTrue);
    expect(await store.postAccountingTransaction(event), isFalse);
    expect(await balance('bank-test'), 197500);
    expect((await store.accountingTransactions()).length, 1);
    expect((await store.accountingTotals()).spendingCents, 2500);
  });

  test('shared contributions and refunds reduce only their linked original spending', () async {
    await store.postAccountingTransaction(tx(
      'shared-meal-original', TransactionKind.expense, 30000, source: 'bank-test'));
    await store.postAccountingTransaction(tx(
      'shared-meal-contribution', TransactionKind.sharedExpenseContribution, 10000,
      destination: 'bank-test', related: 'shared-meal-original'));
    expect((await store.accountingTotals()).spendingCents, 20000);
    expect(await balance('bank-test'), 180000);
    await expectLater(
      store.postAccountingTransaction(tx(
        'shared-meal-overage', TransactionKind.sharedExpenseContribution, 25000,
        destination: 'bank-test', related: 'shared-meal-original')),
      throwsArgumentError,
    );

    await store.postAccountingTransaction(tx(
      'card-purchase-refund-original', TransactionKind.cardPurchase, 25000,
      source: 'card-test'));
    await store.postAccountingTransaction(tx(
      'card-purchase-refund', TransactionKind.cardRefund, 5000,
      destination: 'card-test', related: 'card-purchase-refund-original'));
    expect(await balance('card-test'), 20000);
    expect((await store.accountingTotals()).spendingCents, 40000);
  });

  test('gift receipts increase the account balance but not recorded income', () async {
    await store.postAccountingTransaction(tx(
      'synthetic-gift', TransactionKind.giftReceived, 15000, destination: 'bank-test'));
    expect(await balance('bank-test'), 215000);
    expect((await store.accountingTotals()).incomeCents, 0);
    expect((await store.accountingTotals()).spendingCents, 0);
  });

  test('statement evidence reconciles card payment when card statement arrives first', () async {
    await database.update('financial_accounts', {'outstanding_cents': 10000},
      where: 'id = ?', whereArgs: ['card-test']);
    final card = StatementObservation(
      id: 'synthetic-card-line-first',
      accountId: 'card-test',
      accountKind: StatementAccountKind.creditCard,
      direction: StatementDirection.credit,
      amountCents: 10000,
      date: '2030-01-02',
      description: 'Payment received',
      reference: 'SYN-REF-01',
    );
    final bank = StatementObservation(
      id: 'synthetic-bank-line-second',
      accountId: 'bank-test',
      accountKind: StatementAccountKind.bankOrWallet,
      direction: StatementDirection.debit,
      amountCents: 10000,
      date: '2030-01-03',
      description: 'Credit card payment',
      reference: 'SYN-REF-01',
    );
    expect(await store.importStatementObservations([card]), 0);
    expect(await store.importStatementObservations([bank]), 1);
    expect(await balance('bank-test'), 190000);
    expect(await balance('card-test'), 0);
    expect((await store.accountingTotals()).spendingCents, 0);
    expect(await store.importStatementObservations([card, bank]), 0);
    expect((await store.accountingTransactions()).length, 1);
  });

  test('statement evidence reconciles card payment when bank statement arrives first', () async {
    await database.update('financial_accounts', {'outstanding_cents': 10000},
      where: 'id = ?', whereArgs: ['card-test']);
    final bank = StatementObservation(
      id: 'synthetic-bank-line-first',
      accountId: 'bank-test',
      accountKind: StatementAccountKind.bankOrWallet,
      direction: StatementDirection.debit,
      amountCents: 10000,
      date: '2030-01-03',
      description: 'Credit card payment',
      reference: 'SYN-REF-02',
    );
    final card = StatementObservation(
      id: 'synthetic-card-line-second',
      accountId: 'card-test',
      accountKind: StatementAccountKind.creditCard,
      direction: StatementDirection.credit,
      amountCents: 10000,
      date: '2030-01-02',
      description: 'Payment received',
      reference: 'SYN-REF-02',
    );
    expect(await store.importStatementObservations([bank]), 0);
    expect(await store.importStatementObservations([card]), 1);
    expect(await balance('bank-test'), 190000);
    expect(await balance('card-test'), 0);
    expect((await store.accountingTotals()).spendingCents, 0);
  });

  test('statement lines with only amount and date are left unmatched', () async {
    final bank = StatementObservation(
      id: 'synthetic-bank-no-ref',
      accountId: 'bank-test',
      accountKind: StatementAccountKind.bankOrWallet,
      direction: StatementDirection.debit,
      amountCents: 10000,
      date: '2030-01-03',
      description: 'Payment',
    );
    final card = StatementObservation(
      id: 'synthetic-card-no-ref',
      accountId: 'card-test',
      accountKind: StatementAccountKind.creditCard,
      direction: StatementDirection.credit,
      amountCents: 10000,
      date: '2030-01-03',
      description: 'Payment received',
    );
    await store.importStatementObservations([bank, card]);
    expect(await store.unmatchedAccountingStatementLines(), hasLength(2));
    expect(await store.accountingTransactions(), isEmpty);
  });

  test('accounting schema migration can safely run more than once', () async {
    await Store.addAccountingTables(database);
    await Store.addAccountingTables(database);
    final tables = await database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name LIKE 'accounting_%'");
    expect(tables.map((r) => r['name']).toSet(),
      {'accounting_accounts', 'accounting_transactions', 'accounting_statement_lines', 'accounting_card_payment_pairs'});
  });
}
