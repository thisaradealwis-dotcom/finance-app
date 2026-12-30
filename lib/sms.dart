import 'due.dart';
import 'entry.dart';

/// Reads money messages. Everything here runs on the phone.
class Sms {
  Sms(this.sender, this.body, this.date, {this.sourceId});

  /// Non-null when captured by the background worker; used to resolve its queue item.
  final String? sourceId;
  final String sender;
  final String body;
  final DateTime date;
}

/// A broad, conservative classification used to decide whether a message can
/// be parsed automatically or must remain in the user's review list.
enum SmsKind {
  purchase,
  billPayment,
  incomingTransfer,
  outgoingTransfer,
  refundOrReversal,
  cardRepayment,
  loanRepayment,
  billNotice,
  security,
  promotion,
  unknown,
}

String smsKindLabel(SmsKind kind) {
  switch (kind) {
    case SmsKind.purchase:
      return 'Purchase';
    case SmsKind.billPayment:
      return 'Bill payment';
    case SmsKind.incomingTransfer:
      return 'Money received — review';
    case SmsKind.outgoingTransfer:
      return 'Transfer sent — review';
    case SmsKind.refundOrReversal:
      return 'Refund or reversal — review';
    case SmsKind.cardRepayment:
      return 'Card repayment — review';
    case SmsKind.loanRepayment:
      return 'Loan or lease repayment — review';
    case SmsKind.billNotice:
      return 'Bill notice';
    case SmsKind.security:
      return 'Security message — excluded';
    case SmsKind.promotion:
      return 'Promotion — excluded';
    case SmsKind.unknown:
      return 'Unrecognised — review';
  }
}

final _refund = RegExp(
  r'\b(refund(?:ed)?|revers(?:al|ed)|voided|chargeback|credited back)\b',
  caseSensitive: false,
);
final _cardRepayment = RegExp(
  r'\b(credit card payment|card repayment|payment towards.{0,20}card|card bill payment)\b',
  caseSensitive: false,
);
final _loanRepayment = RegExp(
  r'\b(loan instalment|loan installment|loan repayment|lease instalment|lease installment|lease repayment|hire purchase payment|monthly instalment|monthly installment)\b',
  caseSensitive: false,
);
final _incomingTransfer = RegExp(
  r'\b(credited to your account|salary credited|deposit of|funds received|transfer received|received a transfer)\b',
  caseSensitive: false,
);
final _outgoingTransfer = RegExp(
  r'\b(funds transferred|transfer sent|you transferred|transferred to|sent to account|debit transfer)\b',
  caseSensitive: false,
);
final _billNotice = RegExp(
  r'\b(minimum due|total outstanding|due date|total due|statement balance)\b',
  caseSensitive: false,
);
final _promotion = RegExp(
  r'\b(promo(?:tion)?|special offer|limited.?time offer|discount voucher|win a prize|subscribe now)\b',
  caseSensitive: false,
);

/// Classifies message intent conservatively. Ambiguous financial messages are
/// deliberately sent to review instead of being booked as expenses.
SmsKind classifySms(Sms sms) {
  final body = sms.body;
  if (_otp.hasMatch(body)) return SmsKind.security;
  if (_refund.hasMatch(body)) return SmsKind.refundOrReversal;

  // A bank's own payment layout wins over words found elsewhere in the message.
  final sender = sms.sender.toUpperCase();
  if (sender.contains('SAMPCC') && RegExp(r'\bAuth Pmt\b', caseSensitive: false).hasMatch(body)) {
    return SmsKind.purchase;
  }
  if (sender.contains('EDL') &&
      RegExp(r'Payment of\s*(?:LKR|Rs\.?)', caseSensitive: false).hasMatch(body)) {
    return SmsKind.billPayment;
  }

  if (_cardRepayment.hasMatch(body)) return SmsKind.cardRepayment;
  if (_loanRepayment.hasMatch(body)) return SmsKind.loanRepayment;
  if (_incomingTransfer.hasMatch(body)) return SmsKind.incomingTransfer;
  if (_outgoingTransfer.hasMatch(body)) return SmsKind.outgoingTransfer;
  if (_billNotice.hasMatch(body)) return SmsKind.billNotice;
  if (_promotion.hasMatch(body)) return SmsKind.promotion;

  return SmsKind.unknown;
}


/// Stable, privacy-preserving template fingerprint. Variable amounts, dates,
/// times, long numeric references and URLs are removed before hashing. This
/// identifies message layouts, not individual transactions.
String smsTemplateFingerprint(Sms sms) {
  var template = sms.body.toLowerCase();
  template = template.replaceAll(RegExp(r'https?://\S+'), ' [url] ');
  template = template.replaceAll(
    RegExp(r'\b(?:lkr|rs\.?)\s*[\d,]+(?:\.\d{1,2})?', caseSensitive: false),
    ' [amount] ',
  );
  template = template.replaceAll(RegExp(r'\b\d{1,4}[./-]\d{1,2}[./-]\d{2,4}\b'), ' [date] ');
  template = template.replaceAll(RegExp(r'\b\d{1,2}:\d{2}(?::\d{2})?\b'), ' [time] ');
  template = template.replaceAll(RegExp(r'\b\d{4,}\b'), ' [number] ');
  template = template.replaceAll(RegExp(r'\s+'), ' ').trim();
  return _hash('${sms.sender.trim().toUpperCase()}|$template');
}

