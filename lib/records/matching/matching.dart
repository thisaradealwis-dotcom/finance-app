import '../models/entry.dart';
import '../../inbox/sms/sms.dart';
import '../../inbox/statements/statements.dart';

/// What happened to a statement line.
/// added: a new record was made. matched: it is an existing record.
/// transfer: money moved between own accounts, not income or expense.
/// cancelled: charged and refunded. ignored: left out by the user.
/// ask: only the user can say.
const linkStates = ['added', 'matched', 'transfer', 'cancelled', 'ignored', 'ask'];

/// Remembers a statement line, so it is never handled twice and can be undone.
class Link {
  Link({
    required this.id,
    required this.account,
    required this.date,
    required this.description,
    required this.cents,
    required this.moneyIn,
    this.ref = '',
    required this.status,
    this.entryId = '',
    required this.updatedAt,
  });

  final String id;
  final String account;
  final String date;
  final String description;
  final int cents;
  final bool moneyIn;
  final String ref;
  final String status;

  /// The record this line belongs to, if any.
  final String entryId;
  final int updatedAt;

  bool get isCard => account.endsWith('card');

  Link change(String status, [String entryId = '']) => Link(
        id: id,
        account: account,
        date: date,
        description: description,
        cents: cents,
        moneyIn: moneyIn,
        ref: ref,
        status: status,
        entryId: entryId,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );

  /// A new record for this line. It keeps the line's id, so it cannot repeat.
  Entry toEntry({String? category}) => Entry(
        id: id,
        isIncome: moneyIn,
        amountCents: cents,
        category: category ?? defaultCategory(),
        date: date,
        note: description,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );

  /// The category to offer when nothing better is known.
  String defaultCategory() {
    if (!moneyIn) return guessCategory(description);
    // A credit on a card is money given back, not earnings.
    if (isCard) return 'Refund or cashback';
    return RegExp(r'int\.|interest', caseSensitive: false).hasMatch(description)
        ? 'Interest'
        : 'Other income';
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'account': account,
        'date': date,
        'description': description,
        'amount_cents': cents,
        'money_in': moneyIn ? 1 : 0,
        'ref': ref,
        'status': status,
        'entry_id': entryId,
        'updated_at': updatedAt,
      };

  factory Link.fromMap(Map<String, Object?> m) => Link(
        id: m['id'] as String,
        account: m['account'] as String,
        date: m['date'] as String,
        description: m['description'] as String,
        cents: m['amount_cents'] as int,
        moneyIn: m['money_in'] == 1,
        ref: m['ref'] as String,
        status: m['status'] as String,
        entryId: m['entry_id'] as String,
        updatedAt: m['updated_at'] as int,
      );
}

/// Whether an answer about one line can be used for another like it. A bare
/// "CEFTS" says nothing; a number says where the money went.
bool sameKind(Link a, Link b) =>
    a.account == b.account &&
    a.moneyIn == b.moneyIn &&
    a.description == b.description &&
    RegExp(r'\d').hasMatch(a.description);

/// Whether a statement import already recorded this payment.
bool fromStatement(List<Link> links, int cents, DateTime date) => links.any((l) =>
    l.status == 'added' &&
    !l.moneyIn &&
    l.cents == cents &&
    _days(l.date, formatDate(date)) <= 3);

/// The changes one statement import makes.
class ImportPlan {
  final records = <Entry>[];
  final links = <Link>[];

  /// Earlier lines that this statement turned out to explain.
  final updates = <Link>[];
  /// Previously imported expenses that are now confirmed card repayments.
  final removedRecords = <Entry>[];
  var alreadyKnown = 0;

  int count(String status) => links.where((l) => l.status == status).length;
}

int _days(String a, String b) => DateTime.parse('${a}T00:00:00Z')
    .difference(DateTime.parse('${b}T00:00:00Z'))
    .inDays
    .abs();

Set<String> _words(String s) => s
    .toUpperCase()
    .split(RegExp(r'[^A-Z]+'))
    .where((w) => w.length > 3)
    .toSet();

/// Card statements call a payment to the card "Payment received" or "Payment nnn".
bool _isCardPayment(bool moneyIn, String description) =>
    moneyIn && RegExp(r'^payment\b', caseSensitive: false).hasMatch(description);

