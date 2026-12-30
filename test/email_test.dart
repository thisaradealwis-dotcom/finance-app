import 'package:finance_app/email.dart';
import 'package:flutter_test/flutter_test.dart';

// Every amount, number and name here is made up.
const trip = '''
 PickMe Trip Receipt
| | Trip ID - 1000000001 |
| March 5, 2026 |
| RIDES |
| Estimated Fare | LKR 200.00 |
| Actual Fare | LKR 250.00 |
| Total Trip Fare | LKR 250.00 |
| Paid Amount | LKR 240.50 |
| | Cash | LKR 240.50 |
''';

String iPay({String type = 'Fund Transfer', String to = 'A SAMPLE PERSON', String status = 'SUCCESS'}) => '''
iPay Email
| *Rs. 1,500.00* |
| Transaction Date | 2026-03-05 09:00:00 |
| Transaction ID | 12345678 |
| Type | $type |
| To | $to |
| Remarks | N/A |
| Status | $status |
| www.ipay.lk |''';

void main() {
  test('reads a PickMe receipt, using the amount actually paid', () {
    final r = readReceipt(trip, sender: pickMeSender)!;
    expect(r.id, 'email-pickme-1000000001');
    expect(r.amountCents, 24050);
    expect(r.toEntry().date, '2026-03-05');
    expect(r.category, 'Transport');
    expect(r.shop, 'PickMe ride');
    expect(r.cash, isTrue);
  });

  test('reads the same text when pasted without table marks', () {
    final r = readReceipt(trip.replaceAll('|', ''))!;
    expect(r.amountCents, 24050);
    expect(r.id, 'email-pickme-1000000001');
  });

  test('tells transfers and bank payments apart from spending', () {
    expect(readReceipt(iPay())!.kind, ReceiptKind.transfer);
    expect(readReceipt(iPay(type: 'Utility Bill Payment', to: 'Sample Bank'))!.kind,
        ReceiptKind.bankPayment);
    expect(readReceipt(iPay(type: 'Utility Bill Payment', to: 'ComBank Credit Card Payment'))!.kind,
        ReceiptKind.cardRepayment);
    expect(readReceipt(iPay(type: 'Utility Bill Payment', to: 'Sample Bank Loan Instalment'))!.kind,
        ReceiptKind.loanRepayment);
    final bill = readReceipt(iPay(type: 'Utility Bill Payment', to: 'Fixedline / Fixed Broadband'))!;
    expect(bill.kind, ReceiptKind.spend);
    expect(bill.category, 'Phone and internet');
    expect(bill.amountCents, 150000);
  });

  test('rejects security-sensitive content before parsing', () {
    expect(isSafeReceiptEmailText('Your OTP is 123456'), isFalse);
    expect(isSafeReceiptEmailText('Your verification code is 123456'), isFalse);
    expect(isSafeReceiptEmailText('Your account number is 123456789'), isFalse);
    expect(isSafeReceiptEmailText('Your CVV is 123'), isFalse);
    expect(isSafeReceiptEmailText('Your PIN is 1234'), isFalse);
    expect(isSafeReceiptEmailText('Use this authentication code: 123456'), isFalse);
    expect(isSafeReceiptEmailText('Card: 4111 1111 1111 1111'), isFalse);
    expect(isSafeReceiptEmailText('Account No: 1234567890'), isFalse);
    expect(isSafeReceiptEmailText('A/C: 1234567890'), isFalse);
    expect(isSafeReceiptEmailText('Acct # 1234567890'), isFalse);
    expect(isSafeReceiptEmailText('Account is 1234567890'), isFalse);
    expect(isSafeReceiptEmailText('IBAN LK00TEST0000000000000000'), isFalse);
    expect(isSafeReceiptEmailText('Your PickMe receipt is ready'), isTrue);
    expect(isSafeReceiptEmailText(List.filled(100001, 'x').join()), isFalse);
  });

  test('refuses what it cannot be sure of', () {
    expect(readReceipt(iPay(status: 'FAILED')), isNull);
    expect(readReceipt(trip, sender: 'support@pickme.example'), isNull);
    expect(readReceipt(iPay(), sender: pickMeSender), isNull);
    expect(readReceipt('$trip\n${iPay()}'), isNull);
    expect(readReceipt(trip.replaceAll('Paid Amount', 'Other')), isNull);
    expect(readReceipt(trip.replaceAll('March 5', 'February 30')), isNull);
    expect(readReceipt('Your OTP is 123456'), isNull);
  });
}
