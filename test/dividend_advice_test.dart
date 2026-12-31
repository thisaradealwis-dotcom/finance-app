import 'package:finance_app/dividend_advice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses Ceylinco warrant gross, AIT, net and payment date', () {
    const text = '''
Ceylinco Holdings PLC (PQ24)
DATE 27.05.2025
NO. OF SHARES 1
Final Dividend of Rs. 51 /- per Share for the year ended 31.12.2024
TOTAL DIVIDEND (3+6) 51.00 0.00 51.00 7
DETAILS OF THE DIVIDEND PAID VIA ELECTRONIC FUND TRANSFER
Name of the Bank COMMERCIAL BANK
''';
    final advice = parseDividendAdvice(text)!;
    expect(advice.issuer, 'Ceylinco Holdings PLC');
    expect(advice.paymentDate, DateTime(2025, 5, 27));
    expect(advice.currency, 'LKR');
    expect(advice.shareCount, 1);
    expect(advice.perShareCents, 5100);
    expect(advice.grossCents, 5100);
    expect(advice.taxCents, 0);
    expect(advice.netCents, 5100);
    expect(advice.paymentMethod, 'Bank transfer');
    expect(advice.bank, 'COMMERCIAL BANK');
  });

  test('parses Deutsche advice with value date, bank reference and net payment', () {
    const text = '''
JKH Dividend
Date: 18-11-2026
Bank Reference: 26111800197GN00026
Value Date: 18-11-2026
Payment amount: 15.00
Payment currency: LKR
INTERIM Dividend of Rs.0.10 per share for the year ending 2027 Mar 31
dividend on the 150 shares held by you.
TOTAL (3) + (6) | 15.00 | 0.00 | 15.00 | 7
''';
    final advice = parseDividendAdvice(text)!;
    expect(advice.issuer, 'John Keells Holdings PLC');
    expect(advice.paymentDate, DateTime(2026, 11, 18));
    expect(advice.shareCount, 150);
    expect(advice.perShareCents, 10);
    expect(advice.bankReference, '26111800197GN00026');
    expect(advice.grossCents, 1500);
    expect(advice.taxCents, 0);
    expect(advice.netCents, 1500);
  });

  test('rejects a dividend entitlement without actual net payment details', () {
    const text = '''
SAMPLE PLC
INTERIM DIVIDEND OF RS. 1.00 PER SHARE
Record Date: 2026/10/12
''';
    expect(parseDividendAdvice(text), isNull);
  });

  test('rejects conflicting payment amount and net dividend', () {
    const text = '''
John Keells Holdings PLC
Date: 18-11-2026
Payment amount: 16.00
Payment currency: LKR
TOTAL (3) + (6) | 15.00 | 0.00 | 15.00 | 7
''';
    expect(parseDividendAdvice(text), isNull);
  });

  test('does not parse unrelated documents or non-LKR payments', () {
    expect(parseDividendAdvice('Monthly electricity statement Total Due 100.00'), isNull);
    const foreign = '''
SAMPLE PLC Dividend Warrant
Date: 18-11-2026
Payment currency: USD
TOTAL (3) + (6) | 15.00 | 0.00 | 15.00 | 7
''';
    expect(parseDividendAdvice(foreign), isNull);
  });
}
