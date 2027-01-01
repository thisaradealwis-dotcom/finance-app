/// Deterministic, local accounting rules for multi-account transactions.
///
/// Account balances use their natural sign: assets are positive, while
/// credit-card and loan liabilities are positive amounts owed. This module
/// contains no I/O and never infers a payment purpose from amount alone.
enum AccountKind { bank, wallet, cash, creditCard, loanReceivable, loanPayable }

class LedgerAccount {
  const LedgerAccount({
    required this.id,
    required this.name,
    required this.kind,
    this.openingBalanceCents = 0,
    this.balanceCents = 0,
    this.openingDate = '1970-01-01',
  });

  final String id;
  final String name;
  final AccountKind kind;
  final int openingBalanceCents;
  final int balanceCents;
  final String openingDate;
}

enum TransactionKind {
  expense,
  income,
  cardPurchase,
  cardPayment,
  internalTransfer,
  bankFee,
  cardInterestOrFee,
  refundToBank,
  cardRefund,
  loanGiven,
  loanReceived,
  loanRepaymentReceived,
  loanRepaymentMade,
  giftReceived,
  giftGiven,
  sharedExpenseContribution,
  unclassifiedReceipt,
  unclassifiedPayment,
}

class LedgerTransaction {
  const LedgerTransaction({
    required this.id,
    required this.kind,
    required this.amountCents,
    required this.date,
    this.sourceAccountId,
    this.destinationAccountId,
    this.category = '',
    this.counterparty = '',
    this.note = '',
    this.paymentChannel = '',
    this.relatedTransactionId,
  });

  final String id;
  final TransactionKind kind;
  final int amountCents;
  final String date;
  final String? sourceAccountId;
  final String? destinationAccountId;
  final String category;
  final String counterparty;
  final String note;
  final String paymentChannel;
  /// Original expense/payment being refunded or shared.
  final String? relatedTransactionId;
}

class AccountDelta {
  const AccountDelta(this.accountId, this.balanceDeltaCents);
  final String accountId;
  final int balanceDeltaCents;
}

class AccountingResult {
  const AccountingResult({
    required this.accountDeltas,
    this.spendingDeltaCents = 0,
    this.incomeDeltaCents = 0,
  });

  final List<AccountDelta> accountDeltas;
  final int spendingDeltaCents;
  final int incomeDeltaCents;
}

