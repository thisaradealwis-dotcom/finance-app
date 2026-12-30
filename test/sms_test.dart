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
    expect(classifySms(sms('SAMPCCTXN',
        'Cr Crd no..0000 Auth Pmt LKR 1,234.56 at SAMPLE Avl Bal LKR 5,000.00')),
        SmsKind.purchase);
  });

  test('template fingerprints ignore changing amounts and account numbers', () {
    final a = sms('BANK', 'Purchase LKR 1,200.00 at SHOP card 12345678 on 25/12/2026');
    final b = sms('BANK', 'Purchase LKR 9,500.00 at SHOP card 87654321 on 26/12/2026');
    expect(smsTemplateFingerprint(a), smsTemplateFingerprint(b));
  });

  test('gives two equal purchases different ids', () {
    String body(String bal) => 'Cr Crd no..0000 Auth Pmt LKR 250.00 at SAMPLE Avl Bal LKR $bal';
    expect(readPayment(sms('SAMPCCTXN', body('900.00')))!.id,
        isNot(readPayment(sms('SAMPCCTXN', body('650.00')))!.id));
  });

  test('a footer does not turn a card purchase into something else', () {
    final p = readPayment(sms('SAMPCCTXN',
        'Cr Crd no..0000 Auth Pmt LKR 100.00 at SAMPLE Avl Bal LKR 5.00 Total Outstanding LKR 9.00 Special offer inside'));
    expect(p!.amountCents, 10000);
  });

  test('reads an electricity payment', () {
    final p = readPayment(sms('EDL e-Bill', 'Payment of Rs. 111.22 received from Bank to EDL'))!;
    expect(p.amountCents, 11122);
    expect(p.category, 'Utilities');
    expect(classifySms(sms('EDL e-Bill', 'Payment of Rs. 111.22 received from Bank to EDL')),
        SmsKind.billPayment);
  });

  test('reads card and water bills as amounts to pay', () {
    final card = readDue(sms('COMBANK',
        'Billing Summary of Credit Card Ending 0000 : Billing Date - 01.01.2030 , Total Outstanding Amount - Rs. 1000.00 , Minimum Due - Rs. 100.00 , Due Date - 21.01.2030 ,'))!;
    expect(card.amountCents, 100000);
    expect(card.minimumCents, 10000);
    expect(card.date, DateTime(2030, 1, 21));
    expect(classifySms(sms('COMBANK',
        'Billing Summary of Credit Card Ending 0000 : Total Outstanding Amount - Rs. 1000.00 , Minimum Due - Rs. 100.00 , Due Date - 21.01.2030')),
        SmsKind.billNotice);
    final water = readDue(sms('NWSDB Bill', 'Monthly Charges : Rs. 500.00\nTotal Due : Rs. 480.00'))!;
    expect(water.amountCents, 48000);
  });

  test('classifies transfers, refunds and card repayments for review', () {
    final incoming = sms('BANK', 'LKR 5,000.00 credited to your account');
    final outgoing = sms('BANK', 'You transferred LKR 2,000.00 to account 0000');
    final refund = sms('BANK', 'Refund of LKR 500.00 has been processed');
    final repayment = sms('BANK', 'Credit card payment of LKR 1,000.00 received');
    final loan = sms('BANK', 'Monthly loan instalment of LKR 12,500.00 has been debited');
    expect(classifySms(incoming), SmsKind.incomingTransfer);
    expect(classifySms(outgoing), SmsKind.outgoingTransfer);
    expect(classifySms(refund), SmsKind.refundOrReversal);
    expect(classifySms(repayment), SmsKind.cardRepayment);
    expect(classifySms(loan), SmsKind.loanRepayment);
    for (final item in [incoming, outgoing, refund, repayment, loan]) {
      expect(readPayment(item), isNull);
    }
  });

  test('extracts one unambiguous card or loan repayment amount for liability matching', () {
    final card = readLiabilityPayment(sms('BANK', 'Credit card payment of LKR 1,250.00 received'))!;
    expect(card.kind, SmsKind.cardRepayment);
    expect(card.amountCents, 125000);
    final loan = readLiabilityPayment(sms('BANK', 'Monthly loan instalment of Rs. 12,500.00 debited'))!;
    expect(loan.kind, SmsKind.loanRepayment);
    expect(loan.amountCents, 1250000);
    expect(readLiabilityPayment(sms('BANK',
        'Loan repayment of LKR 12,500.00. Remaining balance LKR 450,000.00')), isNull);
    expect(readLiabilityPayment(sms('BANK', 'Purchase LKR 1,250.00 at SHOP')), isNull);
  });

  test('unknown and promotional messages are never auto-booked', () {
    final unknown = sms('BANK', 'Your account activity is LKR 750.00. Ref 0000');
    final promo = sms('BANK', 'Special offer: save 20% on purchases above LKR 1,000');
    expect(classifySms(unknown), SmsKind.unknown);
    expect(classifySms(promo), SmsKind.promotion);
    expect(readPayment(unknown), isNull);
    expect(readPayment(promo), isNull);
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
  test('liability payment fingerprints are stable and unique per SMS', () {
    final first = readLiabilityPayment(
      sms('BANK', 'Credit card payment of LKR 1,250.00 received'),
    )!;
    final same = readLiabilityPayment(
      sms('BANK', 'Credit card payment of LKR 1,250.00 received'),
    )!;
    final different = readLiabilityPayment(
      sms('BANK', 'Credit card payment of LKR 1,300.00 received'),
    )!;
    expect(first.fingerprint, same.fingerprint);
    expect(first.id, same.id);
    expect(first.fingerprint, isNot(different.fingerprint));
    expect(first.id, startsWith('sms-liability-'));
  });

}
