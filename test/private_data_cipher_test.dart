import 'dart:convert';

import 'package:finance_app/private_data_cipher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const settingName = 'email-sender-choices';
  final databaseKey = base64Encode(List<int>.generate(32, (i) => i + 1));
  final content = utf8.encode(
    '{"status":{"bills@example.test":"approved"},"rules":{}}',
  );

  test('encrypts and decrypts private settings with authenticated AES-GCM', () async {
    final encrypted = await PrivateDataCipher.encryptBytes(
      content,
      databaseKey,
      settingName: settingName,
    );
    expect(PrivateDataCipher.isEncrypted(encrypted), isTrue);
    expect(encrypted, isNot(containsAll(content)));

    final decrypted = await PrivateDataCipher.decryptBytes(
      encrypted,
      databaseKey,
      settingName: settingName,
    );
    expect(utf8.decode(decrypted), utf8.decode(content));
  });

  test('rejects a different key or setting context', () async {
    final encrypted = await PrivateDataCipher.encryptBytes(
      content,
      databaseKey,
      settingName: settingName,
    );
    final otherKey = base64Encode(List<int>.generate(32, (i) => 255 - i));
    await expectLater(
      PrivateDataCipher.decryptBytes(
        encrypted,
        otherKey,
        settingName: settingName,
      ),
      throwsA(anything),
    );
    await expectLater(
      PrivateDataCipher.decryptBytes(
        encrypted,
        databaseKey,
        settingName: 'another-setting',
      ),
      throwsA(anything),
    );
  });

  test('rejects modified ciphertext', () async {
    final encrypted = await PrivateDataCipher.encryptBytes(
      content,
      databaseKey,
      settingName: settingName,
    );
    encrypted[encrypted.length - 1] ^= 0x01;
    await expectLater(
      PrivateDataCipher.decryptBytes(
        encrypted,
        databaseKey,
        settingName: settingName,
      ),
      throwsA(anything),
    );
  });
}
