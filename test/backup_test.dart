import 'package:finance_app/backup.dart';
import 'package:finance_app/due.dart';
import 'package:finance_app/entry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a backup is old after seven days or when there is none', () {
    final now = DateTime(2026, 12, 27);
    int ago(int days) => now.subtract(Duration(days: days)).millisecondsSinceEpoch;
    expect(backupIsOld(0, now), isTrue);
    expect(backupIsOld(ago(6), now), isFalse);
    expect(backupIsOld(ago(8), now), isTrue);
  });

  // Made-up data.
  final entry = Entry(
    id: 'a',
    isIncome: true,
    amountCents: 100000,
    category: 'Salary',
    date: '2026-01-31',
    note: 'quote " and, comma',
    taxCents: 500,
    updatedAt: 7,
  );
  final due = Due(id: 'd', title: 'Lease', amountCents: 5000, date: DateTime(2026, 2, 5), updatedAt: 3);

  test('backup entry remapping retains all durable metadata', () {
    final backup = Backup(
      [entry],
      [due],
      const [],
      const [],
      const [],
      const [{'sender_key': 'BANK', 'display_name': 'Sample Bank', 'status': 'approved', 'updated_at': 1}],
      const [{'sender_key': 'BANK', 'message_kind': 'purchase', 'action': 'allow', 'updated_at': 2}],
      const [{'sender_key': 'BANK', 'fingerprint': 'fp', 'message_kind': 'purchase', 'approved': 1, 'sample_masked': 'sample', 'updated_at': 3}],
      const [{'id': 'audit', 'sender_key': 'BANK', 'fingerprint': 'fp', 'message_kind': 'purchase', 'decision': 'approved', 'reason': 'test', 'occurred_at': 4}],
      const [{'id': 'offer', 'sender_key': 'BANK', 'fingerprint': 'fp2', 'received_at': 5, 'masked_body': 'offer', 'dismissed': 1}],
      const [{'id': 'repayment', 'account_id': 'loan-1', 'source_fingerprint': 'repay-fp'}],
    );
    final replacement = Entry(
      id: 'remapped-entry',
      isIncome: false,
      amountCents: 2000,
      category: 'Food',
      date: '2026-02-01',
      note: 'remapped',
      updatedAt: 8,
    );

    final mapped = backup.withEntries([replacement]);

    expect(mapped.entries.single.id, 'remapped-entry');
    expect(mapped.dues, same(backup.dues));
    expect(mapped.links, same(backup.links));
    expect(mapped.accounts, same(backup.accounts));
    expect(mapped.billItems, same(backup.billItems));
    expect(mapped.smsSources, same(backup.smsSources));
    expect(mapped.smsSourceRules, same(backup.smsSourceRules));
    expect(mapped.smsTemplates, same(backup.smsTemplates));
    expect(mapped.smsAudit, same(backup.smsAudit));
    expect(mapped.smsOffers, same(backup.smsOffers));
    expect(mapped.liabilityPayments, same(backup.liabilityPayments));
  });

  test('a backup reads back exactly', () {
    final copy = Backup.decode(Backup([entry], [due]).encode());
    expect(copy.entries.single.toMap(), entry.toMap());
    expect(copy.dues.single.toMap(), due.toMap());
  });


  test('encrypted-backup payload model preserves durable SMS learning metadata', () {
    final backup = Backup(
      [entry],
      [due],
      const [],
      const [],
      const [],
      [
        {'sender_key': 'BANK', 'display_name': 'Sample Bank', 'status': 'approved', 'updated_at': 10},
      ],
      [
        {'sender_key': 'BANK', 'message_kind': 'purchase', 'action': 'allow', 'updated_at': 11},
      ],
      [
        {'sender_key': 'BANK', 'fingerprint': 'fp-1', 'message_kind': 'purchase',
         'approved': 1, 'sample_masked': 'Card purchase [AMOUNT] at [MERCHANT]', 'updated_at': 12},
      ],
      [
        {'id': 'audit-1', 'sender_key': 'BANK', 'fingerprint': 'fp-1',
         'message_kind': 'purchase', 'decision': 'approved', 'reason': 'user approved',
         'occurred_at': 13},
      ],
      [
        {'id': 'offer-1', 'sender_key': 'BANK', 'fingerprint': 'fp-offer',
         'received_at': 14, 'masked_body': 'Sample bank offer', 'dismissed': 1},
      ],
    );
    final encoded = backup.encode();
    expect(encoded, isNot(contains('sms_pending')));
    expect(encoded, isNot(contains('raw pending message')));
    final copy = Backup.decode(encoded);
    expect(copy.smsSources.single['status'], 'approved');
    expect(copy.smsSourceRules.single['action'], 'allow');
    expect(copy.smsTemplates.single['fingerprint'], 'fp-1');
    expect(copy.smsAudit.single['decision'], 'approved');
    expect(copy.smsOffers.single['dismissed'], 1);
  });

  test('encrypted-backup model round-trips loan repayment history', () {
    final repayment = {
      'id': 'repayment-1',
      'account_id': 'loan-1',
      'source_fingerprint': 'synthetic-repayment-fingerprint',
      'payment_kind': 'loanRepayment',
      'amount_cents': 100000,
      'principal_cents': 100000,
      'interest_cents': 0,
      'occurred_on': '2026-12-28',
      'interest_entry_id': null,
      'created_at': 100,
    };
    final backup = Backup(
      [entry],
      [due],
      const [],
      const [
        {'id': 'loan-1', 'account_type': 'loan', 'updated_at': 1},
      ],
      const [],
      const [],
      const [],
      const [],
      const [],
      const [],
      [repayment],
    );

    final restored = Backup.decode(backup.encode());

    expect(restored.liabilityPayments, [repayment]);
    expect(restored.accounts.single['account_type'], 'loan');
  });

  test('rejects invalid or duplicate SMS learning metadata in a backup', () {
    final invalid = Backup(
      [entry],
      [due],
      const [],
      const [],
      const [],
      [
        {'sender_key': 'BANK', 'display_name': 'Sample Bank', 'status': 'unknown', 'updated_at': 10},
      ],
    );
    expect(() => Backup.decode(invalid.encode()), throwsFormatException);

    final unexpectedField = Backup(
      [entry],
      [due],
      const [],
      const [],
      const [],
      [
        {'sender_key': 'BANK', 'display_name': 'Sample Bank', 'status': 'approved',
         'updated_at': 10, 'raw_body': 'must never be backed up'},
      ],
    );
    expect(() => Backup.decode(unexpectedField.encode()), throwsFormatException);

    final unsafeSecurityRule = Backup(
      [entry], [due], const [], const [], const [],
      const [],
      [
        {'sender_key': 'BANK', 'message_kind': 'security', 'action': 'allow', 'updated_at': 10},
      ],
    );
    expect(() => Backup.decode(unsafeSecurityRule.encode()), throwsFormatException);

    final promotionTemplate = Backup(
      [entry], [due], const [], const [], const [],
      const [], const [],
      [
        {'sender_key': 'BANK', 'fingerprint': 'fp-2', 'message_kind': 'promotion',
         'approved': 1, 'sample_masked': 'offer', 'updated_at': 10},
      ],
    );
    expect(() => Backup.decode(promotionTemplate.encode()), throwsFormatException);
  });

  test('rejects cut off, foreign or damaged text', () {
    final text = Backup([entry], [due]).encode();
    for (final wrong in [
      '',
      'hello',
      '[]',
      text.substring(0, text.length - 5),
      text.replaceFirst('100000', '-1'),
      text.replaceFirst('2026-01-31', '2026-02-31'),
      text.replaceFirst('"a"', '5'),
    ]) {
      expect(() => Backup.decode(wrong), throwsFormatException, reason: wrong);
    }
  });
}
