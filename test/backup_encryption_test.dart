import 'dart:convert';

import 'package:finance_app/backup_encryption.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const passphrase = 'correct horse battery staple 2026';

  test('encrypts and decrypts a synthetic backup payload', () async {
    final source = utf8.encode('SYNTHETIC_FINANCE_BACKUP|income=100000|expense=25000');
    final encrypted = await BackupEncryption.encrypt(
      plaintext: source,
      recoveryPassphrase: passphrase,
    );

    expect(utf8.decode(encrypted), isNot(contains('SYNTHETIC_FINANCE_BACKUP')));
    final restored = await BackupEncryption.decrypt(
      encryptedEnvelope: encrypted,
      recoveryPassphrase: passphrase,
    );
    expect(restored, source);
  });

  test('uses a fresh salt and nonce for every backup', () async {
    final source = utf8.encode('same synthetic payload');
    final first = await BackupEncryption.encrypt(
      plaintext: source,
      recoveryPassphrase: passphrase,
    );
    final second = await BackupEncryption.encrypt(
      plaintext: source,
      recoveryPassphrase: passphrase,
    );
    expect(first, isNot(second));
  });

  test('wrong passphrase is rejected without returning plaintext', () async {
    final encrypted = await BackupEncryption.encrypt(
      plaintext: utf8.encode('synthetic secret'),
      recoveryPassphrase: passphrase,
    );
    await expectLater(
      BackupEncryption.decrypt(
        encryptedEnvelope: encrypted,
        recoveryPassphrase: 'different recovery passphrase',
      ),
      throwsFormatException,
    );
  });

  test('tampered ciphertext is rejected', () async {
    final encrypted = await BackupEncryption.encrypt(
      plaintext: utf8.encode('synthetic secret'),
      recoveryPassphrase: passphrase,
    );
    final envelope = jsonDecode(utf8.decode(encrypted)) as Map<String, dynamic>;
    final cipherText = base64Decode(envelope['ciphertext'] as String);
    cipherText[0] ^= 1;
    envelope['ciphertext'] = base64Encode(cipherText);
    await expectLater(
      BackupEncryption.decrypt(
        encryptedEnvelope: utf8.encode(jsonEncode(envelope)),
        recoveryPassphrase: passphrase,
      ),
      throwsFormatException,
    );
  });

  test('rejects unsupported KDF parameters before doing expensive work', () async {
    final encrypted = await BackupEncryption.encrypt(
      plaintext: utf8.encode('synthetic secret'),
      recoveryPassphrase: passphrase,
    );
    final envelope = jsonDecode(utf8.decode(encrypted)) as Map<String, dynamic>;
    envelope['memory_kib'] = 999999999;
    await expectLater(
      BackupEncryption.decrypt(
        encryptedEnvelope: utf8.encode(jsonEncode(envelope)),
        recoveryPassphrase: passphrase,
      ),
      throwsFormatException,
    );
  });

  test('requires a recovery passphrase of at least twelve characters', () async {
    await expectLater(
      BackupEncryption.encrypt(
        plaintext: utf8.encode('synthetic secret'),
        recoveryPassphrase: 'too short',
      ),
      throwsArgumentError,
    );
  });
}
