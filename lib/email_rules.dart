import 'dart:convert';

import 'email.dart';
import 'email_file.dart';
import 'email_templates.dart';
import 'entry.dart';
import 'store.dart';

/// Which senders the user trusts, and how to read their emails. A rule is only
/// the words that stand before a value, never program code.
class SenderRule {
  const SenderRule({required this.amountLabel, this.dateLabel = '', this.moneyIn = false, this.shop = ''});

  final String amountLabel;
  final String dateLabel;
  final bool moneyIn;
  final String shop;

  factory SenderRule.fromJson(Map<String, Object?> json) => SenderRule(
        amountLabel: '${json['amountLabel'] ?? ''}',
        dateLabel: '${json['dateLabel'] ?? ''}',
        moneyIn: json['moneyIn'] == true,
        shop: '${json['shop'] ?? ''}',
      );

  Map<String, Object?> toJson() =>
      {'amountLabel': amountLabel, 'dateLabel': dateLabel, 'moneyIn': moneyIn, 'shop': shop};
}

const approved = 'approved';
const rejected = 'rejected';

class SenderChoices {
  SenderChoices({Map<String, String>? status, Map<String, SenderRule>? rules})
      : status = status ?? {},
        rules = rules ?? {};

  /// Sender address to [approved] or [rejected]. Missing means not decided.
  final Map<String, String> status;

  /// Only rules the user has accepted.
  final Map<String, SenderRule> rules;

  factory SenderChoices.decode(String text) {
    final json = jsonDecode(text) as Map<String, Object?>;
    return SenderChoices(
      status: (json['status'] as Map).cast<String, String>(),
      rules: {
        for (final e in (json['rules'] as Map).entries)
          e.key as String: SenderRule.fromJson((e.value as Map).cast<String, Object?>())
      },
    );
  }

  String encode() => jsonEncode({
        'status': status,
        'rules': {for (final e in rules.entries) e.key: e.value.toJson()}
      });

  static Future<SenderChoices> load(Store store) async {
    try {
      final text = await store.readEncryptedPrivateSetting('email-sender-choices');
      return text == null ? SenderChoices() : SenderChoices.decode(text);
    } catch (_) {
      // A missing or unreadable preference must not prevent receipt review.
      // Corrupt ciphertext is never treated as trusted sender approval.
      return SenderChoices();
    }
  }

  Future<void> save(Store store) =>
      store.writeEncryptedPrivateSetting('email-sender-choices', encode());
}

const _monthNames = [
  'jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
];

DateTime? _real(int year, int month, int day) {
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return date.isAfter(DateTime.now().add(const Duration(days: 1))) ? null : date;
}

