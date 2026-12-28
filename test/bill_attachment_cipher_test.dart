import 'dart:convert';
import 'dart:io';

import 'package:finance_app/bill_attachment_cipher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const databaseKey =
      'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8='; // 32 synthetic bytes
  late Directory temporaryDirectory;

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('finance-bill-cipher-');
  });

  tearDown(() async {
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('encrypts and authenticates bill-photo bytes', () async {
    final plaintext = List<int>.generate(4096, (index) => index % 251);
    final encrypted =
        await BillAttachmentCipher.encryptBytes(plaintext, databaseKey, fileName: 'receipt.jpg');

    expect(BillAttachmentCipher.isEncrypted(encrypted), isTrue);
    expect(encrypted, isNot(plaintext));
    expect(
      await BillAttachmentCipher.decryptBytes(encrypted, databaseKey, fileName: 'receipt.jpg'),
      plaintext,
    );
    await expectLater(
      BillAttachmentCipher.decryptBytes(
        encrypted,
        base64Encode(List<int>.filled(32, 9)),
        fileName: 'receipt.jpg',
      ),
      throwsA(anything),
    );
  });

  test('migrates all legacy photos and retains plaintext until cleanup', () async {
    final directory = Directory('${temporaryDirectory.path}/bills');
    await directory.create(recursive: true);
    final photo = List<int>.generate(1024, (index) => index % 256);
    await File('${directory.path}/receipt.jpg').writeAsBytes(photo);
    await Directory('${directory.path}/.restore-interrupted').create();
    await File('${directory.path}/.restore-interrupted/receipt.tmp')
        .writeAsBytes([8, 7, 6, 5]);

    await BillAttachmentCipher.migrateDirectory(
      directory: directory,
      databaseKey: databaseKey,
    );

    final encrypted = await File('${directory.path}/receipt.jpg').readAsBytes();
    expect(BillAttachmentCipher.isEncrypted(encrypted), isTrue);
    expect(
      await BillAttachmentCipher.decryptBytes(encrypted, databaseKey, fileName: 'receipt.jpg'),
      photo,
    );
    final legacy =
        Directory('${directory.path}.legacy-plaintext');
    expect(await legacy.exists(), isTrue);
    expect(
      await File('${legacy.path}/receipt.jpg').readAsBytes(),
      photo,
    );

    // A repeated call validates the activated directory against its original.
    await BillAttachmentCipher.migrateDirectory(
      directory: directory,
      databaseKey: databaseKey,
    );
    await BillAttachmentCipher.cleanupLegacyDirectory(directory);
    expect(await legacy.exists(), isFalse);
    expect(
      BillAttachmentCipher.isEncrypted(
        await File('${directory.path}/receipt.jpg').readAsBytes(),
      ),
      isTrue,
    );
  });

  test('resumes activation after original directory was retained', () async {
    final directory = Directory('${temporaryDirectory.path}/bills');
    final legacy = Directory('${directory.path}.legacy-plaintext');
    final candidate = Directory('${directory.path}.encrypted-candidate');
    await legacy.create(recursive: true);
    await candidate.create(recursive: true);
    const photo = [1, 3, 5, 7, 9];
    await File('${legacy.path}/receipt.jpg').writeAsBytes(photo);
    final encrypted =
        await BillAttachmentCipher.encryptBytes(photo, databaseKey, fileName: 'receipt.jpg');
    await File('${candidate.path}/receipt.jpg').writeAsBytes(encrypted);

    await BillAttachmentCipher.migrateDirectory(
      directory: directory,
      databaseKey: databaseKey,
    );

    expect(await directory.exists(), isTrue);
    expect(
      await BillAttachmentCipher.decryptBytes(
        await File('${directory.path}/receipt.jpg').readAsBytes(),
        databaseKey,
        fileName: 'receipt.jpg',
      ),
      photo,
    );
    expect(await legacy.exists(), isTrue);
  });

  test('rolls the photo directory back to its retained plaintext original', () async {
    final directory = Directory('${temporaryDirectory.path}/bills');
    final legacy = Directory('${directory.path}.legacy-plaintext');
    await directory.create(recursive: true);
    await legacy.create(recursive: true);
    await File('${directory.path}/receipt.jpg').writeAsBytes(
      await BillAttachmentCipher.encryptBytes(
        [2, 4, 6],
        databaseKey,
        fileName: 'receipt.jpg',
      ),
    );
    await File('${legacy.path}/receipt.jpg').writeAsBytes([2, 4, 6]);

    await BillAttachmentCipher.rollbackToLegacyDirectory(directory);

    expect(
      await File('${directory.path}/receipt.jpg').readAsBytes(),
      [2, 4, 6],
    );
    expect(await Directory('${directory.path}.encrypted-failed').exists(),
        isTrue);
  });
}
