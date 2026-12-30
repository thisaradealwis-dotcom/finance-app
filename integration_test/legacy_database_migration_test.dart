import 'dart:io';

import 'package:finance_app/bill_attachment_cipher.dart';
import 'package:finance_app/database_storage.dart';
import 'package:finance_app/legacy_database_migration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const databaseKey = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=';
  late Directory temporaryDirectory;

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('finance-sqlcipher-migration-');
  });

  tearDown(() async {
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('aborts before touching source data when free storage is insufficient',
      () async {
    final databasePath = '${temporaryDirectory.path}/finance.db';
    final billDirectory = Directory('${temporaryDirectory.path}/bills');
    await billDirectory.create(recursive: true);
    final photo = File('${billDirectory.path}/receipt.jpg');
    const photoBytes = [1, 3, 5, 7];
    await photo.writeAsBytes(photoBytes);

    final legacy = await openDatabase(
      databasePath,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE entries (
            id TEXT PRIMARY KEY,
            amount_cents INTEGER NOT NULL,
            date TEXT NOT NULL,
            note TEXT NOT NULL,
            bill_file TEXT NOT NULL DEFAULT '',
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
      },
    );
    await legacy.close();
    final originalDatabase = await File(databasePath).readAsBytes();

    await expectLater(
      LegacyDatabaseMigration.migrate(
        databasePath: databasePath,
        databaseKey: databaseKey,
        billDirectory: billDirectory,
        availableBytesProvider: () async => 0,
      ),
      throwsA(isA<InsufficientStorageException>()),
    );

    expect(await File(databasePath).readAsBytes(), originalDatabase);
    expect(await photo.readAsBytes(), photoBytes);
    expect(
      await File(LegacyDatabaseMigration.legacyPath(databasePath)).exists(),
      isFalse,
    );
  });

  test('copies a legacy database into SQLCipher and preserves all schema/data', () async {
    final databasePath = '${temporaryDirectory.path}/finance.db';
    final billDirectory = Directory('${temporaryDirectory.path}/bills');
    await billDirectory.create(recursive: true);
    final photo = File('${billDirectory.path}/receipt-001.jpg');
    await photo.writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);

    final legacy = await openDatabase(
      databasePath,
      version: 11,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE entries (
            id TEXT PRIMARY KEY,
            amount_cents INTEGER NOT NULL,
            date TEXT NOT NULL,
            note TEXT NOT NULL,
            bill_file TEXT NOT NULL DEFAULT '',
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE dues (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            amount_cents INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE bill_items (
            id TEXT PRIMARY KEY,
            entry_id TEXT NOT NULL,
            amount_cents INTEGER NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_entries_date ON entries(date, updated_at)',
        );
        await db.execute('''
          CREATE VIEW active_entries AS
          SELECT id, amount_cents FROM entries WHERE deleted = 0
        ''');
        await db.execute('''
          CREATE TRIGGER entries_updated
          AFTER UPDATE ON entries
          BEGIN
            UPDATE entries SET updated_at = NEW.updated_at
            WHERE id = NEW.id;
          END
        ''');
        await db.insert('entries', {
          'id': 'synthetic-entry-001',
          'amount_cents': 125000,
          'date': '2026-12-28',
          'note': 'Synthetic migration record',
          'bill_file': 'receipt-001.jpg',
          'updated_at': 1766880000000,
          'deleted': 0,
        });
        await db.insert('dues', {
          'id': 'synthetic-due-001',
          'title': 'Synthetic monthly bill',
          'amount_cents': 45000,
          'updated_at': 1766880000000,
        });
        await db.insert('bill_items', {
          'id': 'synthetic-item-001',
          'entry_id': 'synthetic-entry-001',
          'amount_cents': 125000,
        });
        await db.execute('PRAGMA user_version = 11');
      },
    );
    await legacy.rawQuery('PRAGMA journal_mode=WAL');
    await legacy.insert('entries', {
      'id': 'synthetic-entry-002',
      'amount_cents': 25000,
      'date': '2026-12-27',
      'note': 'Committed WAL record',
      'bill_file': '',
      'updated_at': 1766793600000,
      'deleted': 1,
    });
    await legacy.close();

    final header = await File(databasePath).open();
    try {
      expect(
        String.fromCharCodes(await header.read(16)),
        'SQLite format 3\u0000',
      );
    } finally {
      await header.close();
    }

    await LegacyDatabaseMigration.migrate(
      databasePath: databasePath,
      databaseKey: databaseKey,
      billDirectory: billDirectory,
    );
    // Re-running immediately simulates a process restart after activation but
    // before cleanup of the retained plaintext copies.
    await LegacyDatabaseMigration.migrate(
      databasePath: databasePath,
      databaseKey: databaseKey,
      billDirectory: billDirectory,
    );

    final encrypted = await openDatabase(
      databasePath,
      password: databaseKey,
      version: 11,
    );
    try {
      final cipher = await encrypted.rawQuery('PRAGMA cipher_version');
      expect(cipher, isNotEmpty);
      expect(cipher.first.values.first, isA<String>());
      expect((await encrypted.rawQuery('PRAGMA integrity_check')).single.values.first,
          'ok');
      expect((await encrypted.rawQuery('PRAGMA user_version')).single.values.first,
          11);
      expect(await encrypted.rawQuery('SELECT * FROM entries ORDER BY id'),
          hasLength(2));
      expect(await encrypted.rawQuery('SELECT * FROM dues'),
          hasLength(1));
      expect(await encrypted.rawQuery('SELECT * FROM bill_items'),
          hasLength(1));
      expect(await encrypted.rawQuery('SELECT * FROM active_entries'),
          hasLength(1));
      expect(await encrypted.rawQuery('SELECT * FROM sqlite_master WHERE type = ? AND name = ?',
          ['trigger', 'entries_updated']), hasLength(1));
    } finally {
      await encrypted.close();
    }

    final retainedLegacy =
        File(LegacyDatabaseMigration.legacyPath(databasePath));
    expect(await retainedLegacy.exists(), isTrue);
    expect(await photo.exists(), isTrue);
    final encryptedPhoto = await photo.readAsBytes();
    expect(BillAttachmentCipher.isEncrypted(encryptedPhoto), isTrue);
    expect(
      await BillAttachmentCipher.decryptBytes(
        encryptedPhoto,
        databaseKey,
        fileName: 'receipt-001.jpg',
      ),
      [0xFF, 0xD8, 0xFF, 0xD9],
    );

    final encryptedDatabase = File(databasePath);
    final validEncryptedBytes = await encryptedDatabase.readAsBytes();
    final retainedPlaintextBytes = await retainedLegacy.readAsBytes();
    final corruptedEncryptedBytes = List<int>.from(validEncryptedBytes);
    corruptedEncryptedBytes[0] ^= 0x01;
    await encryptedDatabase.writeAsBytes(corruptedEncryptedBytes, flush: true);

    await expectLater(
      LegacyDatabaseMigration.cleanupAfterVerifiedOpen(
        databasePath,
        billDirectory,
        databaseKey,
      ),
      throwsA(anything),
    );
    expect(await retainedLegacy.exists(), isTrue);
    expect(await retainedLegacy.readAsBytes(), retainedPlaintextBytes);

    await encryptedDatabase.writeAsBytes(validEncryptedBytes, flush: true);
    await LegacyDatabaseMigration.cleanupAfterVerifiedOpen(
      databasePath,
      billDirectory,
      databaseKey,
      activeDatabase: encrypted,
    );
    expect(await retainedLegacy.exists(), isFalse);
    expect(
      await Directory('${billDirectory.path}.legacy-plaintext').exists(),
      isFalse,
    );
    expect(await photo.exists(), isTrue);
  });

  test('restores the plaintext source after an activated encrypted candidate is corrupted',
      () async {
    final databasePath = '${temporaryDirectory.path}/finance.db';
    final billDirectory = Directory('${temporaryDirectory.path}/bills');
    await billDirectory.create(recursive: true);
    const photoBytes = [0xFF, 0xD8, 0xFF, 0xD9];
    await File('${billDirectory.path}/receipt.jpg').writeAsBytes(photoBytes);

    final legacy = await openDatabase(
      databasePath,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE entries (
            id TEXT PRIMARY KEY,
            amount_cents INTEGER NOT NULL,
            date TEXT NOT NULL,
            note TEXT NOT NULL,
            bill_file TEXT NOT NULL DEFAULT '',
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.insert('entries', {
          'id': 'synthetic-rollback-entry',
          'amount_cents': 98765,
          'date': '2026-12-28',
          'note': 'Rollback validation record',
          'bill_file': 'receipt.jpg',
          'updated_at': 1766880000000,
          'deleted': 0,
        });
      },
    );
    await legacy.close();

    await LegacyDatabaseMigration.migrate(
      databasePath: databasePath,
      databaseKey: databaseKey,
      billDirectory: billDirectory,
    );

    final encryptedBytes = await File(databasePath).readAsBytes();
    encryptedBytes[0] ^= 0x01;
    await File(databasePath).writeAsBytes(encryptedBytes, flush: true);

    await expectLater(
      LegacyDatabaseMigration.migrate(
        databasePath: databasePath,
        databaseKey: databaseKey,
        billDirectory: billDirectory,
      ),
      throwsA(anything),
    );

    final restoredHeader = await File(databasePath).open();
    try {
      expect(
        String.fromCharCodes(await restoredHeader.read(16)),
        'SQLite format 3\u0000',
      );
    } finally {
      await restoredHeader.close();
    }
    expect(await File('${databasePath}.migration-failed').exists(), isTrue);
    expect(
      await File(LegacyDatabaseMigration.legacyPath(databasePath)).exists(),
      isFalse,
    );
    expect(
      await File('${billDirectory.path}/receipt.jpg').readAsBytes(),
      photoBytes,
    );

    // The retained plaintext source remains usable for a clean retry.
    await LegacyDatabaseMigration.migrate(
      databasePath: databasePath,
      databaseKey: databaseKey,
      billDirectory: billDirectory,
    );
    final recovered = await openDatabase(databasePath, password: databaseKey);
    try {
      expect(await recovered.query('entries'), hasLength(1));
      expect(await recovered.rawQuery('PRAGMA cipher_version'), isNotEmpty);
    } finally {
      await recovered.close();
    }
    await LegacyDatabaseMigration.cleanupAfterVerifiedOpen(
      databasePath,
      billDirectory,
      databaseKey,
    );
  });

  test('preserves a missing legacy photo reference without blocking migration', () async {
    final databasePath = '${temporaryDirectory.path}/finance.db';
    final billDirectory = Directory('${temporaryDirectory.path}/bills');
    await billDirectory.create(recursive: true);

    final legacy = await openDatabase(
      databasePath,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE entries (
            id TEXT PRIMARY KEY,
            bill_file TEXT NOT NULL DEFAULT ''
          )
        ''');
        await db.insert('entries', {
          'id': 'synthetic-entry-missing-photo',
          'bill_file': 'missing-receipt.jpg',
        });
      },
    );
    await legacy.close();

    await LegacyDatabaseMigration.migrate(
      databasePath: databasePath,
      databaseKey: databaseKey,
      billDirectory: billDirectory,
    );

    final encrypted = await openDatabase(
      databasePath,
      password: databaseKey,
    );
    try {
      final rows = await encrypted.query('entries');
      expect(rows, hasLength(1));
      expect(rows.single['bill_file'], 'missing-receipt.jpg');
      expect(await encrypted.rawQuery('PRAGMA cipher_version'), isNotEmpty);
      expect(
        (await encrypted.rawQuery('PRAGMA integrity_check')).single.values.first,
        'ok',
      );
    } finally {
      await encrypted.close();
    }

    expect(await File(databasePath).exists(), isTrue);
    expect(
      await File(LegacyDatabaseMigration.legacyPath(databasePath)).exists(),
      isTrue,
    );
    expect(await File('${billDirectory.path}/missing-receipt.jpg').exists(),
        isFalse);
  });

  test('preserves legacy records when the app upgrades schema after migration', () async {
    final databasePath = '${temporaryDirectory.path}/finance.db';
    final billDirectory = Directory('${temporaryDirectory.path}/bills');
    await billDirectory.create(recursive: true);

    final legacy = await openDatabase(
      databasePath,
      version: 10,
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
          CREATE TABLE financial_accounts (
            id TEXT PRIMARY KEY,
            account_type TEXT NOT NULL,
            name TEXT NOT NULL,
            provider TEXT NOT NULL DEFAULT '',
            original_amount_cents INTEGER NOT NULL,
            outstanding_cents INTEGER NOT NULL,
            credit_limit_cents INTEGER,
            monthly_payment_cents INTEGER,
            interest_rate_bps INTEGER,
            statement_day INTEGER,
            due_day INTEGER,
            start_date TEXT NOT NULL,
            end_date TEXT,
            active INTEGER NOT NULL DEFAULT 1,
            updated_at INTEGER NOT NULL
          )
        ''');
      },
    );
    await legacy.insert('entries', {
      'id': 'synthetic-old-schema-entry',
      'is_income': 0,
      'amount_cents': 4567,
      'category': 'Food',
      'date': '2026-12-01',
      'note': 'Legacy record must survive schema upgrade',
      'tax_cents': 0,
      'bill_file': '',
      'updated_at': 123,
      'deleted': 0,
    });
    await legacy.insert('financial_accounts', {
      'id': 'synthetic-account',
      'account_type': 'creditCard',
      'name': 'Synthetic card',
      'provider': 'Test bank',
      'original_amount_cents': 100000,
      'outstanding_cents': 50000,
      'credit_limit_cents': 150000,
      'monthly_payment_cents': 5000,
      'interest_rate_bps': 2400,
      'statement_day': 10,
      'due_day': 25,
      'start_date': '2026-01-01',
      'end_date': null,
      'active': 1,
      'updated_at': 124,
    });
    await legacy.close();

    await LegacyDatabaseMigration.migrate(
      databasePath: databasePath,
      databaseKey: databaseKey,
      billDirectory: billDirectory,
      availableBytesProvider: () async => 1024 * 1024 * 1024,
    );

    final encrypted = await openDatabase(
      databasePath,
      password: databaseKey,
      version: 11,
      onUpgrade: (db, oldVersion, newVersion) async {
        await db.execute(
          'ALTER TABLE financial_accounts ADD COLUMN minimum_payment_cents INTEGER',
        );
        await db.execute('''
          CREATE TABLE post_upgrade_table (
            id TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
      },
    );
    final cipher = await encrypted.rawQuery('PRAGMA cipher_version');
    expect(cipher, isNotEmpty);
    await LegacyDatabaseMigration.cleanupAfterVerifiedOpen(
      databasePath,
      billDirectory,
      databaseKey,
      activeDatabase: encrypted,
    );

    // Simulate process death after the plaintext main file was deleted but
    // before its SQLite WAL sidecar was removed. Cleanup must still detect and
    // remove the retained plaintext sidecar after revalidating the encrypted DB.
    final orphanedLegacyWal = File(
      '${LegacyDatabaseMigration.legacyPath(databasePath)}-wal',
    );
    await orphanedLegacyWal.writeAsString('synthetic plaintext sidecar');
    await LegacyDatabaseMigration.cleanupAfterVerifiedOpen(
      databasePath,
      billDirectory,
      databaseKey,
      activeDatabase: encrypted,
    );
    expect(await orphanedLegacyWal.exists(), isFalse);

    final entries = await encrypted.query('entries');
    expect(entries, hasLength(1));
    expect(entries.single['id'], 'synthetic-old-schema-entry');
    expect(entries.single['amount_cents'], 4567);

    final accounts = await encrypted.query('financial_accounts');
    expect(accounts, hasLength(1));
    expect(accounts.single['id'], 'synthetic-account');
    expect(accounts.single['outstanding_cents'], 50000);
    expect(accounts.single['minimum_payment_cents'], isNull);
    expect(await encrypted.query('post_upgrade_table'), isEmpty);
    await encrypted.close();

    expect(
      await File(LegacyDatabaseMigration.legacyPath(databasePath)).exists(),
      isFalse,
    );
  });
}
