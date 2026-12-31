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

  test('imports v3 structured bill records for mandatory review', () {
    final file = parseEmailFile(jsonEncode({
      'app': 'my-finance-email',
      'version': 3,
      'updated': '2026-12-31 17:00',
      'count': 2,
      'records': [
        {
          'id': 'message-1',
          'recordType': 'bill',
          'direction': 'expense',
          'date': '2026-12-28',
          'dueDate': '2027-01-10',
          'amount': 1250.50,
          'currency': 'LKR',
          'sender': 'billing@example.test',
          'merchant': 'Example Utilities',
          'category': 'Utilities',
          'subject': 'December bill',
          'status': 'due',
          'verified': true,
        },
        {
          'id': 'message-2',
          'recordType': 'transaction',
          'direction': 'income',
          'date': '2026-12-29',
          'amount': 50000,
          'currency': 'LKR',
          'sender': 'payroll@example.test',
          'merchant': 'Employer',
          'category': 'Salary',
          'verified': true,
        },
        {
          'id': 'message-3',
          'recordType': 'bill',
          'direction': 'expense',
          'date': '2026-02-31',
          'amount': null,
          'currency': 'LKR',
          'sender': 'bad@example.test',
          'merchant': 'Bad date',
          'category': 'Other',
        },
      ],
    }))!;
    expect(file.receipts, hasLength(3));
    expect(file.receipts.last.receipt.amountCents, 125050);
    expect(file.receipts.last.receipt.toEntry().date, '2026-12-28');
    expect(file.receipts.last.receipt.toEntry().isIncome, isFalse);
    expect(file.receipts[1].receipt.toEntry().isIncome, isTrue);
    expect(file.receipts.first.amountNeedsReview, isTrue);
    expect(file.receipts.first.dateNeedsReview, isTrue);
    expect(file.unread['bad@example.test'], 1);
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