/// Validates and translates one business event into balance and reporting
/// effects. Callers persist the transaction and all deltas atomically.
class AccountingRules {
  static AccountingResult evaluate(
    LedgerTransaction transaction,
    Map<String, LedgerAccount> accounts,
  ) {
    if (transaction.id.trim().isEmpty ||
        transaction.amountCents <= 0 ||
        !_validDate(transaction.date)) {
      throw ArgumentError('Transaction ID, positive amount and valid date are required');
    }

    LedgerAccount require(String? id, Set<AccountKind> kinds, String role) {
      final account = id == null ? null : accounts[id];
      if (account == null || !kinds.contains(account.kind)) {
        throw ArgumentError('A valid $role account is required');
      }
      return account;
    }

    AccountDelta delta(LedgerAccount account, int cents) =>
        AccountDelta(account.id, cents);
    final amount = transaction.amountCents;
    if ({TransactionKind.refundToBank, TransactionKind.cardRefund,
      TransactionKind.sharedExpenseContribution}.contains(transaction.kind) &&
        (transaction.relatedTransactionId == null ||
         transaction.relatedTransactionId!.trim().isEmpty)) {
      throw ArgumentError('A related original transaction is required');
    }
    final assetKinds = {AccountKind.bank, AccountKind.wallet, AccountKind.cash};
    final cardKinds = {AccountKind.creditCard};
    final receivableKinds = {AccountKind.loanReceivable};
    final payableKinds = {AccountKind.loanPayable};

    switch (transaction.kind) {
      case TransactionKind.expense:
        return AccountingResult(
          accountDeltas: [delta(require(transaction.sourceAccountId, assetKinds, 'funding'), -amount)],
          spendingDeltaCents: amount,
        );
      case TransactionKind.income:
        return AccountingResult(
          accountDeltas: [delta(require(transaction.destinationAccountId, assetKinds, 'receiving'), amount)],
          incomeDeltaCents: amount,
        );
      case TransactionKind.giftReceived:
        return AccountingResult(
          accountDeltas: [delta(require(transaction.destinationAccountId, assetKinds, 'receiving'), amount)],
        );
      case TransactionKind.cardPurchase:
        return AccountingResult(
          accountDeltas: [delta(require(transaction.sourceAccountId, cardKinds, 'credit-card'), amount)],
          spendingDeltaCents: amount,
        );
      case TransactionKind.cardPayment:
        return AccountingResult(accountDeltas: [
          delta(require(transaction.sourceAccountId, assetKinds, 'paying'), -amount),
          delta(require(transaction.destinationAccountId, cardKinds, 'credit-card'), -amount),
        ]);
      case TransactionKind.internalTransfer:
        final source = require(transaction.sourceAccountId, assetKinds, 'source');
        final destination = require(transaction.destinationAccountId, assetKinds, 'destination');
        if (source.id == destination.id) throw ArgumentError('Transfer accounts must be different');
        return AccountingResult(accountDeltas: [
          delta(source, -amount),
          delta(destination, amount),
        ]);
      case TransactionKind.bankFee:
        return AccountingResult(
          accountDeltas: [delta(require(transaction.sourceAccountId, assetKinds, 'paying'), -amount)],
          spendingDeltaCents: amount,
        );
      case TransactionKind.cardInterestOrFee:
        return AccountingResult(
          accountDeltas: [delta(require(transaction.destinationAccountId, cardKinds, 'credit-card'), amount)],
          spendingDeltaCents: amount,
        );
      case TransactionKind.refundToBank:
        return AccountingResult(
          accountDeltas: [delta(require(transaction.destinationAccountId, assetKinds, 'refund destination'), amount)],
          spendingDeltaCents: -amount,
        );
      case TransactionKind.cardRefund:
        return AccountingResult(
          accountDeltas: [delta(require(transaction.destinationAccountId, cardKinds, 'credit-card'), -amount)],
          spendingDeltaCents: -amount,
        );
      case TransactionKind.loanGiven:
        return AccountingResult(accountDeltas: [
          delta(require(transaction.sourceAccountId, assetKinds, 'funding'), -amount),
          delta(require(transaction.destinationAccountId, receivableKinds, 'loan receivable'), amount),
        ]);
      case TransactionKind.loanReceived:
        return AccountingResult(accountDeltas: [
          delta(require(transaction.destinationAccountId, assetKinds, 'receiving'), amount),
          delta(require(transaction.sourceAccountId, payableKinds, 'loan payable'), amount),
        ]);
      case TransactionKind.loanRepaymentReceived:
        return AccountingResult(accountDeltas: [
          delta(require(transaction.destinationAccountId, assetKinds, 'receiving'), amount),
          delta(require(transaction.sourceAccountId, receivableKinds, 'loan receivable'), -amount),
        ]);
      case TransactionKind.loanRepaymentMade:
        return AccountingResult(accountDeltas: [
          delta(require(transaction.sourceAccountId, assetKinds, 'paying'), -amount),
          delta(require(transaction.destinationAccountId, payableKinds, 'loan payable'), -amount),
        ]);
      case TransactionKind.giftGiven:
        return AccountingResult(
          accountDeltas: [delta(require(transaction.sourceAccountId, assetKinds, 'paying'), -amount)],
          spendingDeltaCents: amount,
        );
      case TransactionKind.sharedExpenseContribution:
        return AccountingResult(
          accountDeltas: [delta(require(transaction.destinationAccountId, assetKinds, 'receiving'), amount)],
          spendingDeltaCents: -amount,
        );
      case TransactionKind.unclassifiedReceipt:
        return AccountingResult(
          accountDeltas: [delta(require(transaction.destinationAccountId, assetKinds, 'receiving'), amount)],
        );
      case TransactionKind.unclassifiedPayment:
        return AccountingResult(
          accountDeltas: [delta(require(transaction.sourceAccountId, assetKinds, 'paying'), -amount)],
        );
    }
  }

  static bool _validDate(String value) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    if (m == null) return false;
    final year = int.parse(m[1]!);
    final month = int.parse(m[2]!);
    final day = int.parse(m[3]!);
    final d = DateTime(year, month, day);
    return d.year == year && d.month == month && d.day == day;
  }
}

enum StatementDirection { debit, credit }
enum StatementAccountKind { bankOrWallet, creditCard }
enum StatementClassification { pendingReview, cardPayment, duplicate }

