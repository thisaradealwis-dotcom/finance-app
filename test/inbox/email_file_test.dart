import 'dart:convert';
import 'dart:io';

import 'package:finance_app/inbox/email_import/email_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads the file the Google script makes', () {
    final file = parseEmailFile(File('tool/made-up-email.json').readAsStringSync())!;
    expect(file.receipts.single.receipt.amountCents, 24050);
    expect(file.receipts.single.verified, isTrue);
    expect(file.offers.single.subject, 'Made-up card offer');
    expect(file.unread, {'e-statements@sampath.lk': 1});
  });

  test('refuses other files and unknown senders', () {
    expect(parseEmailFile('not json'), isNull);
    expect(parseEmailFile('{"app":"other"}'), isNull);
    final other = jsonDecode(File('tool/made-up-email.json').readAsStringSync()) as Map;
    (other['messages'] as List).first['from'] = 'bad@evil.example';
    expect(parseEmailFile(jsonEncode(other))!.receipts, isEmpty);
  });
}
