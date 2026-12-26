/// Picks out money messages and hides sensitive numbers.
class Sms {
  Sms(this.sender, this.body, this.date);

  final String sender;
  final String body;
  final DateTime date;
}

final _otp = RegExp(
  r'\b(otp|one[\s-]?time|verification code|passcode|security code|pin)\b',
  caseSensitive: false,
);
final _money = RegExp(r'(\bLKR|\bRs\b\.?)\s*[\d,]+(\.\d+)?', caseSensitive: false);
final _amountOrNumber = RegExp(
  r'((?:\bLKR|\bRs\b\.?)\s*[\d,]+(?:\.\d+)?)|[\dXx*#][\dXx*#\-]{2,}\d',
  caseSensitive: false,
);

/// True for a message from a named sender that mentions money and is not an OTP.
/// Messages from ordinary phone numbers are left out.
bool isMoneyMessage(String sender, String body) =>
    RegExp(r'[A-Za-z]').hasMatch(sender) &&
    _money.hasMatch(body) &&
    !_otp.hasMatch(body);

/// Replaces card, account and reference numbers, but keeps amounts.
String mask(String body) =>
    body.replaceAllMapped(_amountOrNumber, (m) => m.group(1) ?? 'XXXX');

/// Up to [perSender] messages from each sender, so every format is shown.
List<Sms> samples(List<Sms> messages, {int perSender = 3, int limit = 15}) {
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