class StatementObservation {
  const StatementObservation({
    required this.id,
    required this.accountId,
    required this.accountKind,
    required this.direction,
    required this.amountCents,
    required this.date,
    required this.description,
    this.reference = '',
    this.relatedAccountId,
  });

  final String id;
  final String accountId;
  final StatementAccountKind accountKind;
  final StatementDirection direction;
  final int amountCents;
  final String date;
  final String description;
  final String reference;
  final String? relatedAccountId;
}

class StatementImportResult {
  const StatementImportResult({
    required this.added,
    required this.duplicates,
    required this.cardPaymentPairs,
    required this.cardPaymentTransactions,
  });

  final int added;
  final int duplicates;
  final List<({String bankLineId, String cardLineId, int amountCents})> cardPaymentPairs;
  final List<LedgerTransaction> cardPaymentTransactions;
}

/// Idempotent in-memory reconciliation core. Production persistence must store
/// observation IDs, pair decisions and generated transactions in one database
/// transaction. Automatic card-payment pairing requires an exact non-empty
/// reference, matching amount/date, and opposite bank/card directions.
class StatementReconciler {
  final Map<String, StatementObservation> _observations = {};
  final Set<String> _pairedBankLines = {};
  final Set<String> _pairedCardLines = {};

  /// Observations not yet paired as a card payment remain available for review.
  List<StatementObservation> get unpairedObservations => _observations.values
      .where((line) => !_pairedBankLines.contains(line.id) &&
          !_pairedCardLines.contains(line.id))
      .toList(growable: false);

  StatementImportResult import(List<StatementObservation> incoming) {
    var added = 0;
    var duplicates = 0;
    for (final line in incoming) {
      if (line.id.trim().isEmpty || line.accountId.trim().isEmpty ||
          line.amountCents <= 0 || !_validDate(line.date)) {
        throw ArgumentError('Invalid statement observation');
      }
      if (_observations.containsKey(line.id)) {
        duplicates++;
      } else {
        _observations[line.id] = line;
        added++;
      }
    }

    final pairs = <({String bankLineId, String cardLineId, int amountCents})>[];
    final transactions = <LedgerTransaction>[];
    final banks = _observations.values.where((l) =>
        l.accountKind == StatementAccountKind.bankOrWallet &&
        l.direction == StatementDirection.debit &&
        !_pairedBankLines.contains(l.id) &&
        l.reference.trim().isNotEmpty);
    final cards = _observations.values.where((l) =>
        l.accountKind == StatementAccountKind.creditCard &&
        l.direction == StatementDirection.credit &&
        !_pairedCardLines.contains(l.id) &&
        l.reference.trim().isNotEmpty &&
        RegExp(r'^payment\b', caseSensitive: false).hasMatch(l.description.trim()));
    for (final bank in banks) {
      final matches = cards.where((card) =>
          card.reference.trim() == bank.reference.trim() &&
          card.amountCents == bank.amountCents &&
          _withinThreeDays(bank.date, card.date) &&
          (bank.relatedAccountId == null || bank.relatedAccountId == card.accountId) &&
          (card.relatedAccountId == null || card.relatedAccountId == bank.accountId)).toList();
      if (matches.length != 1) continue;
      final card = matches.single;
      if (_pairedCardLines.contains(card.id)) continue;
      _pairedBankLines.add(bank.id);
      _pairedCardLines.add(card.id);
      pairs.add((bankLineId: bank.id, cardLineId: card.id, amountCents: bank.amountCents));
      transactions.add(LedgerTransaction(
        id: 'card-payment-${bank.id}-${card.id}',
        kind: TransactionKind.cardPayment,
        amountCents: bank.amountCents,
        date: bank.date,
        sourceAccountId: bank.accountId,
        destinationAccountId: card.accountId,
        note: 'Card payment reconciled from both statements',
      ));
    }
    return StatementImportResult(
      added: added,
      duplicates: duplicates,
      cardPaymentPairs: pairs,
      cardPaymentTransactions: transactions,
    );
  }

  static bool _validDate(String value) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    if (m == null) return false;
    final year = int.parse(m[1]!);
    final month = int.parse(m[2]!);
    final day = int.parse(m[3]!);
    final d = DateTime(year, month, day);
    return d.year == year && d.month == month && d.day == day;
  }

  static bool _withinThreeDays(String a, String b) =>
      DateTime.parse(a).difference(DateTime.parse(b)).inDays.abs() <= 3;
}
