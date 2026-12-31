import 'entry.dart';

/// Reads receipt emails. Everything here runs on the phone.

enum ReceiptKind {
  /// Money spent on a service or goods.
  spend,

  /// Money moved to a person or another account. It may not be spending.
  transfer,

  /// A bill paid to a bank, but its purpose is not known.
  bankPayment,

  /// A card balance payment; it settles a liability, not a new expense.
  cardRepayment,

  /// A loan or lease instalment; principal and interest need separate treatment.
  loanRepayment,

  /// A gateway acknowledgement that still requires settlement confirmation.
  pendingPayment,
}

/// Classifies payment intent without creating an accounting entry.
ReceiptKind classifyEmailReceiptKind(String value, {String? payee}) {
  final text = value.toLowerCase() + ' ' + (payee ?? '').toLowerCase();
  if (RegExp(r'\b(credit[ -]?card payment|card repayment|card bill payment|payment towards.{0,24}card)\b').hasMatch(text)) {
    return ReceiptKind.cardRepayment;
  }
  if (RegExp(r'\b(loan instalment|loan installment|loan repayment|lease instalment|lease installment|lease repayment|hire purchase payment|monthly instalment|monthly installment)\b').hasMatch(text)) {
    return ReceiptKind.loanRepayment;
  }
  if (RegExp(r'\b(fund transfer|transfer sent|transferred to|money transfer)\b').hasMatch(text)) {
    return ReceiptKind.transfer;
  }
  if (RegExp(r'\b(bank payment|payment to bank|bank loan|credit card|loan account)\b').hasMatch(text)) {
    return ReceiptKind.bankPayment;
  }
  return ReceiptKind.spend;
}

class Receipt {
  Receipt({
    required this.id,
    required this.amountCents,
    required this.date,
    required this.shop,
    required this.category,
    this.kind = ReceiptKind.spend,
    this.cash = false,
    this.moneyIn = false,
  });

  /// The same receipt always gives the same id, so it is never added twice.
  final String id;
  final int amountCents;
  final DateTime date;
  final String shop;
  final String category;
  final ReceiptKind kind;
  final bool cash;

  /// Money received, rather than spent.
  final bool moneyIn;

