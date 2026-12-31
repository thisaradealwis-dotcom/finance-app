import 'dart:convert';
import 'dart:io';

import 'package:finance_app/email.dart';
import 'package:finance_app/email_file.dart';
import 'package:finance_app/email_rules.dart';
import 'package:finance_app/email_templates.dart';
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

  test('parses a finance-kind sender into a bill notice with redacted identifiers', () {
    final data = {
      'app': 'my-finance-email',
      'version': 1,
      'created': '2026-12-31 10:00',
      'messages': [
        {
          'id': 'synthetic-water-bill',
          'kind': 'finance',
          'from': 'noreply@waterboard.lk',
          'subject': 'Monthly water bill',
          'date': '2026-12-22',
          'verified': true,
          'text': 'Dear Sample Person, Amount Due Rs. 891.10 '
              'Account Number 10/43/388/587/15 Bill Reference December 2026 '
              'Service Address 12 Sample Road Due Date 05 January 2027',
        }
      ],
    };
    final file = parseEmailFile(jsonEncode(data))!;
    expect(file.messages, hasLength(1));
    expect(file.messages.single.text, isNot(contains('10/43/388/587/15')));
    expect(file.messages.single.text, isNot(contains('12 Sample Road')));
    final sorted = sortEmail(file, SenderChoices());
    expect(sorted.receipts, isEmpty);
    expect(sorted.documents, hasLength(1));
    expect(sorted.analyses.values.single.kind, EmailDocumentKind.billNotice);
    expect(sorted.analyses.values.single.amountCents, 89110);
    expect(sorted.analyses.values.single.dueDate, DateTime(2027, 1, 5));
    expect(sorted.waiting, isEmpty);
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
