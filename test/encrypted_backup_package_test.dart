import 'package:flutter_test/flutter_test.dart';

import 'package:finance_app/security/encrypted_backup_package.dart';

void main() {
  const passphrase = 'correct horse battery staple';
  final payload = List<int>.generate(257, (index) => index % 251);

  test('encrypted package round-trips and rejects wrong passphrase/tampering', () async {
    final encrypted = await EncryptedBackupPackage.encrypt(
      payload: payload,
      passphrase: passphrase,
    );
    expect(encrypted, isNot(equals(payload)));
    expect(
      await EncryptedBackupPackage.decrypt(
        packageBytes: encrypted,
        passphrase: passphrase,
      ),
      payload,
    );
    await expectLater(
      EncryptedBackupPackage.decrypt(
        packageBytes: encrypted,
        passphrase: 'a completely different passphrase',
      ),
      throwsA(isA<Exception>()),
    );

    final tampered = List<int>.from(encrypted);
    tampered[tampered.length - 1] ^= 0x01;
    await expectLater(
      EncryptedBackupPackage.decrypt(
        packageBytes: tampered,
        passphrase: passphrase,
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('truncated, unsupported and invalid inputs fail before KDF', () async {
    expect(
      () => EncryptedBackupPackage.decrypt(
        packageBytes: [1, 2, 3],
        passphrase: passphrase,
      ),
      throwsFormatException,
    );
    final unsupported = List<int>.filled(66, 0);
    unsupported.setRange(0, 4, [70, 78, 66, 75]);
    unsupported[4] = 99;
    expect(
      () => EncryptedBackupPackage.decrypt(
        packageBytes: unsupported,
        passphrase: passphrase,
      ),
      throwsFormatException,
    );
    expect(
      () => EncryptedBackupPackage.encrypt(
        payload: [],
        passphrase: passphrase,
      ),
      throwsArgumentError,
    );
    expect(
      () => EncryptedBackupPackage.encrypt(
        payload: [1],
        passphrase: 'short',
      ),
      throwsArgumentError,
    );
  });
}