/// Normalised issuer aliases for common Sri Lankan card account names.
Set<String> _cardIssuerAliases(String cardAccount) {
  final account = cardAccount.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  if (account.contains('SAMPATH')) return {'SAMPATH'};
  if (account.contains('COMBANK') || account.contains('COMMERCIALBANK')) {
    return {'COMBANK', 'COMMERCIALBANK'};
  }
  if (account.contains('HNB') || account.contains('HATTONNATIONALBANK')) {
    return {'HNB', 'HATTONNATIONALBANK'};
  }
  final issuer = cardAccount
      .toUpperCase()
      .replaceAll(RegExp(r'\b(CREDIT|CARD|ACCOUNT|VISA|MASTERCARD)\b'), ' ')
      .replaceAll(RegExp(r'[^A-Z0-9]+'), ' ')
      .trim();
  return issuer.isEmpty ? <String>{} : {issuer.replaceAll(' ', '')};
}

/// True only when a bank description explicitly identifies this card issuer
/// and contains both a card marker and a payment marker.
bool _bankDescriptionNamesCard(String description, String cardAccount) {
  final text = description.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  final aliases = _cardIssuerAliases(cardAccount);
  final issuerMatches = aliases.any(text.contains);
  final cardMarker = RegExp(r'(CARD|CREDIT|VISA|MASTERCARD)').hasMatch(text);
  final paymentMarker = RegExp(r'(PAYMENT|REPAYMENT|BILLPAY)').hasMatch(text);
  return issuerMatches && cardMarker && paymentMarker;
}

/// Recognises descriptions that clearly identify a utility/service bill,
/// which must not be mistaken for a card repayment solely by amount and date.
bool _isUtilityBillDescription(String description) => RegExp(
      r'\b(WATER|ELECTRICITY|ELECTRIC|CEB|LECO|TELECOM|MOBILE|INTERNET|BROADBAND)\b',
      caseSensitive: false,
    ).hasMatch(description);

/// HNB's bank statement truncates this issuer-specific payment narration.
/// Do not generalise this exception to generic BILL PAYMENT descriptions.
bool _isHnbTruncatedBillPayment(String description, String cardAccount) {
  final isHnb = _cardIssuerAliases(cardAccount).contains('HNB');
  final isKnownNarration = RegExp(
    r'\bMB\s*BILL\s*PMT\s*/\s*CREDIT\s*CARD\s*P\b',
    caseSensitive: false,
  ).hasMatch(description);
  return isHnb && isKnownNarration;
}

/// Recognises the payment wording used by bank statements.
bool _isBillPaymentDescription(String description) => RegExp(
      r'\b(BILL\s*PAY(?:MENT)?|BILLPAY(?:MENT)?|BILLPMT|PAYMENT|REPAYMENT)\b',
      caseSensitive: false,
    ).hasMatch(description);

/// True only when an automatically imported expense is still unchanged.
bool _unchangedImportedExpense(Entry entry, Link link) =>
    !entry.deleted &&
    !entry.isIncome &&
    entry.amountCents == link.cents &&
    entry.date == link.date &&
    entry.note == link.description &&
    entry.category == link.defaultCategory() &&
    entry.taxCents == 0 &&
    entry.billFile.isEmpty &&
    entry.updatedAt <= link.updatedAt + 1;

/// Money leaving a bank account that is certainly spending.
final _clearSpend = RegExp(
    r'charge|fee|tax|schedule fund transfer|bill[- ]?pay|flexiplan',
    caseSensitive: false);
final _clearIncome = RegExp(r'int\.pd|interest', caseSensitive: false);

