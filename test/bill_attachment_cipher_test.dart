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

  test('ciphertext cannot be moved to a different filename', () async {
    final plaintext = [11, 22, 33, 44];
    final encrypted = await BillAttachmentCipher.encryptBytes(
      plaintext,
      databaseKey,
      fileName: 'receipt-a.jpg',
    );
    await expectLater(
      BillAttachmentCipher.decryptBytes(
        encrypted,
        databaseKey,
        fileName: 'receipt-b.jpg',
      ),
      throwsA(anything),
    );
  });

  test('repairs a stale directory manifest after authenticating every photo', () async {
    final directory = Directory('${temporaryDirectory.path}/bills');
    await directory.create(recursive: true);
    const photo = [3, 6, 9, 12];
    await File('${directory.path}/receipt.jpg').writeAsBytes(photo);
    await BillAttachmentCipher.migrateDirectory(
      directory: directory,
      databaseKey: databaseKey,
    );

    final marker = File(
      '${directory.path}/${BillAttachmentCipher.directoryMarkerFileName}',
    );
    await marker.writeAsString('tampered');

    await BillAttachmentCipher.migrateDirectory(
      directory: directory,
      databaseKey: databaseKey,
    );

    expect(await marker.readAsString(), isNot('tampered'));
    expect(
      await BillAttachmentCipher.decryptBytes(
        await File('${directory.path}/receipt.jpg').readAsBytes(),
        databaseKey,
        fileName: 'receipt.jpg',
      ),
      photo,
    );
  });

  test('preserves both photo copies when an activated file fails authentication', () async {
    final directory = Directory('${temporaryDirectory.path}/bills');
    await directory.create(recursive: true);
    const photo = [4, 8, 12, 16];
    await File('${directory.path}/receipt.jpg').writeAsBytes(photo);
    await BillAttachmentCipher.migrateDirectory(
      directory: directory,
      databaseKey: databaseKey,
    );

    final active = File('${directory.path}/receipt.jpg');
    final damaged = await active.readAsBytes();
    damaged[damaged.length - 1] ^= 0x01;
    await active.writeAsBytes(damaged, flush: true);

    await expectLater(
      BillAttachmentCipher.migrateDirectory(
        directory: directory,
        databaseKey: databaseKey,
      ),
      throwsA(anything),
    );

    final legacy = Directory('${directory.path}.legacy-plaintext');
    expect(await legacy.exists(), isTrue);
    expect(
      await File('${legacy.path}/receipt.jpg').readAsBytes(),
      photo,
    );
    expect(await active.exists(), isTrue);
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
    await directory.create(recursive: true);
    const photo = [1, 3, 5, 7, 9];
    await File('${directory.path}/receipt.jpg').writeAsBytes(photo);

    await BillAttachmentCipher.migrateDirectory(
      directory: directory,
      databaseKey: databaseKey,
    );
    final legacy = Directory('${directory.path}.legacy-plaintext');
    final candidate = Directory('${directory.path}.encrypted-candidate');
    await directory.rename(candidate.path);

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
    await directory.create(recursive: true);
    const photo = [2, 4, 6];
    await File('${directory.path}/receipt.jpg').writeAsBytes(photo);

    await BillAttachmentCipher.migrateDirectory(
      directory: directory,
      databaseKey: databaseKey,
    );
    final legacy = Directory('${directory.path}.legacy-plaintext');
    expect(await legacy.exists(), isTrue);

    final rolledBack = await BillAttachmentCipher.rollbackToLegacyDirectory(
      directory,
      databaseKey,
    );

    expect(rolledBack, isTrue);
    expect(
      await File('${directory.path}/receipt.jpg').readAsBytes(),
      photo,
    );
    expect(await Directory('${directory.path}.encrypted-failed').exists(),
        isTrue);
  });

  test('resumes legacy photo cleanup after an interrupted atomic rename', () async {
    final directory = Directory('${temporaryDirectory.path}/bills');
    await directory.create(recursive: true);
    const photo = [4, 8, 12, 16];
    await File('${directory.path}/receipt.jpg').writeAsBytes(photo);

    await BillAttachmentCipher.migrateDirectory(
      directory: directory,
      databaseKey: databaseKey,
    );
    final legacy = Directory('${directory.path}.legacy-plaintext');
    final cleanup = Directory('${directory.path}.legacy-plaintext-cleanup');
    expect(await legacy.exists(), isTrue);

    // Simulate process death after rename but before recursive deletion.
    await legacy.rename(cleanup.path);
    expect(await cleanup.exists(), isTrue);

    await BillAttachmentCipher.cleanupLegacyDirectory(directory);

    expect(await legacy.exists(), isFalse);
    expect(await cleanup.exists(), isFalse);
    expect(
      await BillAttachmentCipher.decryptBytes(
        await File('${directory.path}/receipt.jpg').readAsBytes(),
        databaseKey,
        fileName: 'receipt.jpg',
      ),
      photo,
    );
  });

}
