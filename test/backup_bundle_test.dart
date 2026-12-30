import 'dart:io';
import 'dart:convert';

import 'package:finance_app/backup.dart';
import 'package:finance_app/backup_bundle.dart';
import 'package:finance_app/backup_encryption.dart';
import 'package:finance_app/entry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const passphrase = 'a strong recovery phrase for testing';
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('finance-backup-bundle-');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Backup sample({String billFile = ''}) => Backup([
        Entry(
          id: 'synthetic-entry-1',
          isIncome: false,
          amountCents: 12500,
          category: 'Food',
          date: '2026-12-28',
          note: 'Synthetic test record',
          billFile: billFile,
          updatedAt: 100,
        ),
      ], [], const [],
      [
        {
          'id': 'synthetic-card-1',
          'account_type': 'creditCard',
          'updated_at': 100,
        },
      ],
      const [],
      [
        {'sender_key': 'BANK', 'display_name': 'Sample Bank', 'status': 'approved', 'updated_at': 101},
      ],
      [
        {'sender_key': 'BANK', 'message_kind': 'purchase', 'action': 'allow', 'updated_at': 102},
      ],
      [
        {'sender_key': 'BANK', 'fingerprint': 'fp-1', 'message_kind': 'purchase',
         'approved': 1, 'sample_masked': 'Card purchase [AMOUNT] at [MERCHANT]', 'updated_at': 103},
      ],
      [
        {'id': 'audit-1', 'sender_key': 'BANK', 'fingerprint': 'fp-1',
         'message_kind': 'purchase', 'decision': 'approved', 'reason': 'user approved',
         'occurred_at': 104},
      ],
      [
        {'id': 'offer-1', 'sender_key': 'BANK', 'fingerprint': 'fp-offer',
         'received_at': 105, 'masked_body': 'Sample bank offer', 'dismissed': 1},
      ],
      [
        {
          'id': 'synthetic-payment-1',
          'account_id': 'synthetic-card-1',
          'source_fingerprint': 'synthetic-card-payment-1',
          'payment_kind': 'cardRepayment',
          'amount_cents': 12500,
          'principal_cents': 12500,
          'interest_cents': 0,
          'occurred_on': '2026-12-28',
          'interest_entry_id': null,
          'created_at': 106,
        },
      ]);

  test('round-trips records, SMS learning metadata and every referenced bill photo', () async {
    const photoName = 'synthetic-receipt.jpg';
    final photo = List<int>.generate(1024, (index) => index % 256);
    await File('${temp.path}/$photoName').writeAsBytes(photo);

    final encrypted = await EncryptedBackupBundle.create(
      backup: sample(billFile: photoName),
      readAttachment: (name) => File('${temp.path}/$name').readAsBytes(),
      recoveryPassphrase: passphrase,
    );
    expect(utf8.decode(encrypted), isNot(contains('Synthetic test record')));

    final opened = await EncryptedBackupBundle.open(
      encryptedBundle: encrypted,
      recoveryPassphrase: passphrase,
    );
    expect(opened.backup.entries.single.note, 'Synthetic test record');
    expect(opened.backup.smsSources.single['status'], 'approved');
    expect(opened.backup.smsSourceRules.single['action'], 'allow');
    expect(opened.backup.smsTemplates.single['fingerprint'], 'fp-1');
    expect(opened.backup.smsAudit.single['decision'], 'approved');
    expect(opened.backup.smsOffers.single['dismissed'], 1);
    expect(
      opened.backup.liabilityPayments.single['source_fingerprint'],
      'synthetic-card-payment-1',
    );
    expect(opened.attachments.keys.toSet(), {photoName});
    expect(opened.attachments[photoName], photo);
  });

  test('refuses to create a backup when a referenced photo is missing', () async {
    await expectLater(
      EncryptedBackupBundle.create(
        backup: sample(billFile: 'missing.jpg'),
        readAttachment: (name) => File('${temp.path}/$name').readAsBytes(),
        recoveryPassphrase: passphrase,
      ),
      throwsFormatException,
    );
  });

  test('rejects an unsafe attachment filename before reading a path', () async {
    await expectLater(
      EncryptedBackupBundle.create(
        backup: sample(billFile: '../private.txt'),
        readAttachment: (name) => File('${temp.path}/$name').readAsBytes(),
        recoveryPassphrase: passphrase,
      ),
      throwsFormatException,
    );
  });

  test('rejects a bill photo whose SHA-256 checksum does not match', () async {
    const photoName = 'receipt.png';
    final photo = [11, 22, 33, 44];
    final malformed = utf8.encode(jsonEncode({
      'magic': 'FINANCE_BACKUP_BUNDLE',
      'format': 1,
      'records': sample(billFile: photoName).encode(),
      'attachments': [
        {
          'name': photoName,
          'size': photo.length,
          'sha256': base64Encode(List<int>.filled(32, 0)),
          'content': base64Encode(photo),
        },
      ],
    }));
    final encrypted = await _encryptMalformedForTest(malformed);
    await expectLater(
      EncryptedBackupBundle.open(
        encryptedBundle: encrypted,
        recoveryPassphrase: passphrase,
      ),
      throwsFormatException,
    );
  });

  test('rejects missing attachment manifest entries', () async {
    const photoName = 'receipt.png';
    await File('${temp.path}/$photoName').writeAsBytes([1, 2, 3, 4]);
    final encrypted = await EncryptedBackupBundle.create(
      backup: sample(billFile: photoName),
      readAttachment: (name) => File('${temp.path}/$name').readAsBytes(),
      recoveryPassphrase: passphrase,
    );

    // The bundle is encrypted; test the public restore contract by using a
    // correctly encrypted, but structurally incomplete, synthetic payload.
    final malformed = utf8.encode(jsonEncode({
      'magic': 'FINANCE_BACKUP_BUNDLE',
      'format': 1,
      'records': sample(billFile: photoName).encode(),
      'attachments': <Object>[],
    }));
    // The helper is private by design; malformed payloads are exercised via
    // an authenticated envelope using the same public encryption primitive.
    final broken = await _encryptMalformedForTest(malformed);
    await expectLater(
      EncryptedBackupBundle.open(
        encryptedBundle: broken,
        recoveryPassphrase: passphrase,
      ),
      throwsFormatException,
    );
    expect(encrypted, isNotEmpty);
  });
}

Future<List<int>> _encryptMalformedForTest(List<int> payload) async {
  // Imported lazily through the public primitive to keep tests on the same
  // cryptographic path as normal backups.
  return BackupEncryption.encrypt(
    plaintext: payload,
    recoveryPassphrase: 'a strong recovery phrase for testing',
  );
}
