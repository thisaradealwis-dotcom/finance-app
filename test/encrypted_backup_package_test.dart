import 'dart:typed_data';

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
    await expectLater(
      EncryptedBackupPackage.decrypt(
        packageBytes: [1, 2, 3],
        passphrase: passphrase,
      ),
      throwsFormatException,
    );

    final unsupported = List<int>.filled(66, 0);
    unsupported.setRange(0, 4, [70, 78, 66, 75]);
    unsupported[4] = 99;
    await expectLater(
      EncryptedBackupPackage.decrypt(
        packageBytes: unsupported,
        passphrase: passphrase,
      ),
      throwsFormatException,
    );

    await expectLater(
      EncryptedBackupPackage.encrypt(
        payload: [],
        passphrase: passphrase,
      ),
      throwsArgumentError,
    );
    await expectLater(
      EncryptedBackupPackage.encrypt(
        payload: [1],
        passphrase: 'short',
      ),
      throwsArgumentError,
    );
    await expectLater(
      EncryptedBackupPackage.encrypt(
        payload: [256],
        passphrase: passphrase,
      ),
      throwsArgumentError,
    );
  });

  test('declared payload over the configured cap is rejected before KDF', () async {
    final oversizedDeclaration = List<int>.filled(66, 0);
    oversizedDeclaration.setRange(0, 4, [70, 78, 66, 75]);
    oversizedDeclaration[4] = 1;
    oversizedDeclaration.setRange(5, 9, [0, 1, 0, 0]); // 65536 KiB
    oversizedDeclaration.setRange(9, 13, [0, 0, 0, 3]);
    oversizedDeclaration[13] = 1;
    final length = ByteData(8)
      ..setUint64(0, EncryptedBackupPackage.maxPayloadBytes + 1, Endian.big);
    oversizedDeclaration.setRange(42, 50, length.buffer.asUint8List());

    await expectLater(
      EncryptedBackupPackage.decrypt(
        packageBytes: oversizedDeclaration,
        passphrase: passphrase,
      ),
      throwsFormatException,
    );
  });

  test('decrypt rejects values that are not bytes', () async {
    final invalidBytes = List<int>.filled(66, 0);
    invalidBytes[0] = 256;
    await expectLater(
      EncryptedBackupPackage.decrypt(
        packageBytes: invalidBytes,
        passphrase: passphrase,
      ),
      throwsArgumentError,
    );
  });
}
