import 'dart:io';

import 'package:finance_app/backup.dart';
import 'package:finance_app/bill_attachment_cipher.dart';
import 'package:finance_app/backup_bundle.dart';
import 'package:finance_app/encrypted_backup_restorer.dart';
import 'package:finance_app/entry.dart';
import 'package:finance_app/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  const passphrase = 'synthetic restore recovery passphrase';
  late Directory temporaryDirectory;
  late Directory sourceDirectory;
  late Directory billDirectory;
  late Database database;
  late Store store;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('finance-encrypted-restore-');
    sourceDirectory = Directory('${temporaryDirectory.path}/source');
    billDirectory = Directory('${temporaryDirectory.path}/bills');
    await sourceDirectory.create(recursive: true);
    await billDirectory.create(recursive: true);
    database = await databaseFactoryFfi.openDatabase(
      '${temporaryDirectory.path}/finance.db',
      options: OpenDatabaseOptions(
        version: 11,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE entries (
              id TEXT PRIMARY KEY,
              is_income INTEGER NOT NULL,
              amount_cents INTEGER NOT NULL,
              category TEXT NOT NULL,
              date TEXT NOT NULL,
              note TEXT NOT NULL,
              tax_cents INTEGER NOT NULL,
              bill_file TEXT NOT NULL,
              updated_at INTEGER NOT NULL,
              deleted INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE dues (
              id TEXT PRIMARY KEY,
              title TEXT NOT NULL,
              amount_cents INTEGER NOT NULL,
              date TEXT NOT NULL,
              minimum_cents INTEGER,
              paid INTEGER NOT NULL,
              deleted INTEGER NOT NULL,
              updated_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE links (
              id TEXT PRIMARY KEY,
              account TEXT NOT NULL,
              date TEXT NOT NULL,
              description TEXT NOT NULL,
              amount_cents INTEGER NOT NULL,
              money_in INTEGER NOT NULL,
              ref TEXT NOT NULL,
              status TEXT NOT NULL,
              entry_id TEXT NOT NULL,
              updated_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE financial_accounts (
              id TEXT PRIMARY KEY,
              updated_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE bill_items (
              id TEXT PRIMARY KEY,
              entry_id TEXT NOT NULL,
              description TEXT NOT NULL,
              category TEXT NOT NULL,
              quantity INTEGER NOT NULL,
              unit_price_cents INTEGER,
              amount_cents INTEGER NOT NULL,
              updated_at INTEGER NOT NULL,
              verified INTEGER NOT NULL,
              is_adjustment INTEGER NOT NULL
            )
          ''');
        },
      ),
    );
    store = Store.testingWithEncryption(
      database,
      billDirectory,
      'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
    );
  });

  tearDown(() async {
    await store.close();
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  Future<DecodedEncryptedBackupBundle> createBundle({
    required String note,
    required List<int> photo,
    String attachmentName = 'receipt.jpg',
  }) async {
    final name = attachmentName;
    await File('${sourceDirectory.path}/$name').writeAsBytes(photo);
    final backup = Backup([
      Entry(
        id: 'synthetic-restore-entry',
        isIncome: false,
        amountCents: 12500,
        category: 'Food',
        date: '2026-12-28',
        note: note,
        billFile: name,
        updatedAt: 100,
      ),
    ], []);
    final encrypted = await EncryptedBackupBundle.create(
      backup: backup,
      readAttachment: (name) => File('${sourceDirectory.path}/$name').readAsBytes(),
      recoveryPassphrase: passphrase,
    );
    return EncryptedBackupBundle.open(
      encryptedBundle: encrypted,
      recoveryPassphrase: passphrase,
    );
  }

  test('restores a receipt without overwriting a conflicting local filename',
      () async {
    const existing = [9, 9, 9];
    const imported = [1, 2, 3, 4];
    await store.writeBillBytes('receipt.jpg', existing);
    final bundle = await createBundle(note: 'Backup record', photo: imported);

    final changed = await EncryptedBackupRestorer.restore(
      store: store,
      bundle: bundle,
    );

    expect(changed, 1);
    final rows = await database.query('entries');
    expect(rows, hasLength(1));
    final restoredName = rows.single['bill_file'] as String;
    expect(restoredName, isNot('receipt.jpg'));
    expect(restoredName, contains('restored-'));
    expect(await store.readBillBytes('receipt.jpg'), existing);
    final restoredOnDisk =
        await File('${billDirectory.path}/$restoredName').readAsBytes();
    expect(BillAttachmentCipher.isEncrypted(restoredOnDisk), isTrue);
    expect(await store.readBillBytes(restoredName), imported);
  });

  test('keeps collision-safe restored filenames within the 128-character limit', () async {
    final longName = '${List.filled(120, 'a').join()}.jpg';
    const existing = [9, 9, 9];
    const imported = [1, 2, 3, 4];
    await store.writeBillBytes(longName, existing);
    final bundle = await createBundle(
      note: 'Long filename backup',
      photo: imported,
      attachmentName: longName,
    );

    await EncryptedBackupRestorer.restore(store: store, bundle: bundle);

    final rows = await database.query('entries');
    final restoredName = rows.single['bill_file'] as String;
    expect(restoredName.length, lessThanOrEqualTo(128));
    expect(restoredName, contains('restored-'));
    expect(await store.readBillBytes(longName), existing);
    expect(await store.readBillBytes(restoredName), imported);
  });

  test('reuses an identical existing attachment without duplicating it', () async {
    const photo = [7, 8, 9, 10];
    await store.writeBillBytes('receipt.jpg', photo);
    final bundle = await createBundle(note: 'Backup record', photo: photo);

    await EncryptedBackupRestorer.restore(store: store, bundle: bundle);

    final rows = await database.query('entries');
    expect(rows.single['bill_file'], 'receipt.jpg');
    expect(await store.readBillBytes('receipt.jpg'), photo);
    final files = await billDirectory
        .list()
        .where((entity) => entity is File)
        .toList();
    expect(files, hasLength(1));
  });

  test('removes newly staged photos when the database merge conflicts', () async {
    const existing = [9, 9, 9];
    const imported = [1, 2, 3, 4];
    await BillAttachmentCipher.migrateDirectory(
      directory: billDirectory,
      databaseKey: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
    );
    await store.writeBillBytes('receipt.jpg', existing);
    await database.insert('entries', Entry(
      id: 'synthetic-restore-entry',
      isIncome: false,
      amountCents: 12500,
      category: 'Food',
      date: '2026-12-28',
      note: 'Local record wins only when newer',
      billFile: 'receipt.jpg',
      updatedAt: 100,
    ).toMap());

    final bundle = await createBundle(note: 'Conflicting backup record', photo: imported);

    await expectLater(
      EncryptedBackupRestorer.restore(store: store, bundle: bundle),
      throwsStateError,
    );

    final rows = await database.query('entries');
    expect(rows.single['note'], 'Local record wins only when newer');
    expect(await store.readBillBytes('receipt.jpg'), existing);
    final files = await billDirectory
        .list()
        .where((entity) =>
            entity is File &&
            !entity.path.endsWith(BillAttachmentCipher.directoryMarkerFileName))
        .toList();
    expect(files, hasLength(1));
    final marker = await File(
      '${billDirectory.path}/${BillAttachmentCipher.directoryMarkerFileName}',
    ).readAsString();
    expect(marker, contains('receipt.jpg'));
    expect(marker, isNot(contains('restored-')));
  });
}
