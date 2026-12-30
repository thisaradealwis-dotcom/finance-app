import 'dart:convert';
import 'dart:io';

import 'package:finance_app/email.dart';
import 'package:finance_app/email_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads the file the Google script makes', () {
    final file = parseEmailFile(File('tool/made-up-email.json').readAsStringSync())!;
    expect(file.receipts, hasLength(1));
    expect(file.receipts.single.receipt.id, 'email-pickme-1000000001');
    expect(file.messages, hasLength(3));
    expect(file.offers.single.subject, 'Made-up card offer');
    expect(file.unread, {'e-statements@sampath.lk': 1});
  });

  test('discards email bodies containing credentials or account details', () {
    final data = jsonDecode(File('tool/made-up-email.json').readAsStringSync()) as Map;
    final messages = data['messages'] as List;
    final bank = messages.firstWhere((m) => m['kind'] == 'bank') as Map;
    bank['text'] = 'Your OTP is 123456. Account number 1234567890.';
    final file = parseEmailFile(jsonEncode(data))!;
    expect(file.messages.any((m) => m.kind == 'bank'), isFalse);
    expect(file.unread['e-statements@sampath.lk'], 1);
  });

  test('discards sensitive email subjects before retaining message metadata', () {
    final data = jsonDecode(File('tool/made-up-email.json').readAsStringSync()) as Map;
    final messages = data['messages'] as List;
    final bank = messages.firstWhere((m) => m['kind'] == 'bank') as Map;
    bank['subject'] = 'Your OTP is 123456';
    final file = parseEmailFile(jsonEncode(data))!;
    expect(file.messages.any((m) => m.subject.contains('OTP')), isFalse);
    expect(file.unread['e-statements@sampath.lk'], greaterThanOrEqualTo(1));
  });

  test('refuses other files and unknown senders', () {
    expect(parseEmailFile('not json'), isNull);
    expect(parseEmailFile('{"app":"other"}'), isNull);
    final other = jsonDecode(File('tool/made-up-email.json').readAsStringSync()) as Map;
    (other['messages'] as List).first['from'] = 'bad@evil.example';
    expect(parseEmailFile(jsonEncode(other))!.receipts, isEmpty);
  });
  test('classifies card repayments and loan instalments separately', () {
    expect(
      classifyEmailReceiptKind('Credit card payment received'),
      ReceiptKind.cardRepayment,
    );
    expect(
      classifyEmailReceiptKind('Loan instalment paid'),
      ReceiptKind.loanRepayment,
    );
  });

}
