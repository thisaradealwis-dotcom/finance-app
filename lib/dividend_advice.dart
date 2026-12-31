import 'entry.dart';

/// Financial fields extracted from a dividend payment advice or warrant PDF.
/// Personal identifiers (name, address, account number, NIC and TIN) are
/// deliberately not represented in this model.
class DividendAdvice {
  const DividendAdvice({
    required this.issuer,
    required this.paymentDate,
    required this.currency,
    required this.grossCents,
    required this.taxCents,
    required this.netCents,
    this.bankReference,
    this.shareCount,
    this.perShareCents,
    this.paymentMethod,
    this.bank,
  });

  final String issuer;
  final DateTime paymentDate;
  final String currency;
  final int grossCents;
  final int taxCents;
  final int netCents;
  final String? bankReference;
  final int? shareCount;
  final int? perShareCents;
  final String? paymentMethod;
  final String? bank;
}

DateTime? _adviceDate(String value) {
  final s = value.trim();
  var m = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})').firstMatch(s);
  if (m != null) {
    final d = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    return d.year == int.parse(m[1]!) && d.month == int.parse(m[2]!) && d.day == int.parse(m[3]!) ? d : null;
  }
  m = RegExp(r'^(\d{1,2})[-./](\d{1,2})[-./](\d{4})').firstMatch(s);
  if (m != null) {
    final d = DateTime(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
    return d.year == int.parse(m[3]!) && d.month == int.parse(m[2]!) && d.day == int.parse(m[1]!) ? d : null;
  }
  return null;
}

String? _labelValue(String text, String label) {
  final m = RegExp(
    RegExp.escape(label) + r'\s*[:|]?\s*([^\r\n|]+)',
    caseSensitive: false,
  ).firstMatch(text);
  return m?.group(1)?.trim();
}

int? _labelMoney(String text, String label) {
  final value = _labelValue(text, label);
  if (value == null) return null;
  final m = RegExp(r'([\d,]+\.\d{2})').firstMatch(value);
  return m == null ? null : parseCents(m.group(1)!);
}

/// Parses known dividend warrant/advice PDFs locally. Returns null rather than
/// guessing if the issuer, payment date, currency or net amount is ambiguous.
DividendAdvice? parseDividendAdvice(String text) {
  if (text.isEmpty || text.length > 200000) return null;
  if (!RegExp(r'\b(dividend|warrant)\b', caseSensitive: false).hasMatch(text)) {
    return null;
  }

  final dateText = RegExp(r'^\s*Value Date\s*[:|]?\s*((?:\d{1,2}[-./]\d{1,2}[-./]\d{4}|\d{4}[-/]\d{1,2}[-/]\d{1,2}))', caseSensitive: false, multiLine: true).firstMatch(text)?.group(1) ??
      RegExp(r'^\s*DATE\s*[:|]?\s*((?:\d{1,2}[-./]\d{1,2}[-./]\d{4}|\d{4}[-/]\d{1,2}[-/]\d{1,2}))', caseSensitive: false, multiLine: true).firstMatch(text)?.group(1) ??
      RegExp(r'^\s*Date\s*[:|]?\s*((?:\d{1,2}[-./]\d{1,2}[-./]\d{4}|\d{4}[-/]\d{1,2}[-/]\d{1,2}))', caseSensitive: false, multiLine: true).firstMatch(text)?.group(1);
  if (dateText == null) return null;
  final date = _adviceDate(dateText);
  if (date == null || date.isAfter(DateTime.now().add(const Duration(days: 1)))) return null;

  final currency = _labelValue(text, 'Payment currency')?.toUpperCase() ??
      (RegExp(r'\bRs\.?\s*[\d,]', caseSensitive: false).hasMatch(text) ? 'LKR' : null);
  if (currency != 'LKR') return null;

  final total = RegExp(
    r'TOTAL\s+(?:DIVIDEND\s*\(3\s*\+\s*6\)|\(3\)\s*\+\s*\(6\))[\s\S]{0,220}?'
    r'([\d,]+\.\d{2})\s*\|?\s*(?:([\d,]+\.\d{2})|(N/A))\s*\|?\s*([\d,]+\.\d{2})',
    caseSensitive: false,
  ).firstMatch(text);
  if (total == null) return null;
  final gross = parseCents(total.group(1)!);
  final tax = total.group(2) == null ? 0 : parseCents(total.group(2)!);
  final net = parseCents(total.group(4)!);
  if (gross == null || tax == null || net == null || net <= 0 || gross - tax != net) {
    return null;
  }

  final paymentAmount = _labelMoney(text, 'Payment amount');
  if (paymentAmount != null && paymentAmount != net) return null;

  var issuer = '';
  if (RegExp(r'Ceylinco Holdings PLC', caseSensitive: false).hasMatch(text)) {
    issuer = 'Ceylinco Holdings PLC';
  } else if (RegExp(r'John Keells Holdings PLC|JKH Dividend', caseSensitive: false).hasMatch(text)) {
    issuer = 'John Keells Holdings PLC';
  } else {
    final match = RegExp(r'\b([A-Z][A-Z&.,() /-]{2,55}\s+PLC)\b').firstMatch(text);
    issuer = match?.group(1)?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
  }
  if (issuer.isEmpty) return null;

  final sharesText = _labelValue(text, 'NO. OF SHARES') ??
      RegExp(r'(\d+)\s+shares held by you', caseSensitive: false).firstMatch(text)?.group(1);
  final shares = sharesText == null ? null : int.tryParse(RegExp(r'\d+').firstMatch(sharesText)?.group(0) ?? '');

  final perShareMatch = RegExp(
    r'dividend of\s+Rs\.?\s*([\d,]+(?:\.\d{1,2})?)\s*(?:/-)?\s*per share',
    caseSensitive: false,
  ).firstMatch(text);
  final perShare = perShareMatch == null ? null : parseCents(perShareMatch.group(1)!);

  final bankReference = _labelValue(text, 'Bank Reference');
  final bank = _labelValue(text, 'Name of the Bank');
  final paymentMethod = RegExp(r'electronic fund transfer|SLIPS/RTGS', caseSensitive: false).hasMatch(text)
      ? 'Bank transfer'
      : RegExp(r'Cheque Number', caseSensitive: false).hasMatch(text)
          ? 'Cheque'
          : null;

  return DividendAdvice(
    issuer: issuer,
    paymentDate: date,
    currency: currency,
    grossCents: gross,
    taxCents: tax,
    netCents: net,
    bankReference: bankReference,
    shareCount: shares,
    perShareCents: perShare,
    paymentMethod: paymentMethod,
    bank: bank,
  );
}
