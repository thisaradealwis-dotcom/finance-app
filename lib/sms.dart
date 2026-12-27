import 'due.dart';
import 'entry.dart';

/// Reads money messages. Everything here runs on the phone.
class Sms {
  Sms(this.sender, this.body, this.date);

  final String sender;
  final String body;
  final DateTime date;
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
  r'\b(otp|one[\s-]?time|verification code|passcode|security code|pin|do not share|to approve)\b',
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
String mask(String body) => body
    .replaceAll(_link, '[link]')
    .replaceAllMapped(_amountOrNumber, (m) => m.group(1) ?? 'XXXX');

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
Payment? readPayment(Sms sms) {
  if (_otp.hasMatch(sms.body) || sms.date.isAfter(DateTime.now().add(const Duration(days: 1)))) {
    return null;
  }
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