/// A card or loan payment detected from a message. It is deliberately
/// not convertible to an expense: it must be matched to the liability first.
class LiabilityPayment {
  const LiabilityPayment({
    required this.sms,
    required this.kind,
    required this.amountCents,
  });

  final Sms sms;
  final SmsKind kind;
  final int amountCents;

  /// Stable, content-derived key for duplicate-safe liability matching.
  String get fingerprint =>
      '${sms.date.millisecondsSinceEpoch}-${_hash('${sms.sender}|${sms.body}')}';

  String get id => 'sms-liability-$fingerprint';
}

/// Returns a liability payment only when the message has exactly one distinct
/// currency amount. Messages containing both payment and balance amounts are
/// left for manual review rather than guessing which amount was paid.
LiabilityPayment? readLiabilityPayment(Sms sms, {SmsKind? classifiedKind}) {
  final kind = classifiedKind ?? classifySms(sms);
  if (kind != SmsKind.cardRepayment && kind != SmsKind.loanRepayment) return null;
  if (_otp.hasMatch(sms.body) ||
      sms.date.isAfter(DateTime.now().add(const Duration(days: 1)))) {
    return null;
  }
  final amounts = <int>{};
  for (final match in _money.allMatches(sms.body)) {
    final raw = match.group(0) ?? '';
    final parsed = RegExp(r'[\d,]+(?:\.\d{1,2})?').firstMatch(raw);
    if (parsed == null) continue;
    final cents = parseCents(parsed.group(0)!);
    if (cents != null && cents > 0) amounts.add(cents);
  }
  if (amounts.length != 1) return null;
  return LiabilityPayment(sms: sms, kind: kind, amountCents: amounts.single);
}

/// A payment that has already happened, waiting for the user to confirm it.
class Payment {
  Payment(this.sms, this.amountCents, this.shop, this.category);

  final Sms sms;
  final int amountCents;
  final String shop;
  final String category;

  /// The same message always gives the same id, so it is never added twice.
  String get id => 'sms-${sms.date.millisecondsSinceEpoch}-${_hash('${sms.sender}|${sms.body}')}';