/// The date at the start of [text]. 05/03/2026 is read as 5 March.
DateTime? _dateAt(String text) {
  var m = RegExp(r'^\W{0,3}(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})').firstMatch(text);
  if (m != null) return _real(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  m = RegExp(r'^\W{0,3}(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})').firstMatch(text);
  if (m != null) return _real(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
  int month(String name) => _monthNames.indexOf(name.substring(0, 3).toLowerCase()) + 1;
  m = RegExp(r'^\W{0,3}(\d{1,2})[ -]([A-Za-z]{3,9})[ ,-]+(\d{4})').firstMatch(text);
  if (m != null && month(m[2]!) > 0) return _real(int.parse(m[3]!), month(m[2]!), int.parse(m[1]!));
  m = RegExp(r'^\W{0,3}([A-Za-z]{3,9}) (\d{1,2}),? (\d{4})').firstMatch(text);
  if (m != null && month(m[1]!) > 0) return _real(int.parse(m[3]!), month(m[1]!), int.parse(m[2]!));
  return null;
}

/// The money record in [message], or null when the rule does not fit it for
/// certain. It never guesses.
Receipt? applyRule(SenderRule rule, EmailMessage message) {
  final label = rule.amountLabel.trim().replaceAll(RegExp(r'\s+'), ' ');
  final dateLabel = rule.dateLabel.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (label.isEmpty || label.length > 40 || dateLabel.length > 40 ||
      rule.shop.length > 80 || message.id.isEmpty || !message.verified) return null;
  final body = '${message.subject}\n${message.text}'.replaceAll(RegExp(r'[|*]'), ' ').replaceAll(RegExp(r'\s+'), ' ');
  final amounts = <int>{};
  for (final m in RegExp(
          '${RegExp.escape(label)}\\s*[:\\-]?\\s*(?:LKR|Rs\\.?)?\\s*([\\d,]+(?:\\.\\d{1,2})?)',
          caseSensitive: false)
      .allMatches(body)) {
    final cents = parseCents(m[1]!);
    if (cents != null && cents > 0) amounts.add(cents);
  }
  // Two different amounts after the same words: the rule is not clear enough.
  if (amounts.length != 1) return null;
  DateTime? date;
  if (dateLabel.isNotEmpty) {
    final at = body.toLowerCase().indexOf(dateLabel.toLowerCase());
    if (at >= 0) {
      date = _dateAt(body.substring(at + dateLabel.length).trimLeft());
    }
  }
  // Never substitute Gmail's received timestamp for the transaction date.
  // A missing or unreadable date goes to manual review instead of being misdated.
  if (date == null) return null;
  final kind = rule.moneyIn
      ? ReceiptKind.spend
      : classifyEmailReceiptKind(message.text, payee: message.from + ' ' + rule.shop);
  final category = rule.moneyIn
      ? 'Other income'
      : kind == ReceiptKind.cardRepayment
          ? 'Card repayment'
          : kind == ReceiptKind.loanRepayment
              ? 'Loan or lease payment'
              : kind == ReceiptKind.bankPayment
                  ? 'Bank payment'
                  : 'Other';
  return Receipt(
    id: 'email-msg-${message.id}',
    amountCents: amounts.single,
    date: date,
    shop: rule.shop.trim().isEmpty ? message.from : rule.shop.trim(),
    category: category,
    kind: kind,
    moneyIn: rule.moneyIn,
  );
}

/// What a file holds once the user's choices are applied.
class SortedEmail {
  final receipts = <FileReceipt>[];
  final documents = <EmailMessage>[];
  final analyses = <String, EmailTemplateMatch>{};

  /// Approved senders' emails that no rule reads: the user types the amount.
  final manual = <EmailMessage>[];

  /// New senders waiting for a decision, with how many emails each sent.
  final waiting = <String, int>{};
}

SortedEmail sortEmail(EmailFile file, SenderChoices choices) {
  final sorted = SortedEmail();
  final seenReceiptIds = <String>{};

  for (final item in file.receipts) {
    final id = item.receipt.id;
    final sender = item.sender.isNotEmpty
        ? item.sender
        : id.startsWith('email-pickme-')
            ? pickMeSender
            : id.startsWith('email-ipay-')
                ? iPaySender
                : '';
    if (sender.isNotEmpty && choices.status[sender] == rejected) continue;
    sorted.receipts.add(item);
    seenReceiptIds.add(id);
  }

  for (final message in file.messages) {
    final status = choices.status[message.from];
    if (status == rejected) continue;

    final analysis = analyzeEmailTemplate(
      sender: message.from,
      subject: message.subject,
      text: message.text,
      sourceId: message.id,
      verified: message.verified,
    );
    final parsed = analysis?.receipt ?? readReceipt(message.text, sender: message.from);
    if (parsed != null) {
      if (seenReceiptIds.add(parsed.id)) {
        sorted.receipts.add(FileReceipt(parsed, verified: message.verified, sender: message.from));
      }
      continue;
    }

    if (analysis != null) {
      sorted.documents.add(message);
      sorted.analyses[message.id] = analysis;
      continue;
    }

    if (message.kind == 'receipt' &&
        (message.from == pickMeSender || message.from == iPaySender)) {
      // Known receipt senders with a changed template or unreadable date go
      // to manual review, not to the sender-approval queue.
      sorted.manual.add(message);
      continue;
    }
    final rule = status == approved ? choices.rules[message.from] : null;
    final receipt = rule == null ? null : applyRule(rule, message);
    if (receipt != null) {
      if (seenReceiptIds.add(receipt.id)) {
        sorted.receipts.add(FileReceipt(receipt, verified: message.verified, sender: message.from));
      }
      continue;
    }

    if (isKnownFinancialEmailSender(message.from)) {
      sorted.manual.add(message);
      continue;
    }
    if (status != approved) {
      sorted.waiting[message.from] = (sorted.waiting[message.from] ?? 0) + 1;
      continue;
    }
    sorted.manual.add(message);
  }

  sorted.receipts.sort((a, b) => b.receipt.date.compareTo(a.receipt.date));
  return sorted;
}
