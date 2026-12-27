import 'dart:io';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'dart:math';

import 'package:finance_app/security/encrypted_attachment_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late EncryptedAttachmentStore store;
  final key = List<int>.generate(32, (i) => i);
  final clear = List<int>.generate(1024, (i) => Random(i).nextInt(256));

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('finance-attachments-');
    store = EncryptedAttachmentStore();
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('encrypts and decrypts attachment bytes', () async {
    final file = File('${directory.path}/receipt.bin');
    await store.write(
      destination: file, clearBytes: clear, dataKey: key,
      attachmentId: 'entry-123', workspaceId: 'workspace-a',
    );
    final stored = await file.readAsBytes();
    expect(stored.sublist(20), isNot(equals(clear)));
    expect(await store.read(
      source: file, dataKey: key, attachmentId: 'entry-123',
      workspaceId: 'workspace-a',
    ), equals(clear));
    expect(await EncryptedAttachmentStore.isEncryptedFile(file), isTrue);
  });

  test('recognises only the versioned encrypted header', () async {
    final file = File('${directory.path}/receipt.bin');
    expect(await EncryptedAttachmentStore.isEncryptedFile(file), isFalse);
    await file.writeAsBytes(List<int>.filled(40, 0));
    expect(await EncryptedAttachmentStore.isEncryptedFile(file), isFalse);
    await file.delete();
    await store.write(
      destination: file, clearBytes: clear, dataKey: key,
      attachmentId: 'entry-123', workspaceId: 'workspace-a',
    );
    expect(await EncryptedAttachmentStore.isEncryptedFile(file), isTrue);
  });

  test('rejects a different attachment ID and wrong key', () async {
    final file = File('${directory.path}/receipt.bin');
    await store.write(
      destination: file, clearBytes: clear, dataKey: key,
      attachmentId: 'entry-123', workspaceId: 'workspace-a',
    );
    await expectLater(
      store.read(source: file, dataKey: key, attachmentId: 'entry-456',
        workspaceId: 'workspace-a'),
      throwsA(anything),
    );
    await expectLater(
      store.read(source: file, dataKey: List<int>.filled(32, 9),
        attachmentId: 'entry-123', workspaceId: 'workspace-a'),
      throwsA(anything),
    );
  });

  test('rejects tampered ciphertext', () async {
    final file = File('${directory.path}/receipt.bin');
    await store.write(
      destination: file, clearBytes: clear, dataKey: key,
      attachmentId: 'entry-123', workspaceId: 'workspace-a',
    );
    final bytes = await file.readAsBytes();
    bytes[bytes.length - 1] ^= 1;
    await file.writeAsBytes(bytes, flush: true);
    await expectLater(
      store.read(source: file, dataKey: key, attachmentId: 'entry-123',
        workspaceId: 'workspace-a'),
      throwsA(anything),
    );
  });

  test('refuses to overwrite an existing encrypted file', () async {
    final file = File('${directory.path}/receipt.bin');
    await store.write(
      destination: file, clearBytes: clear, dataKey: key,
      attachmentId: 'entry-123', workspaceId: 'workspace-a',
    );
    final original = await file.readAsBytes();
    await expectLater(
      store.write(
        destination: file, clearBytes: clear, dataKey: key,
        attachmentId: 'entry-123', workspaceId: 'workspace-a',
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await file.readAsBytes(), equals(original));
  });

  test('version 2 ciphertext cannot be opened from another workspace', () async {
    final file = File('${directory.path}/workspace-bound.bin');
    await store.write(
      destination: file, clearBytes: clear, dataKey: key,
      attachmentId: 'entry-123', workspaceId: 'workspace-a',
    );
    await expectLater(
      store.read(source: file, dataKey: key, attachmentId: 'entry-123',
        workspaceId: 'workspace-b'),
      throwsA(anything),
    );
    expect(await store.read(
      source: file, dataKey: key, attachmentId: 'entry-123',
      workspaceId: 'workspace-a',
    ), equals(clear));
  });

  test('reads legacy version 1 attachments during migration', () async {
    const id = 'legacy-photo.jpg';
    const magic = <int>[70, 65, 80, 72, 79, 84, 79, 1];
    final nonce = List<int>.generate(12, (index) => index + 1);
    final box = await AesGcm.with256bits().encrypt(
      clear,
      secretKey: SecretKey(key),
      nonce: nonce,
      aad: <int>[...magic, ...utf8.encode(id)],
    );
    final file = File('${directory.path}/legacy.bin');
    await file.writeAsBytes([
      ...magic, ...box.nonce, ...box.mac.bytes, ...box.cipherText,
    ]);
    expect(await store.read(
      source: file, dataKey: key, attachmentId: id,
      workspaceId: 'workspace-a',
    ), equals(clear));
  });

}
