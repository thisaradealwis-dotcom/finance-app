import 'package:finance_app/sms.dart';
import 'package:flutter_test/flutter_test.dart';

// Every amount, number and name here is made up.
Sms sms(String sender, String body) => Sms(sender, body, DateTime(2026, 12, 25, 10));

void main() {
  test('reads a card purchase', () {
    final p = readPayment(sms('SAMPCCTXN',
        'Cr Crd no..0000 Auth Pmt LKR 1,234.56 at SAMPLE~SUPER~TOWN Avl Bal LKR 5,000.00 Enq Call 000'))!;
    expect(p.amountCents, 123456);
    expect(p.shop, 'SAMPLE SUPER TOWN');
    expect(p.category, 'Food');
  });

  test('gives two equal purchases different ids', () {
    String body(String bal) => 'Cr Crd no..0000 Auth Pmt LKR 250.00 at SAMPLE Avl Bal LKR $bal';
    expect(readPayment(sms('SAMPCCTXN', body('900.00')))!.id,
        isNot(readPayment(sms('SAMPCCTXN', body('650.00')))!.id));
  });

  test('reads an electricity payment', () {
    final p = readPayment(sms('EDL e-Bill', 'Payment of Rs. 111.22 received from Bank to EDL'))!;
    expect(p.amountCents, 11122);
    expect(p.category, 'Utilities');
  });

  test('reads card and water bills as amounts to pay', () {
    final card = readDue(sms('COMBANK',
        'Billing Summary of Credit Card Ending 0000 : Billing Date - 01.01.2030 , Total Outstanding Amount - Rs. 1000.00 , Minimum Due - Rs. 100.00 , Due Date - 21.01.2030 ,'))!;
    expect(card.amountCents, 100000);
    expect(card.minimumCents, 10000);
    expect(card.date, DateTime(2030, 1, 21));
    final water = readDue(sms('NWSDB Bill', 'Monthly Charges : Rs. 500.00\nTotal Due : Rs. 480.00'))!;
    expect(water.amountCents, 48000);
  });

  test('never records approvals, offers or balance warnings', () {
    const attempt = 'Transfer LKR 10.00 attempted. Please use code 0000 to approve. Do NOT share this number';
    expect(isMoneyMessage('COMBANK', attempt), isFalse);
    expect(readPayment(sms('COMBANK', attempt)), isNull);
    expect(readPayment(sms('HNBPROMO', '0% on transactions above LKR 1,000')), isNull);
    expect(readPayment(sms('MOBILE', 'Your account balance is Rs.0.00.')), isNull);
  });

  test('hides numbers and links but keeps amounts', () {
    expect(
      mask('LKR 1,000.00 card XXXX0000 A/C 11/22/333 https://example.com/?key=abc Rs25,000'),
      'LKR 1,000.00 card XXXX A/C XXXX [link] Rs25,000',
    );
  });
}