  Entry toEntry() => Entry(
        id: id,
        isIncome: moneyIn,
        amountCents: amountCents,
        category: category,
        date: formatDate(date),
        note: shop,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
}

bool _isLuhnCardNumber(String value) {
  final digits = value.replaceAll(RegExp(r'\D'), '');
  if (digits.length < 13 || digits.length > 19) return false;
  var sum = 0;
  var doubleDigit = false;
  for (var i = digits.length - 1; i >= 0; i--) {
    var n = int.parse(digits[i]);
    if (doubleDigit) {
      n *= 2;
      if (n > 9) n -= 9;
    }
    sum += n;
    doubleDigit = !doubleDigit;
  }
  return sum % 10 == 0;
}

bool _hasLuhnCardNumber(String text) =>
    RegExp(r'(?<!\d)(?:\d[ -]?){13,19}(?!\d)')
        .allMatches(text)
        .any((m) => _isLuhnCardNumber(m.group(0)!));

/// Redacts identifiers that are not needed for local transaction extraction.
String redactSensitiveEmailIdentifiers(String text) {
  var value = text;
  value = value.replaceAllMapped(
    RegExp(r'\b(?:from\s+)?account\s*(?:number|no\.?|#)?\s*[|:#-]?\s*["\x27]?([\d/ -]{6,24})', caseSensitive: false),
    (m) {
      final digits = m.group(1)!.replaceAll(RegExp(r'\D'), '');
      return digits.length < 6 ? m.group(0)! : 'account ****' + digits.substring(digits.length - 4);
    },
  );
  value = value.replaceAllMapped(
    RegExp(r'\b(?:mobile|phone|contact)\s*(?:number|no\.?)?\s*[|:#-]?\s*["\x27]?(\d{9,12})', caseSensitive: false),
    (m) => 'phone ****' + m.group(1)!.substring(m.group(1)!.length - 4),
  );
  value = value.replaceAllMapped(
    RegExp(r'\b(?:card|credit card|debit card|pan)\s*(?:number|no\.?|#)?\s*[|:#-]?\s*["\x27]?((?:\d[ -]?){13,19})', caseSensitive: false),
    (m) => 'CARD ****' + m.group(1)!.replaceAll(RegExp(r'\D'), '').substring(m.group(1)!.replaceAll(RegExp(r'\D'), '').length - 4),
  );
  value = value.replaceAllMapped(
    RegExp(r'(?<!\d)(?:\d[ -]?){13,19}(?!\d)'),
    (m) => _isLuhnCardNumber(m.group(0)!) 
        ? 'CARD ****' + m.group(0)!.replaceAll(RegExp(r'\D'), '').substring(m.group(0)!.replaceAll(RegExp(r'\D'), '').length - 4)
        : m.group(0)!,
  );
  value = value.replaceAll(
    RegExp(r'\b(?:user|customer|cardholder|account holder)\s+name\s*[|:\-]?\s*[^|\n]+', caseSensitive: false),
    'Name: [redacted]',
  );
  value = value.replaceAll(
    RegExp(r'\b(?:user\s+location|vehicle\s+number|vehicle\s+registration|cashier\s+id|nexus\s+no)\s*[|:\-]?\s*[^|\n]+', caseSensitive: false),
    'Personal detail: [redacted]',
  );
  value = value.replaceAll(
    RegExp(r'[^|\n]*\b(?:password|passphrase)\b[^|\n]*(?:\|\s*[^|\n]*)?', caseSensitive: false),
    '[password instructions removed]',
  );
  value = value.replaceAll(RegExp(r'\bDear\s+[^,\n]+', caseSensitive: false), 'Dear customer');
  value = value.replaceAll(
    RegExp(r'\b(?:service|billing|store|residential)\s+address\s*[|:\-]?\s*[^|\n]+', caseSensitive: false),
    'Address: [redacted]',
  );
  return value;
}

/// Applies sender-specific subject redaction for account numbers that appear
/// in bill subjects without an adjacent "Account Number" label.
String redactSensitiveEmailSubject(String sender, String subject) {
  var value = redactSensitiveEmailIdentifiers(subject);
  final from = sender.trim().toLowerCase();
  if (from == 'noreply@waterboard.lk') {
    value = value.replaceAll(
      RegExp(r'\b\d{1,3}(?:/\d{1,3}){3,5}\b'),
      '****',
    );
  }
  if (from == 'ebill@edl.lk' || from == 'ebill@ceb.lk') {
    value = value.replaceAll(RegExp(r'(?<!\d)\d{10}(?!\d)'), '****');
  }
  return value;
}

/// Reject shared content that looks like a credential or security message.
/// This is a local safety gate; it never logs or stores the original text.
bool isSafeReceiptEmailText(String text) {
  if (text.isEmpty || text.length > 100000) return false;
  final lower = text.toLowerCase();
  final sensitive = RegExp(
    r'\b(otp|one[- ]time( password| code)?|verification( code| number)?|security( code| token)?|authentication code|passcode|password\s*(?:is|:)|passphrase\s*(?:is|:)|password reset|reset password|cvv|cvc|pin( number| code)?)\b',
  );
  if (sensitive.hasMatch(lower)) return false;
  if (RegExp(
    r'\b(card|credit card|account|a/c|acct)\s*(number|no\.?|#|ending)\b',
  ).hasMatch(lower) ||
      RegExp(
        r'\b(a/c|acct|account)\s*[:#-]\s*\d{6,}\b',
      ).hasMatch(lower) ||
      RegExp(
        r'\b(account|card)\s+(?:is\s+)?\d{6,}\b',
      ).hasMatch(lower)) {
    return false;
  }
  // IBANs and bank account identifiers can appear without the words
  // "account number"; reject labelled international account identifiers.
  if (RegExp(r'\b(iban|swift\s+account|bank\s+account\s+id)\b').hasMatch(lower)) {
    return false;
  }
  // Reject an unlabelled full card number as well. Receipt IDs in the
  // supported templates are shorter and remain eligible for parsing.
  if (RegExp(r'(?<!\d)(?:\d[ -]?){13,19}(?!\d)').hasMatch(text)) {
    return false;
  }
  return true;
}

/// The only addresses whose mail is trusted as a receipt.
const pickMeSender = 'support@pickme.lk';
const iPaySender = 'noreply@ipayglobal.ai';

const _months = [
  'january', 'february', 'march', 'april', 'may', 'june', 'july',
  'august', 'september', 'october', 'november', 'december',
];

final _tripId = RegExp(r'Trip ID\s*-\s*(\d+)', caseSensitive: false);
final _transactionId = RegExp(r'Transaction ID\s*:?\s*(\d+)', caseSensitive: false);

/// The receipt in this email, or null if it is not one that can be read for
/// certain. [sender] is given for real mail; pasted text has none.
Receipt? readReceipt(String text, {String? sender}) {
  if (!isSafeReceiptEmailText(text)) return null;
  final body = text.replaceAll(RegExp(r'[|*]'), ' ').replaceAll(RegExp(r'\s+'), ' ');
  final from = sender?.trim().toLowerCase();
  final trips = _tripId.allMatches(body).map((m) => m.group(1)!).toSet();
  final payments = _transactionId.allMatches(body).map((m) => m.group(1)!).toSet();
  // Two receipts in one text would mix up amounts and dates.
  if (trips.length + payments.length != 1) return null;
  if (trips.length == 1) {
    if (from != null && from != pickMeSender) return null;
    return _pickMe(body, trips.single);
  }
  if (from != null && from != iPaySender) return null;
  return _iPay(body, payments.single);
}

int? _amountAfter(String body, String label) {
  final m = RegExp('$label\\s*:?\\s*(?:LKR|Rs\\.?)\\s*([\\d,]+(?:\\.\\d{1,2})?)', caseSensitive: false)
      .firstMatch(body);
  final cents = m == null ? null : parseCents(m.group(1)!);
  return cents == null || cents <= 0 ? null : cents;
}

DateTime? _date(int year, int month, int day) {
  final text = formatDate(DateTime(year, month, day));
  final asked = '$year-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
  if (text != asked || DateTime(year, month, day).isAfter(DateTime.now().add(const Duration(days: 1)))) {
    return null;
  }
  return DateTime(year, month, day);
}

Receipt? _pickMe(String body, String trip) {
  if (!body.toLowerCase().contains('pickme')) return null;
  final cents = _amountAfter(body, 'Paid Amount');
  final m = RegExp('(${_months.join('|')})\\s+(\\d{1,2}),\\s*(\\d{4})', caseSensitive: false)
      .firstMatch(body);
  if (cents == null || m == null) return null;
  final date = _date(int.parse(m.group(3)!), _months.indexOf(m.group(1)!.toLowerCase()) + 1,
      int.parse(m.group(2)!));
  if (date == null) return null;
  final delivery = RegExp(r'\bFLASH\b').hasMatch(body);
  return Receipt(
    id: 'email-pickme-$trip',
    amountCents: cents,
    date: date,
    shop: delivery ? 'PickMe delivery' : 'PickMe ride',
    category: 'Transport',
    cash: RegExp(r'Paid Amount.{0,30}?\bCash\b', caseSensitive: false).hasMatch(body),
  );
}

Receipt? _iPay(String body, String transaction) {
  if (!body.toLowerCase().contains('ipay')) return null;
  if (!RegExp(r'Status\s*:?\s*SUCCESS\b').hasMatch(body)) return null;
  final m = RegExp(r'Transaction Date\s*:?\s*(\d{4})-(\d{2})-(\d{2})').firstMatch(body);
  final type = RegExp(r'Type\s*:?\s*(Fund Transfer|Utility Bill Payment)').firstMatch(body)?.group(1);
  final to = RegExp(r'\bTo\s*:?\s+(.+?)\s+Remarks\b').firstMatch(body)?.group(1)?.trim();
  // The amount stands alone above the date.
  final amount = RegExp(r'(?:LKR|Rs\.?)\s*([\d,]+(?:\.\d{1,2})?)\s*Transaction Date').firstMatch(body);
  final cents = amount == null ? null : parseCents(amount.group(1)!);
  if (m == null || type == null || to == null || cents == null || cents <= 0) return null;
  final date = _date(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
  if (date == null) return null;
  final detectedKind = classifyEmailReceiptKind(body, payee: to);
  final kind = type == 'Fund Transfer'
      ? ReceiptKind.transfer
      : detectedKind != ReceiptKind.spend
          ? detectedKind
          : RegExp(r'\bbank\b', caseSensitive: false).hasMatch(to)
              ? ReceiptKind.bankPayment
              : ReceiptKind.spend;
  final phone = RegExp('broadband|fixedline|mobitel|dialog|hutch|airtel|telecom', caseSensitive: false);
  final utility = RegExp('electricity|water', caseSensitive: false);
  return Receipt(
    id: 'email-ipay-$transaction',
    amountCents: cents,
    date: date,
    shop: 'iPay: $to',
    category: kind == ReceiptKind.cardRepayment
        ? 'Card repayment'
        : kind == ReceiptKind.loanRepayment
            ? 'Loan or lease payment'
            : kind == ReceiptKind.bankPayment
                ? 'Bank payment'
                : phone.hasMatch(to)
            ? 'Phone and internet'
            : utility.hasMatch(to)
                ? 'Utilities'
                : 'Other',
    kind: kind,
  );
}