String _hash(String text) {
  var h = 0x811c9dc5;
  for (final unit in text.codeUnits) {
    h = ((h ^ unit) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16);
}

/// Ids that stay the same when a statement is imported again. A bank reference
/// is used when there is one, so two statements of one account agree.
List<String> lineIds(Statement s) {
  final seen = <String, int>{};
  return [
    for (final l in s.lines)
      () {
        final key = '${s.account}|${l.date}|${l.cents}|${l.moneyIn}|'
            '${l.ref.isEmpty ? l.description.toUpperCase() : l.ref}';
        final n = seen.update(key, (v) => v + 1, ifAbsent: () => 0);
        return 'stm-${_hash(key)}-${l.date.replaceAll('-', '')}-${l.cents}-$n';
      }()
  ];
}

/// Decides what to do with every line. [records] are the records not deleted,
/// [links] the lines handled before. Nothing is saved here.
ImportPlan planImport(Statement s, List<Entry> records, List<Link> links) {
  final plan = ImportPlan();
  final ids = lineIds(s);
  final known = {for (final l in links) l.id};
  final taken = {
    for (final l in links)
      if (l.entryId.isNotEmpty) l.entryId
  };
  final now = DateTime.now().millisecondsSinceEpoch;

  Link link(int i, String status, [String entryId = '']) {
    final l = s.lines[i];
    return Link(
      id: ids[i],
      account: s.account,
      date: l.date,
      description: l.description,
      cents: l.cents,
      moneyIn: l.moneyIn,
      ref: l.ref,
      status: status,
      entryId: entryId,
      updatedAt: now,
    );
  }

  List<Entry> candidates(StatementLine l) => records
      .where((e) =>
          !e.deleted &&
          !e.id.startsWith('stm-') &&
          !taken.contains(e.id) &&
          e.isIncome == l.moneyIn &&
          e.amountCents == l.cents &&
          _days(e.date, l.date) <= 3)
      .toList();

  // Refunds: a card credit that undoes a charge from the same place.
  final cancelled = <int>{};
  if (s.isCard && s.balanced) {
    for (var i = 0; i < s.lines.length; i++) {
      final back = s.lines[i];
      if (known.contains(ids[i]) ||
          !back.moneyIn ||
          _isCardPayment(true, back.description)) {
        continue;
      }
      for (var j = 0; j < s.lines.length; j++) {
        final charge = s.lines[j];
        if (known.contains(ids[j]) ||
            cancelled.contains(j) ||
            charge.moneyIn ||
            charge.cents != back.cents ||
            charge.description.toUpperCase() != back.description.toUpperCase() ||
            candidates(charge).isNotEmpty) {
          continue;
        }
        cancelled.addAll([i, j]);
        break;
      }
    }
  }

  final paired = <String>{};
  bool sameAmountDate(Link other, StatementLine line) =>
      other.cents == line.cents &&
      _days(other.date, line.date) <= 3;
  bool samePayment(Link other, StatementLine line) =>
      !paired.contains(other.id) && sameAmountDate(other, line);

  for (var i = 0; i < s.lines.length; i++) {
    final line = s.lines[i];
    if (known.contains(ids[i])) {
      plan.alreadyKnown++;
      continue;
    }
    // If the statement does not add up, record nothing without the user.
    if (!s.balanced) {
      plan.links.add(link(i, 'ask'));
      continue;
    }
    if (cancelled.contains(i)) {
      plan.links.add(link(i, 'cancelled'));
      continue;
    }
    if (s.isCard && _isCardPayment(line.moneyIn, line.description)) {
      // Never treat a card-side repayment as income or spending. Consider all
      // same-amount/date bank lines so ambiguous descriptions are sent to review.
      final bank = links.where((l) =>
          !l.isCard &&
          !l.moneyIn &&
          samePayment(l, line) &&
          !_isUtilityBillDescription(l.description) &&
          (l.status == 'ask' || l.status == 'added')).toList();
      final clearlyNamed = bank
          .where((l) => _bankDescriptionNamesCard(l.description, s.account))
          .toList();
      // Some issuers truncate bank narrations (for example, HNB
      // "MB BillPmt/Credit Card P"). A single bill-payment candidate in
      // the amount/date window is sufficient contextual evidence, but only
      // when there is exactly one candidate and the card statement itself
      // identifies the repayment. Non-specific iPay/CEFT narrations do not
      // satisfy this rule.
      final uniqueContextualBillPayment = bank.length == 1 &&
          _isHnbTruncatedBillPayment(bank.single.description, s.account);
      var pairedBankId = '';
      if ((clearlyNamed.length == 1 && bank.length == 1) ||
          uniqueContextualBillPayment) {
        final old = bank.single;
        if (old.status == 'ask') {
          paired.add(old.id);
          pairedBankId = old.id;
          plan.updates.add(old.change('transfer', old.entryId));
        } else if (old.entryId == old.id) {
          final imported = records.where((e) => e.id == old.entryId);
          if (imported.length == 1 && _unchangedImportedExpense(imported.single, old)) {
            paired.add(old.id);
            pairedBankId = old.id;
            plan.removedRecords.add(imported.single);
            plan.updates.add(old.change('transfer', old.entryId));
          } else {
            // Keep a changed/missing record intact and ask the user to resolve it.
            plan.updates.add(old.change('ask', old.entryId));
          }
        } else {
          plan.updates.add(old.change('ask', old.entryId));
        }
      } else {
        // An ambiguous or non-unique possible bank counterpart must be reviewed.
        for (final old in bank) {
          if (old.status != 'ask') {
            plan.updates.add(old.change('ask', old.entryId));
          }
        }
      }
      plan.links.add(link(i, 'transfer', pairedBankId));
      continue;
    }

    if (!s.isCard && !line.moneyIn &&
        !_isUtilityBillDescription(line.description)) {
      final matchingCardPayments = links.where((l) =>
          l.isCard &&
          _isCardPayment(l.moneyIn, l.description) &&
          sameAmountDate(l, line) &&
          (l.status == 'ask' || l.status == 'transfer')).toList();
      // entryId records the bank-line id that has already consumed this card
      // repayment. The local paired set also prevents reuse within one import.
      final alreadyPaired = matchingCardPayments.any(
          (l) => l.entryId.isNotEmpty || paired.contains(l.id));
      final possiblePayments = matchingCardPayments
          .where((l) => l.entryId.isEmpty && !paired.contains(l.id))
          .toList();
      final clearlyNamed = possiblePayments
          .where((l) => _bankDescriptionNamesCard(line.description, l.account))
          .toList();
      final sameAmountBankLines = s.lines.where((candidate) =>
          !candidate.moneyIn &&
          candidate.cents == line.cents &&
          _days(candidate.date, line.date) <= 3 &&
          !_isUtilityBillDescription(candidate.description)).length;
      final uniqueContextualBillPayment = possiblePayments.length == 1 &&
          sameAmountBankLines == 1 &&
          _isHnbTruncatedBillPayment(line.description, possiblePayments.single.account);
      if (!alreadyPaired &&
          possiblePayments.length == 1 &&
          (clearlyNamed.length == 1 || uniqueContextualBillPayment)) {
        final cardPayment = possiblePayments.single;
        paired.add(cardPayment.id);
        plan.updates.add(cardPayment.change('transfer', ids[i]));
        plan.links.add(link(i, 'transfer', cardPayment.id));
        continue;
      }
      if (alreadyPaired || matchingCardPayments.isNotEmpty) {
        // A second candidate must be reviewed, never silently treated as another
        // transfer or expense after the card payment has already been consumed.
        plan.links.add(link(i, 'ask'));
        continue;
      }
    }

    final close = candidates(line);
    if (close.isNotEmpty) {
      int score(Entry e) =>
          _days(e.date, line.date) * 2 -
          (_words(e.note).intersection(_words(line.description)).isEmpty ? 0 : 3);
      close.sort((a, b) => score(a).compareTo(score(b)));
      final best = close.first;
      final tied = close.where((e) => score(e) == score(best));
      final sameShop = tied.map((e) => e.note).toSet().length == 1;
      if (score(best) <= 2 && sameShop) {
        taken.add(best.id);
        plan.links.add(link(i, 'matched', best.id));
      } else {
        plan.links.add(link(i, 'ask'));
      }
      continue;
    }

    // On a bank account a bare transfer may be spending, income or neither.
    final billPayment = _isBillPaymentDescription(line.description);
    final explicitlyCardRelated = RegExp(
      r'\b(card|credit|visa|mastercard)\b',
      caseSensitive: false,
    ).hasMatch(line.description);
    final clear = s.isCard ||
        (line.moneyIn
            ? _clearIncome.hasMatch(line.description)
            : _clearSpend.hasMatch(line.description) &&
                (!billPayment || explicitlyCardRelated ||
                    _isUtilityBillDescription(line.description)));
    if (!clear) {
      final asked = link(i, 'ask');
      final answers = links
          .where((l) =>
              sameKind(l, asked) &&
              (l.status == 'transfer' || (l.status == 'added' && l.entryId == l.id)))
          .toList();
      final statuses = answers.map((l) => l.status).toSet();
      if (statuses.length != 1) {
        plan.links.add(asked);
      } else if (statuses.first == 'transfer') {
        plan.links.add(link(i, 'transfer'));
      } else {
        final old = records.where((e) => e.id == answers.last.entryId);
        if (old.isEmpty) {
          plan.links.add(asked);
        } else {
          final added = link(i, 'added', ids[i]);
          plan.links.add(added);
          plan.records.add(added.toEntry(category: old.first.category));
        }
      }
      continue;
    }
    // A shop keeps the category the user gave it before.
    final before = records.where((e) =>
        !e.deleted && e.isIncome == line.moneyIn && e.note == line.description);
    final added = link(i, 'added', ids[i]);
    plan.links.add(added);
    plan.records
        .add(added.toEntry(category: before.isEmpty ? null : before.first.category));
  }
  return plan;
}
