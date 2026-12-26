import 'package:finance_app/sms.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps bank money messages and drops OTPs and personal chats', () {
    expect(isMoneyMessage('BANK', 'Purchase of LKR 1,250.00 at SHOP'), isTrue);
    expect(isMoneyMessage('BANK', 'Rs. 500 credited'), isTrue);
    expect(isMoneyMessage('BANK', 'Your OTP for LKR 797.00 is 123456'), isFalse);
    expect(isMoneyMessage('+94770000000', 'Send me Rs 500'), isFalse);
    expect(isMoneyMessage('SHOP', 'Offers 500 today'), isFalse);
  });

  test('hides numbers and keeps amounts', () {
    expect(
      mask('LKR 12,500.00 on card XXXX1234 ref 998877, ac 093-02-0001234'),
      'LKR 12,500.00 on card XXXX ref XXXX, ac XXXX',
    );
    expect(mask('Rs.150000 paid'), 'Rs.150000 paid');
  });
}