  Entry toEntry() => Entry(
        id: id,
        isIncome: false,
        amountCents: amountCents,
        category: category,
        date: formatDate(sms.date),
        note: shop,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
}

final _otp = RegExp(
  r'\b(otp|one[\s-]?time(?: password| code)?|verification code|authentication code|'
  r'passcode|security code|pin(?: code)?|transaction password|login code|'
  r'do not share|never share|do not disclose|to approve|approve this transaction|'
  r'use the code|enter the code)\b',
  caseSensitive: false,
);
final _money = RegExp(r'(\bLKR|\bRs(?![a-z])\.?)\s*[\d,]+(\.\d+)?', caseSensitive: false);
final _amountOrNumber = RegExp(
  r'((?:\bLKR|\bRs(?![a-z])\.?)\s*[\d,]+(?:\.\d+)?)|[\dXx*#][\dXx*#\-/]{2,}\d',
  caseSensitive: false,
);
final _link = RegExp(r'https?://\S+');

/// True for a message from a named sender that mentions money and is not an OTP.
/// Messages from ordinary phone numbers are left out.
bool isMoneyMessage(String sender, String body) =>
    RegExp(r'[A-Za-z]').hasMatch(sender) &&
    _money.hasMatch(body) &&
    !_otp.hasMatch(body);

/// Hides links and card, account and reference numbers, but keeps amounts.
String mask(String body) {
  var safe = body.replaceAll(_link, '[link]');
  // Preserve currency amounts while masking long identifiers and numeric codes.
  final amounts = <String>[];
  safe = safe.replaceAllMapped(_amountOrNumber, (match) {
    final amount = match.group(1);
    if (amount != null) {
      amounts.add(amount);
      return '§AMOUNT${amounts.length - 1}§';
    }
    return 'XXXX';
  });
  safe = safe.replaceAll(
    RegExp(r'(?<![A-Za-z])\d{4,}(?![A-Za-z])'),
    'XXXX',
  );
  for (var i = 0; i < amounts.length; i++) {
    safe = safe.replaceAll('§AMOUNT$i§', amounts[i]);
  }
  return safe;
}

const _amount = r'(?:LKR|Rs\.?)\s*([\d,]+(?:\.\d{1,2})?)';
final _sampathCard = RegExp('Auth Pmt $_amount\\s+at\\s+(.+?)\\s+Avl Bal', dotAll: true);
final _electricity = RegExp('Payment of $_amount received from');
final _cardBill = RegExp(
  'Billing Summary of Credit Card.*?Total Outstanding Amount - $_amount'
  '.*?Minimum Due - $_amount.*?Due Date - (\\d{2})\\.(\\d{2})\\.(\\d{4})',
  dotAll: true,
);
final _waterBill = RegExp('Total Due\\s*:\\s*$_amount');

/// The payment in this message, or null if no rule matches.
/// Only recognised purchases and utility bill payments can be booked here.
/// Transfers, refunds and card repayments must be reviewed separately.
Payment? readPayment(Sms sms) {
  if (_otp.hasMatch(sms.body) ||
      sms.date.isAfter(DateTime.now().add(const Duration(days: 1)))) {
    return null;
  }
  final kind = classifySms(sms);
  if (kind != SmsKind.purchase && kind != SmsKind.billPayment) return null;

  final sender = sms.sender.toUpperCase();
  if (sender.contains('SAMPCC')) {
    final m = _sampathCard.firstMatch(sms.body);
    final cents = m == null ? null : parseCents(m.group(1)!);
    if (cents == null || cents <= 0) return null;
    final shop = m!.group(2)!.replaceAll('~', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (shop.isEmpty) return null;
    return Payment(sms, cents, shop, guessCategory(shop));
  }
  if (sender.contains('EDL')) {
    final m = _electricity.firstMatch(sms.body);
    final cents = m == null ? null : parseCents(m.group(1)!);
    if (cents == null || cents <= 0) return null;
    return Payment(sms, cents, 'Electricity bill', 'Utilities');
  }
  return null;
}

/// The amount due in this message, or null if no rule matches.
Due? readDue(Sms sms) {
  if (_otp.hasMatch(sms.body) ||
      sms.date.isAfter(DateTime.now().add(const Duration(days: 1)))) {
    return null;
  }
  final sender = sms.sender.toUpperCase();
  if (sender.contains('COMBANK')) {
    final m = _cardBill.firstMatch(sms.body);
    if (m == null) return null;
    final total = parseCents(m.group(1)!);
    final minimum = parseCents(m.group(2)!);
    final date = '${m.group(5)}-${m.group(4)}-${m.group(3)}';
    if (total == null || total <= 0 || minimum == null || minimum < 0 ||
        minimum > total || !isValidEntryDate(date)) {
      return null;
    }
    return _due('ComBank card', total, DateTime.parse(date), minimum);
  }
  if (sender.contains('NWSDB')) {
    final m = _waterBill.firstMatch(sms.body);
    final total = m == null ? null : parseCents(m.group(1)!);
    if (total == null || total <= 0) return null;
    final d = sms.date;
    return _due('Water bill', total, DateTime(d.year, d.month, d.day + 14));
  }
  return null;
}

/// The same bill always gets the same id, so a paid one stays paid.
Due _due(String title, int cents, DateTime date, [int? minimum]) => Due(
      id: 'due-$title-${formatDate(date)}',
      title: title,
      amountCents: cents,
      date: date,
      minimumCents: minimum,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );

/// True if a payment may already be recorded: the same amount within a day.
/// Two SMS payments to the same shop are two real purchases.
bool looksRepeated(int cents, DateTime date, String shop, List<Entry> existing) {
  final day = DateTime.parse(formatDate(date));
  return existing.any((e) =>
      !e.isIncome &&
      e.amountCents == cents &&
      !(e.id.startsWith('sms-') && e.note == shop) &&
      DateTime.parse(e.date).difference(day).inDays.abs() <= 1);
}

String guessCategory(String shop) {
  final s = shop.toLowerCase();
  bool has(String words) => RegExp(words).hasMatch(s);
  if (has('interest charge|overlimit|over limit|annual fee|late payment|charges|stamp duty|wtax')) {
    return 'Bank charges and interest';
  }
  // Health first: a pharmacy can have "super" in its name.
  if (has('pharma|hospital|medic|health')) return 'Health';
  if (has('keells|cargil|food|super|arpico|bakery|restaurant|pizz')) return 'Food';
  if (has('fuel|filling|ceypetco|petrol|uber|pickme')) return 'Transport';
  if (has('ceylon ele|national wa|electricity|water board')) return 'Utilities';
  if (has('mobitel|dialog|hutch|airtel|telecom')) return 'Phone and internet';
  return 'Other';
}

/// Up to [perSender] messages from each sender, so every format is shown.
List<Sms> samples(List<Sms> messages, {int perSender = 3, int limit = 15}) {
  if (perSender <= 0 || limit <= 0) return [];
  final seen = <String, int>{};
  final picked = <Sms>[];
  for (final m in messages) {
    final count = seen[m.sender] ?? 0;
    if (count >= perSender) continue;
    seen[m.sender] = count + 1;
    picked.add(m);
    if (picked.length == limit) break;
  }
  return picked;
}

/// Stable FNV-1a hash. Do not change this algorithm: existing imported SMS
/// transaction IDs depend on it, and changing it would re-import old messages.
String _hash(String text) {
  var h = 0x811c9dc5;
  for (final unit in text.codeUnits) {
    h = ((h ^ unit) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16);
}
