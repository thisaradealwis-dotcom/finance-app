import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:cryptography/cryptography.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart'
    show Database, DatabaseExecutor, ConflictAlgorithm;
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;

import 'backup.dart';
import 'due.dart';
import 'entry.dart';
import 'security/encrypted_attachment_store.dart';
import 'workspace/workspace_schema.dart';
import 'workspace/workspace_context.dart';
import 'workspace/workspace_access.dart';
import 'workspace/device_identity_vault.dart';

/// Local-first SQLite store. Every write that affects multiple records is
/// committed in a single SQLite transaction.
class Store {
  Store._(this._db, this.billDir, this._dataKey, this.workspace)
      : _access = WorkspaceAccessRepository(_db);

  /// Creates a store around an already-open database for integration tests.
  Store.testing(Database database, Directory billDirectory, {
    required WorkspaceContext workspace,
    List<int>? dataKey,
  }) : this._(database, billDirectory, dataKey, workspace);

  final Database _db;
  final Directory billDir;
  final List<int>? _dataKey;
  final WorkspaceContext workspace;
  final WorkspaceAccessRepository _access;
  final EncryptedAttachmentStore _attachments = EncryptedAttachmentStore();
  static const int _maxRecoveryPayloadBytes = 64 * 1024 * 1024;

  static Future<Store> open({required List<int> dataKey}) async {
    if (dataKey.length != 32) throw ArgumentError('Database key must be 256 bits.');
    final databasePath = p.join(await cipher.getDatabasesPath(), 'finance.db');
    final password = base64Encode(dataKey);
    final db = await _openEncryptedDatabase(databasePath, password);
    try {
      await _ensureSchema(db);
      final workspace = await WorkspaceContext.loadPersonal(db);
      final docs = await getApplicationDocumentsDirectory();
      final legacyBillDir = Directory(p.join(docs.path, 'bills'));
      final billDir = Directory(p.join(legacyBillDir.path, workspace.workspaceId));
      await billDir.create(recursive: true);
      final staleLegacyStage = Directory(legacyBillDir.path + '.restore-tmp');
      if (await staleLegacyStage.exists()) await staleLegacyStage.delete(recursive: true);
      final staleStage = Directory(billDir.path + '.restore-tmp');
      if (await staleStage.exists()) await staleStage.delete(recursive: true);
      await _migrateLegacyAttachments(
        db, legacyBillDir, billDir, dataKey, workspace.workspaceId,
      );
      await _removeOrphanedAttachments(db, billDir);
      return Store._(db, billDir, dataKey, workspace);
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  static Future<void> _ensureSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS entries (
        id TEXT PRIMARY KEY,
        is_income INTEGER NOT NULL CHECK (is_income IN (0, 1)),
        amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
        category TEXT NOT NULL,
        date TEXT NOT NULL,
        note TEXT NOT NULL,
        tax_cents INTEGER NOT NULL DEFAULT 0 CHECK (tax_cents >= 0),
        bill_file TEXT NOT NULL DEFAULT '',
        updated_at INTEGER NOT NULL,
        deleted INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
      )
    ''');
    await _addDuesAndIndex(db);
    await _addSmsSources(db);
    await _addSmsSourceRules(db);
    await _addSmsIntelligence(db);
    await _addSmsPending(db);
    await _addFinancialAccounts(db);
    await _addCommitmentTables(db);
    await _addMonthlyBudgets(db);
    await WorkspaceSchema.ensure(db);
    await db.execute('PRAGMA user_version = 11');
  }

  static Future<void> _verifyEncryptedDatabase(Database db) async {
    final cipherVersion = await db.rawQuery('PRAGMA cipher_version');
    if (cipherVersion.isEmpty ||
        cipherVersion.first.values.every(
          (value) => value == null || value.toString().trim().isEmpty,
        )) {
      throw StateError('SQLCipher is not active for this database connection.');
    }
    await db.rawQuery('SELECT count(*) FROM sqlite_master');
    final integrity = await db.rawQuery('PRAGMA integrity_check');
    if (integrity.isEmpty || integrity.first.values.first != 'ok') {
      throw StateError('Encrypted database integrity check failed.');
    }
  }

  static Future<Database> _openEncryptedDatabase(
    String path, String password,
  ) async {
    final target = File(path);
    final backup = File(path + '.plaintext-backup');
    final source = await target.exists() ? target : backup;
    if (await source.exists() && await _hasPlaintextHeader(source)) {
      await _migratePlaintextDatabase(source, target, backup, password);
    }
    final db = await cipher.openDatabase(
      path, password: password, version: 11,
      onCreate: (database, _) => _ensureSchema(database),
      onUpgrade: (database, _, __) => _ensureSchema(database),
    );
    try {
      await _verifyEncryptedDatabase(db);
      if (await backup.exists()) await backup.delete();
      await _deleteSidecars(backup.path);
      return db;
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  static Future<bool> _hasPlaintextHeader(File file) async {
    final handle = await file.open();
    try {
      final bytes = await handle.read(16);
      return String.fromCharCodes(bytes) == 'SQLite format 3\u0000';
    } finally {
      await handle.close();
    }
  }

  static Future<void> _migratePlaintextDatabase(
    File source, File target, File backup, String password,
  ) async {
    final temp = File(target.path + '.encrypted.tmp');
    if (await temp.exists()) await temp.delete();
    final legacy = await cipher.openDatabase(
      source.path, singleInstance: false,
    );
    final sourceVersion = await legacy.getVersion();
    await legacy.rawQuery('PRAGMA wal_checkpoint(FULL)');
    await legacy.rawQuery('PRAGMA journal_mode=DELETE');
    await legacy.close();

    final encrypted = await cipher.openDatabase(
      temp.path, password: password, singleInstance: false,
    );
    try {
      await encrypted.execute(
        "ATTACH DATABASE ? AS legacy KEY ''", [source.path],
      );
      await encrypted.rawQuery("SELECT sqlcipher_export('main', 'legacy')");
      await encrypted.execute('DETACH DATABASE legacy');
      await encrypted.execute('PRAGMA user_version = $sourceVersion');
      await _verifyEncryptedDatabase(encrypted);
    } finally {
      await encrypted.close();
    }

    if (source.path == target.path) {
      if (await backup.exists()) {
        throw StateError('A previous plaintext migration backup exists; refusing to overwrite it.');
      }
      await source.rename(backup.path);
    }
    try {
      await temp.rename(target.path);
      final verified = await cipher.openDatabase(
        target.path, password: password, singleInstance: false,
      );
      try {
        await _verifyEncryptedDatabase(verified);
      } finally {
        await verified.close();
      }
    } catch (_) {
      if (await target.exists()) await target.delete();
      if (await backup.exists()) await backup.rename(target.path);
      rethrow;
    }
  }

  static Future<void> _deleteSidecars(String path) async {
    for (final suffix in ['-wal', '-shm', '-journal']) {
      final sidecar = File(path + suffix);
      if (await sidecar.exists()) await sidecar.delete();
    }
  }

  /// Moves legacy flat-folder attachments into the active workspace directory.
  /// Version-1 files are authenticated with their legacy AAD and rewritten as
  /// version-2 files whose AAD includes the workspace ID.
  static Future<void> _migrateLegacyAttachments(
    Database db,
    Directory legacyDirectory,
    Directory workspaceDirectory,
    List<int> dataKey,
    String workspaceId,
  ) async {
    await legacyDirectory.create(recursive: true);
    await workspaceDirectory.create(recursive: true);
    final rows = await db.query('entries', columns: ['bill_file']);
    final names = rows
        .map((row) => row['bill_file'] as String)
        .where((name) => name.isNotEmpty)
        .toSet();

    for (final name in names) {
      if (p.basename(name) != name ||
          name.contains('..') ||
          !RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(name)) {
        throw StateError('Unsafe bill-photo filename found in storage.');
      }
      final legacy = File(p.join(legacyDirectory.path, name));
      final legacyBackup = File('${legacy.path}.plaintext-backup');
      final destination = File(p.join(workspaceDirectory.path, name));
      final upgrade = File('${destination.path}.upgrade');
      final previous = File('${destination.path}.v1-backup');
      if (!await destination.exists() && await previous.exists()) {
        await previous.rename(destination.path);
      }
      if (await upgrade.exists()) await upgrade.delete();
      if (await destination.exists() && await previous.exists()) {
        try {
          await EncryptedAttachmentStore().read(
            source: destination,
            dataKey: dataKey,
            attachmentId: name,
            workspaceId: workspaceId,
          );
          await previous.delete();
        } catch (_) {
          await destination.delete();
          await previous.rename(destination.path);
        }
      }

      if (await destination.exists()) {
        final attachmentStore = EncryptedAttachmentStore();
        final clear = await attachmentStore.read(
          source: destination,
          dataKey: dataKey,
          attachmentId: name,
          workspaceId: workspaceId,
        );
        if (!await EncryptedAttachmentStore.isWorkspaceBoundFile(destination)) {
          await attachmentStore.write(
            destination: upgrade,
            clearBytes: clear,
            dataKey: dataKey,
            attachmentId: name,
            workspaceId: workspaceId,
          );
          await destination.rename(previous.path);
          try {
            await upgrade.rename(destination.path);
            await previous.delete();
          } catch (_) {
            if (!await destination.exists() && await previous.exists()) {
              await previous.rename(destination.path);
            }
            rethrow;
          }
        }
        if (await legacy.exists()) await legacy.delete();
        if (await legacyBackup.exists()) await legacyBackup.delete();
        continue;
      }

      List<int>? clearBytes;
      if (await legacy.exists()) {
        if (await EncryptedAttachmentStore.isEncryptedFile(legacy)) {
          clearBytes = await EncryptedAttachmentStore().read(
            source: legacy,
            dataKey: dataKey,
            attachmentId: name,
            workspaceId: workspaceId,
          );
        } else {
          clearBytes = await legacy.readAsBytes();
        }
      } else if (await legacyBackup.exists()) {
        clearBytes = await legacyBackup.readAsBytes();
      }
      if (clearBytes == null) {
        throw StateError('A transaction references a missing bill photo.');
      }

      await EncryptedAttachmentStore().write(
        destination: destination,
        clearBytes: clearBytes,
        dataKey: dataKey,
        attachmentId: name,
        workspaceId: workspaceId,
      );
      if (await legacy.exists()) await legacy.delete();
      if (await legacyBackup.exists()) await legacyBackup.delete();
    }

    // The old flat directory is no longer an active attachment namespace.
    await for (final entity in legacyDirectory.list(followLinks: false)) {
      if (entity is File) await entity.delete();
    }
  }

  /// Removes unreferenced attachment files left by interrupted saves/restores.
  /// The database is authoritative: an attachment is retained only while an
  /// entry row in this workspace references its filename.
  static Future<void> _removeOrphanedAttachments(
    Database db,
    Directory directory,
  ) async {
    final rows = await db.query('entries', columns: ['bill_file']);
    final referenced = rows
        .map((row) => row['bill_file'] as String)
        .where((name) => name.isNotEmpty)
        .toSet();
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name.endsWith('.tmp') || !referenced.contains(name)) {
        await entity.delete();
      }
    }
  }

  static Future<void> _addDuesAndIndex(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dues (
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
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_dues_unpaid_date '
      'ON dues(paid, deleted, date)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_entries_month '
      'ON entries(deleted, date, updated_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_entries_history '
      'ON entries(deleted, date DESC, updated_at DESC, id DESC)',
    );
  }

  static Future<void> _addSmsSources(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sms_sources (
        sender_key TEXT PRIMARY KEY,
        display_name TEXT NOT NULL,
        status TEXT NOT NULL CHECK (status IN ('pending', 'approved', 'paused', 'blocked')),
        updated_at INTEGER NOT NULL
      )
    ''');
  }

  static Future<void> _addSmsSourceRules(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sms_source_rules (
        sender_key TEXT NOT NULL,
        message_kind TEXT NOT NULL,
        action TEXT NOT NULL CHECK (action IN ('allow', 'review', 'ignore')),
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (sender_key, message_kind)
      )
    ''');
  }

  static Future<void> _addSmsIntelligence(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sms_templates (
        sender_key TEXT NOT NULL,
        fingerprint TEXT NOT NULL,
        message_kind TEXT NOT NULL,
        approved INTEGER NOT NULL CHECK (approved IN (0, 1)),
        sample_masked TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (sender_key, fingerprint)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sms_audit (
        id TEXT PRIMARY KEY,
        sender_key TEXT NOT NULL,
        fingerprint TEXT NOT NULL,
        message_kind TEXT NOT NULL,
        decision TEXT NOT NULL,
        reason TEXT NOT NULL,
        occurred_at INTEGER NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_sms_audit_time ON sms_audit(occurred_at DESC)');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sms_offers (
        id TEXT PRIMARY KEY,
        sender_key TEXT NOT NULL,
        fingerprint TEXT NOT NULL,
        received_at INTEGER NOT NULL,
        masked_body TEXT NOT NULL,
        dismissed INTEGER NOT NULL DEFAULT 0 CHECK (dismissed IN (0, 1))
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_sms_offers_time ON sms_offers(dismissed, received_at DESC)');
  }

  static Future<void> _addFinancialAccounts(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS financial_accounts (
        id TEXT PRIMARY KEY,
        account_type TEXT NOT NULL CHECK (account_type IN ('creditCard', 'loan', 'lease')),
        name TEXT NOT NULL,
        provider TEXT NOT NULL DEFAULT '',
        original_amount_cents INTEGER NOT NULL CHECK (original_amount_cents > 0),
        outstanding_cents INTEGER NOT NULL CHECK (outstanding_cents >= 0),
        credit_limit_cents INTEGER,
        monthly_payment_cents INTEGER,
        interest_rate_bps INTEGER,
        statement_day INTEGER,
        due_day INTEGER,
        start_date TEXT NOT NULL,
        end_date TEXT,
        active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_financial_accounts_active ON financial_accounts(active, account_type)');
  }

  static Future<void> _addCommitmentTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS account_payments (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL,
        amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
        payment_date TEXT NOT NULL,
        reference TEXT NOT NULL DEFAULT '',
        note TEXT NOT NULL DEFAULT '',
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_account_payments_account_date ON account_payments(account_id, payment_date DESC)');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS recurring_bills (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
        due_day INTEGER NOT NULL CHECK (due_day BETWEEN 1 AND 31),
        minimum_cents INTEGER,
        next_due_date TEXT NOT NULL,
        active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_recurring_bills_active ON recurring_bills(active, next_due_date)');
  }

  static Future<void> _addMonthlyBudgets(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS monthly_budgets (
        month TEXT NOT NULL,
        category TEXT NOT NULL,
        amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (month, category)
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_monthly_budgets_month ON monthly_budgets(month)');
  }

  static Future<void> _addSmsPending(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sms_pending (
        id TEXT PRIMARY KEY,
        sender TEXT NOT NULL,
        body TEXT NOT NULL,
        received_at INTEGER NOT NULL,
        processed INTEGER NOT NULL DEFAULT 0 CHECK (processed IN (0, 1))
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_sms_pending_time ON sms_pending(processed, received_at DESC)');
  }

  /// Pending, masked messages captured by the Android weekly worker.
  Future<List<Map<String, Object?>>> pendingSmsMessages({int limit = 500}) async {
    final rows = await _query(
      'sms_pending',
      where: 'processed = 0',
      orderBy: 'received_at DESC',
      limit: limit.clamp(1, 2000).toInt(),
    );
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Future<void> completePendingSms(Iterable<String> ids) async {
    final values = ids.where((id) => id.trim().isNotEmpty).toSet().toList();
    if (values.isEmpty) return;
    await _db.transaction((txn) async {
      for (final id in values) {
        await _updateOn(txn, 'sms_pending', {'processed': 1}, where: 'id = ?', whereArgs: [id]);
      }
    });
  }

  String _stableHash(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16);
  }

  Future<void> approveSmsTemplate({
    required String sender,
    required String fingerprint,
    required String kind,
    required String maskedSample,
  }) async {
    if (!_smsKinds.contains(kind) || kind == 'security') {
      throw ArgumentError('This SMS type cannot be approved as a financial template');
    }
    final senderKey = _senderKey(sender);
    if (senderKey.isEmpty || fingerprint.trim().isEmpty) {
      throw ArgumentError('Sender and fingerprint are required');
    }
    await _insert('sms_templates', {
      'sender_key': senderKey,
      'fingerprint': fingerprint,
      'message_kind': kind,
      'approved': 1,
      'sample_masked': maskedSample,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<String?> approvedSmsTemplateKind(String sender, String fingerprint) async {
    final rows = await _query('sms_templates',
      columns: ['message_kind', 'approved'],
      where: 'sender_key = ? AND fingerprint = ?',
      whereArgs: [_senderKey(sender), fingerprint],
      limit: 1);
    if (rows.isEmpty || rows.first['approved'] != 1) return null;
    return rows.first['message_kind'] as String;
  }

  Future<List<Map<String, Object?>>> smsAuditHistory({int limit = 100}) async {
    final safeLimit = limit.clamp(1, 500).toInt();
    final rows = await _query('sms_audit',
      orderBy: 'occurred_at DESC', limit: safeLimit);
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Future<void> recordSmsDecision({
    required String sender,
    required String fingerprint,
    required String kind,
    required String decision,
    required String reason,
    required int occurredAt,
  }) async {
    final senderKey = _senderKey(sender);
    if (senderKey.isEmpty || fingerprint.isEmpty || occurredAt < 0) return;
    final id = 'audit-${_stableHash('$senderKey|$fingerprint|$occurredAt|$decision')}';
    await _insert('sms_audit', {
      'id': id,
      'sender_key': senderKey,
      'fingerprint': fingerprint,
      'message_kind': kind,
      'decision': decision,
      'reason': reason,
      'occurred_at': occurredAt,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> saveSmsOffer({
    required String sender,
    required String fingerprint,
    required int receivedAt,
    required String maskedBody,
  }) async {
    final senderKey = _senderKey(sender);
    if (senderKey.isEmpty || fingerprint.isEmpty || receivedAt < 0) return;
    final id = 'offer-${_stableHash('$senderKey|$fingerprint|$receivedAt')}';
    await _insert('sms_offers', {
      'id': id,
      'sender_key': senderKey,
      'fingerprint': fingerprint,
      'received_at': receivedAt,
      'masked_body': maskedBody,
      'dismissed': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<List<Map<String, Object?>>> smsOffers({bool includeDismissed = false, int limit = 200}) async {
    final rows = await _query('sms_offers',
      where: includeDismissed ? null : 'dismissed = 0',
      orderBy: 'received_at DESC', limit: limit.clamp(1, 1000).toInt());
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Future<void> dismissSmsOffer(String id) async {
    if (id.trim().isEmpty) return;
    await _update('sms_offers', {'dismissed': 1},
      where: 'id = ?', whereArgs: [id]);
  }

  static const smsMessageKinds = <String>[
    'purchase',
    'billPayment',
    'incomingTransfer',
    'outgoingTransfer',
    'refundOrReversal',
    'cardRepayment',
    'billNotice',
    'security',
    'unknown',
  ];

  String defaultSmsAction(String kind) {
    if (kind == 'security') return 'ignore';
    return 'review';
  }

  Future<Map<String, String>> smsSourceRules(String sender) async {
    final rows = await _query(
      'sms_source_rules',
      columns: ['message_kind', 'action'],
      where: 'sender_key = ?',
      whereArgs: [_senderKey(sender)],
    );
    return {for (final row in rows) row['message_kind'] as String: row['action'] as String};
  }

  Future<String> smsSourceRule(String sender, String kind) async {
    final rules = await smsSourceRules(sender);
    return rules[kind] ?? defaultSmsAction(kind);
  }

  Future<void> setSmsSourceRule(String sender, String kind, String action) async {
    if (!_smsKinds.contains(kind)) throw ArgumentError('Invalid SMS message type');
    if (!{'allow', 'review', 'ignore'}.contains(action)) {
      throw ArgumentError('Invalid SMS processing action');
    }
    if (kind == 'security' && action != 'ignore') {
      throw ArgumentError('Security messages must always be excluded');
    }
    if (kind == 'promotion') {
      throw ArgumentError('Promotions are managed separately and cannot be excluded by sender rules');
    }
    final key = _senderKey(sender);
    if (key.isEmpty) throw ArgumentError('Sender is required');
    await _insert('sms_source_rules', {
      'sender_key': key,
      'message_kind': kind,
      'action': action,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static const _smsKinds = {
    'purchase', 'billPayment', 'incomingTransfer', 'outgoingTransfer',
    'refundOrReversal', 'cardRepayment', 'billNotice', 'security', 'unknown',
  };

  String _senderKey(String sender) => sender.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Sender policies are local to this phone until encrypted sync is implemented.
  Future<List<Map<String, Object?>>> smsSources() async {
    final rows = await _query('sms_sources', orderBy: 'status, display_name');
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Future<void> discoverSmsSources(Iterable<String> senders) async {
    await _db.transaction((txn) async {
      for (final sender in senders) {
        final display = sender.trim();
        if (display.isEmpty) continue;
        await _insertOn(txn, 'sms_sources', {
          'sender_key': _senderKey(display),
          'display_name': display,
          'status': 'pending',
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
  }

  Future<void> setSmsSourceStatus(String sender, String status) async {
    const allowed = {'pending', 'approved', 'paused', 'blocked'};
    if (!allowed.contains(status)) throw ArgumentError('Invalid SMS source status');
    final display = sender.trim();
    if (display.isEmpty) throw ArgumentError('Sender is required');
    await _insert('sms_sources', {
      'sender_key': _senderKey(display),
      'display_name': display,
      'status': status,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Removes only the sender policy. Existing financial entries are untouched.
  Future<void> removeSmsSource(String sender) async {
    await _delete('sms_sources', where: 'sender_key = ?', whereArgs: [_senderKey(sender)]);
  }

  Future<String> smsSourceStatus(String sender) async {
    final rows = await _query('sms_sources',
      columns: ['status'], where: 'sender_key = ?', whereArgs: [_senderKey(sender)], limit: 1);
    return rows.isEmpty ? 'pending' : rows.first['status'] as String;
  }

  void _validateEntry(Entry entry) {
    if (entry.id.trim().isEmpty || entry.id.length > 100) {
      throw ArgumentError('Record ID must contain 1 to 100 characters');
    }
    if (entry.amountCents <= 0 || entry.amountCents > 1000000000000) {
      throw ArgumentError('Amount must be greater than zero and within the supported limit');
    }
    if (entry.category.trim().isEmpty || entry.category.trim().length > 80) {
      throw ArgumentError('Category must contain 1 to 80 characters');
    }
    if (entry.note.length > 500) {
      throw ArgumentError('Note must be 500 characters or fewer');
    }
    if (!isValidEntryDate(entry.date)) {
      throw ArgumentError.value(entry.date, 'date', 'Expected a valid YYYY-MM-DD date');
    }
    if (entry.taxCents < 0 || entry.taxCents > 1000000000000 ||
        (!entry.isIncome && entry.taxCents != 0) ||
        (entry.isIncome && entry.taxCents > entry.amountCents)) {
      throw ArgumentError('Tax must be between zero and the income amount');
    }
    if (entry.updatedAt < 0) {
      throw ArgumentError('Record update timestamp cannot be negative');
    }
    if (entry.billFile.isNotEmpty &&
        (!RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(entry.billFile) ||
            entry.billFile.contains('..'))) {
      throw ArgumentError('Invalid bill attachment name');
    }
  }

  void _validateDue(Due due) {
    if (due.id.trim().isEmpty || due.id.length > 100 ||
        due.title.trim().isEmpty || due.title.trim().length > 120) {
      throw ArgumentError('Bill ID or title is invalid');
    }
    if (due.amountCents <= 0 || due.amountCents > 1000000000000) {
      throw ArgumentError('Bill amount is outside the supported range');
    }
    if (due.minimumCents != null &&
        (due.minimumCents! < 0 || due.minimumCents! > due.amountCents)) {
      throw ArgumentError('Minimum payment must be between zero and the bill amount');
    }
    if (!isValidEntryDate(formatDate(due.date)) || due.updatedAt < 0) {
      throw ArgumentError('Bill date or update timestamp is invalid');
    }
  }

  Future<Map<String, int>> monthlyBudgets(String month) async {
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)) {
      throw ArgumentError.value(month, 'month', 'Expected YYYY-MM');
    }
    final rows = await _query('monthly_budgets',
      columns: ['category', 'amount_cents'],
      where: 'month = ?', whereArgs: [month]);
    return {for (final row in rows)
      row['category'] as String: row['amount_cents'] as int};
  }

  Future<void> saveMonthlyBudget({
    required String month,
    required String category,
    required int amountCents,
  }) async {
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
        category.trim().isEmpty || category.trim().length > 80 ||
        category.trim() == '__income_target__' ||
        amountCents <= 0 || amountCents > 1000000000000) {
      throw ArgumentError('Invalid monthly budget');
    }
    await _insert('monthly_budgets', {
      'month': month, 'category': category.trim(),
      'amount_cents': amountCents,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> saveMonthlyIncomeTarget({
    required String month,
    required int amountCents,
  }) async {
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
        amountCents <= 0 || amountCents > 1000000000000) {
      throw ArgumentError('Invalid monthly income target');
    }
    await _insert('monthly_budgets', {
      'month': month, 'category': '__income_target__',
      'amount_cents': amountCents,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteMonthlyBudget(String month, String category) async {
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
        category.trim().isEmpty) return;
    await _delete('monthly_budgets',
      where: 'month = ? AND category = ?', whereArgs: [month, category]);
  }

  Future<List<Map<String, Object?>>> financialAccounts({String? type, bool includeInactive = false}) async {
    final clauses = <String>[];
    final args = <Object?>[];
    if (!includeInactive) clauses.add('active = 1');
    if (type != null) { clauses.add('account_type = ?'); args.add(type); }
    final rows = await _query('financial_accounts',
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'account_type, name');
    final visible = <Map<String, Object?>>[];
    for (final row in rows) {
      final permission = await _access.authorize(
        workspaceId: workspace.workspaceId,
        memberId: workspace.memberId,
        action: WorkspaceAction.readRecord,
        accountId: row['id'] as String,
      );
      if (permission.allowed) visible.add(Map<String, Object?>.from(row));
    }
    return visible;
  }

  Future<void> saveFinancialAccount(Map<String, Object?> account) async {
    const types = {'creditCard', 'loan', 'lease'};
    final type = account['account_type'];
    final name = (account['name'] as String? ?? '').trim();
    final id = (account['id'] as String? ?? '').trim();
    final original = account['original_amount_cents'];
    final outstanding = account['outstanding_cents'];
    final updated = account['updated_at'];
    if (!types.contains(type) ||
        !RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id) ||
        name.isEmpty || name.length > 120 ||
        account['provider'] is! String ||
        (account['provider'] as String).length > 120 ||
        original is! int || original <= 0 || original > 1000000000000 ||
        outstanding is! int || outstanding < 0 || outstanding > 1000000000000 ||
        updated is! int || updated < 0) {
      throw ArgumentError('Invalid financial account details');
    }
    if (type == 'creditCard') {
      final limit = account['credit_limit_cents'];
      final statementDay = account['statement_day'];
      final dueDay = account['due_day'];
      if (limit is! int || limit < original || limit > 1000000000000 || outstanding > limit || statementDay is! int ||
          statementDay < 1 || statementDay > 31 || dueDay is! int ||
          dueDay < 1 || dueDay > 31) {
        throw ArgumentError('Credit cards require a valid limit, statement day and due day');
      }
    }
    if (type != 'creditCard' && outstanding > original) {
      throw ArgumentError('Outstanding balance cannot exceed the original loan amount');
    }
    if (account['monthly_payment_cents'] != null &&
        (account['monthly_payment_cents'] is! int || (account['monthly_payment_cents'] as int) < 0 || (account['monthly_payment_cents'] as int) > 1000000000000)) {
      throw ArgumentError('Monthly payment must be zero or greater');
    }
    if (account['interest_rate_bps'] != null &&
        (account['interest_rate_bps'] is! int || (account['interest_rate_bps'] as int) < 0 || (account['interest_rate_bps'] as int) > 100000)) {
      throw ArgumentError('Interest rate is invalid');
    }
    final start = account['start_date'];
    final end = account['end_date'];
    if (start is! String || !isValidEntryDate(start) ||
        (end != null && (end is! String || !isValidEntryDate(end) || end.compareTo(start) < 0))) {
      throw ArgumentError('Account dates are invalid');
    }
    await _db.transaction((txn) async {
      final existing = await _queryOn(txn, 'financial_accounts',
        columns: ['id'], where: 'id = ?', whereArgs: [id], limit: 1);
      final access = WorkspaceAccessRepository(txn);
      if (existing.isEmpty) {
        final permission = await access.authorize(
          workspaceId: workspace.workspaceId,
          memberId: workspace.memberId,
          action: WorkspaceAction.manageMembers,
        );
        if (!permission.allowed) {
          throw StateError('Only workspace owners or admins can create financial accounts.');
        }
      } else {
        final permission = await access.authorize(
          workspaceId: workspace.workspaceId,
          memberId: workspace.memberId,
          action: WorkspaceAction.writeRecord,
          accountId: id,
        );
        if (!permission.allowed) throw StateError('You cannot edit this financial account.');
      }
      await _insertOn(txn, 'financial_accounts', account,
        conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<void> archiveFinancialAccount(String id) async {
    if (id.trim().isEmpty) return;
    await _db.transaction((txn) async {
      final permission = await WorkspaceAccessRepository(txn).authorize(
        workspaceId: workspace.workspaceId,
        memberId: workspace.memberId,
        action: WorkspaceAction.writeRecord,
        accountId: id,
      );
      if (!permission.allowed) throw StateError('You cannot archive this financial account.');
      await _updateOn(txn, 'financial_accounts', {
        'active': 0, 'updated_at': DateTime.now().millisecondsSinceEpoch,
      }, where: 'id = ?', whereArgs: [id]);
    });
  }

  /// Applies a payment and updates the outstanding balance in one transaction.
  /// Repeated payment IDs are ignored, preventing duplicate balance reductions.
  Future<bool> recordAccountPayment(Map<String, Object?> payment) async {
    final id = payment['id'];
    final accountId = payment['account_id'];
    final amount = payment['amount_cents'];
    final date = payment['payment_date'];
    final reference = payment['reference'] ?? '';
    final note = payment['note'] ?? '';
    final updatedAt = payment['updated_at'];
    if (id is! String || !RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id) ||
        accountId is! String || !RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(accountId) ||
        amount is! int || amount <= 0 || amount > 1000000000000 ||
        date is! String || !isValidEntryDate(date) ||
        reference is! String || reference.length > 120 ||
        note is! String || note.length > 500 ||
        updatedAt is! int || updatedAt < 0) {
      throw ArgumentError('Invalid payment details');
    }
    return _db.transaction((txn) async {
      final permission = await WorkspaceAccessRepository(txn).authorize(
        workspaceId: workspace.workspaceId,
        memberId: workspace.memberId,
        action: WorkspaceAction.writeRecord,
        accountId: accountId,
      );
      if (!permission.allowed) throw StateError('You cannot record a payment for this account.');
      final duplicate = await _queryOn(txn, 'account_payments',
        where: 'id = ?', whereArgs: [id], limit: 1);
      if (duplicate.isNotEmpty) {
        final existing = duplicate.first;
        final same = existing['account_id'] == accountId &&
            existing['amount_cents'] == amount &&
            existing['payment_date'] == date &&
            existing['reference'] == reference.trim() &&
            existing['note'] == note.trim();
        if (!same) throw StateError('Payment ID already exists with different details.');
        return false;
      }
      final accounts = await _queryOn(txn, 'financial_accounts',
        columns: ['outstanding_cents', 'active', 'updated_at'],
        where: 'id = ?', whereArgs: [accountId], limit: 1);
      if (accounts.isEmpty || accounts.first['active'] != 1) {
        throw StateError('The selected financial account is unavailable.');
      }
      final outstanding = accounts.first['outstanding_cents'] as int;
      if (amount > outstanding) {
        throw ArgumentError('Payment cannot exceed the current outstanding balance.');
      }
      final previousUpdated = accounts.first['updated_at'] as int;
      final accountUpdated = updatedAt > previousUpdated ? updatedAt : previousUpdated + 1;
      await _insertOn(txn, 'account_payments', {
        'id': id, 'account_id': accountId, 'amount_cents': amount,
        'payment_date': date, 'reference': reference.trim(),
        'note': note.trim(), 'updated_at': updatedAt,
      });
      await _updateOn(txn, 'financial_accounts', {
        'outstanding_cents': outstanding - amount,
        'updated_at': accountUpdated,
      }, where: 'id = ?', whereArgs: [accountId]);
      return true;
    });
  }

  Future<List<Map<String, Object?>>> accountPayments(String accountId) async {
    if (accountId.trim().isEmpty) return [];
    return _db.transaction((txn) async {
      final permission = await WorkspaceAccessRepository(txn).authorize(
        workspaceId: workspace.workspaceId,
        memberId: workspace.memberId,
        action: WorkspaceAction.readRecord,
        accountId: accountId,
      );
      if (!permission.allowed) throw StateError('You cannot view payments for this account.');
      final rows = await _queryOn(txn, 'account_payments',
        where: 'account_id = ?', whereArgs: [accountId],
        orderBy: 'payment_date DESC, updated_at DESC');
      return rows.map((row) => Map<String, Object?>.from(row)).toList();
    });
  }

  Future<List<Map<String, Object?>>> recurringBills({bool includeInactive = false}) async {
    final rows = await _query('recurring_bills',
      where: includeInactive ? null : 'active = 1',
      orderBy: 'next_due_date');
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Future<void> saveRecurringBill(Map<String, Object?> bill) async {
    final id = bill['id'];
    final title = bill['title'];
    final amount = bill['amount_cents'];
    final dueDay = bill['due_day'];
    final minimum = bill['minimum_cents'];
    final nextDate = bill['next_due_date'];
    final active = bill['active'] ?? 1;
    final updatedAt = bill['updated_at'];
    if (id is! String || !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(id) ||
        title is! String || title.trim().isEmpty || title.length > 120 ||
        amount is! int || amount <= 0 || amount > 1000000000000 ||
        dueDay is! int || dueDay < 1 || dueDay > 31 ||
        (minimum != null && (minimum is! int || minimum < 0 || minimum > amount)) ||
        nextDate is! String || !isValidEntryDate(nextDate) ||
        active is! int || !{0, 1}.contains(active) ||
        updatedAt is! int || updatedAt < 0) {
      throw ArgumentError('Invalid recurring bill details');
    }
    await _insert('recurring_bills', {
      'id': id, 'title': title.trim(), 'amount_cents': amount,
      'due_day': dueDay, 'minimum_cents': minimum,
      'next_due_date': nextDate, 'active': active, 'updated_at': updatedAt,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> archiveRecurringBill(String id) async {
    if (id.trim().isEmpty) return;
    await _update('recurring_bills', {
      'active': 0, 'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: [id]);
  }

  DateTime _nextMonthlyDue(DateTime current, int day) {
    final firstNextMonth = DateTime(current.year, current.month + 1, 1);
    final lastDay = DateTime(firstNextMonth.year, firstNextMonth.month + 1, 0).day;
    return DateTime(firstNextMonth.year, firstNextMonth.month,
      day > lastDay ? lastDay : day);
  }

  /// Creates deterministic unpaid due records through [through]. Safe to rerun.
  Future<int> generateRecurringDues({DateTime? through}) async {
    final cutoff = through ?? DateTime.now().add(const Duration(days: 90));
    return _db.transaction((txn) async {
      final templates = await _queryOn(txn, 'recurring_bills',
        where: 'active = 1', orderBy: 'next_due_date');
      var created = 0;
      for (final template in templates) {
        final id = template['id'] as String;
        final title = template['title'] as String;
        final amount = template['amount_cents'] as int;
        final minimum = template['minimum_cents'] as int?;
        final day = template['due_day'] as int;
        var next = DateTime.parse(template['next_due_date'] as String);
        while (!next.isAfter(DateTime(cutoff.year, cutoff.month, cutoff.day))) {
          final dueId = 'rec-$id-${formatDate(next)}';
          final inserted = await _insertOn(txn, 'dues', {
            'id': dueId, 'title': title, 'amount_cents': amount,
            'date': formatDate(next), 'minimum_cents': minimum,
            'paid': 0, 'deleted': 0,
            'updated_at': DateTime.now().millisecondsSinceEpoch,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          if (inserted > 0) created++;
          next = _nextMonthlyDue(next, day);
        }
        await _updateOn(txn, 'recurring_bills', {
          'next_due_date': formatDate(next),
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        }, where: 'id = ?', whereArgs: [id]);
      }
      return created;
    });
  }

  /// Unpaid bills, earliest first.
  Future<List<Due>> unpaidDues() async {
    final rows = await _query(
      'dues',
      where: 'paid = 0 AND deleted = 0',
      orderBy: 'date',
    );
    return rows.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList();
  }

  Future<void> saveDue(Due due) async {
    _validateDue(due);
    await _db.transaction((txn) async {
      final rows = await _queryOn(txn, 
        'dues',
        columns: ['updated_at'],
        where: 'id = ?',
        whereArgs: [due.id],
        limit: 1,
      );
      final row = due.toMap();
      if (rows.isNotEmpty) {
        final previous = rows.first['updated_at'] as int;
        if ((row['updated_at'] as int) <= previous) {
          row['updated_at'] = previous + 1;
        }
      }
      await _insertOn(txn, 'dues', row, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Refreshes a bill from a newer statement without undoing paid/deleted flags.
  Future<void> refreshDueFromSms(Due due) async {
    _validateDue(due);
    await _db.transaction((txn) async {
      final rows = await _queryOn(txn, 
        'dues',
        where: 'id = ?',
        whereArgs: [due.id],
        limit: 1,
      );
      if (rows.isEmpty) {
        await _insertOn(txn, 'dues', due.toMap());
        return;
      }
      final old = Due.fromMap(Map<String, Object?>.from(rows.first));
      if (old.paid || old.deleted || due.updatedAt <= old.updatedAt) return;
      await _updateOn(txn, 
        'dues',
        Due(
          id: due.id,
          title: due.title,
          amountCents: due.amountCents,
          date: due.date,
          minimumCents: due.minimumCents,
          paid: old.paid,
          deleted: old.deleted,
          updatedAt: due.updatedAt,
        ).toMap(),
        where: 'id = ?',
        whereArgs: [due.id],
      );
    });
  }

  Future<void> _requireWorkspaceOwner(
    String operation, {
    DatabaseExecutor? executor,
  }) async {
    final permission = await WorkspaceAccessRepository(executor ?? _db).authorize(
      workspaceId: workspace.workspaceId,
      memberId: workspace.memberId,
      action: WorkspaceAction.manageWorkspace,
    );
    if (!permission.allowed) {
      throw StateError('Only the active workspace owner can $operation.');
    }
  }

  /// Reads every financial table in one transaction for a consistent snapshot.
  Future<Backup> backup() async {
    return _db.transaction((txn) async {
        await _requireWorkspaceOwner(
          'create a complete financial backup', executor: txn,
        );
        final entries = await _queryOn(txn, 'entries');
        final dues = await _queryOn(txn, 'dues');
        final accounts = await _queryOn(txn, 'financial_accounts');
        final payments = await _queryOn(txn, 'account_payments');
        final recurring = await _queryOn(txn, 'recurring_bills');
        final budgets = await _queryOn(txn, 'monthly_budgets');
        return Backup(
          entries.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList(),
          dues.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList(),
          financialAccounts: accounts.map((row) => Map<String, Object?>.from(row)).toList(),
          accountPayments: payments.map((row) => Map<String, Object?>.from(row)).toList(),
          recurringBills: recurring.map((row) => Map<String, Object?>.from(row)).toList(),
          monthlyBudgets: budgets.map((row) => Map<String, Object?>.from(row)).toList(),
        );
      });
  }

  /// Merges a validated backup atomically. Newer local rows always win.
  Future<int> restore(Backup backup) async {
    await _requireWorkspaceOwner('restore a financial backup');
    for (final entry in backup.entries) {
      _validateEntry(entry);
    }
    for (final due in backup.dues) {
      _validateDue(due);
    }
    if (backup.entries.map((e) => e.id).toSet().length != backup.entries.length ||
        backup.dues.map((d) => d.id).toSet().length != backup.dues.length) {
      throw ArgumentError('Backup contains duplicate record IDs');
    }
    final accountIds = <String>{};
    for (final a in backup.financialAccounts) {
      final id = a['id'];
      final type = a['account_type'];
      final original = a['original_amount_cents'];
      final outstanding = a['outstanding_cents'];
      if (id is! String || id.trim().isEmpty || !accountIds.add(id) ||
          !{'creditCard', 'loan', 'lease'}.contains(type) ||
          a['name'] is! String || (a['name'] as String).trim().isEmpty ||
          a['provider'] is! String || original is! int || original <= 0 ||
          outstanding is! int || outstanding < 0 ||
          a['active'] is! int || !{0, 1}.contains(a['active']) ||
          a['updated_at'] is! int || (a['updated_at'] as int) < 0 ||
          a['start_date'] is! String || !isValidEntryDate(a['start_date'] as String) ||
          (a['end_date'] != null && (a['end_date'] is! String ||
              !isValidEntryDate(a['end_date'] as String)))) {
        throw ArgumentError('Backup contains an invalid financial account');
      }
      if (type == 'creditCard') {
        if (a['credit_limit_cents'] is! int ||
            (a['credit_limit_cents'] as int) < outstanding ||
            a['statement_day'] is! int || (a['statement_day'] as int) < 1 ||
            (a['statement_day'] as int) > 31 ||
            a['due_day'] is! int || (a['due_day'] as int) < 1 ||
            (a['due_day'] as int) > 31) {
          throw ArgumentError('Backup contains an invalid credit card');
        }
      } else if (outstanding > original) {
        throw ArgumentError('Backup contains an invalid loan balance');
      }
    }
    final paymentIds = <String>{};
    for (final p in backup.accountPayments) {
      if (p['id'] is! String || (p['id'] as String).trim().isEmpty ||
          !paymentIds.add(p['id'] as String) ||
          p['account_id'] is! String || !accountIds.contains(p['account_id']) ||
          p['amount_cents'] is! int || (p['amount_cents'] as int) <= 0 ||
          p['payment_date'] is! String || !isValidEntryDate(p['payment_date'] as String) ||
          p['reference'] is! String || p['note'] is! String ||
          p['updated_at'] is! int || (p['updated_at'] as int) < 0) {
        throw ArgumentError('Backup contains an invalid account payment');
      }
    }
    final recurringIds = <String>{};
    for (final r in backup.recurringBills) {
      if (r['id'] is! String || (r['id'] as String).trim().isEmpty ||
          !recurringIds.add(r['id'] as String) ||
          r['title'] is! String || (r['title'] as String).trim().isEmpty ||
          r['amount_cents'] is! int || (r['amount_cents'] as int) <= 0 ||
          r['due_day'] is! int || (r['due_day'] as int) < 1 ||
          (r['due_day'] as int) > 31 ||
          (r['minimum_cents'] != null && (r['minimum_cents'] is! int ||
              (r['minimum_cents'] as int) < 0 ||
              (r['minimum_cents'] as int) > (r['amount_cents'] as int))) ||
          r['next_due_date'] is! String ||
          !isValidEntryDate(r['next_due_date'] as String) ||
          r['active'] is! int || !{0, 1}.contains(r['active']) ||
          r['updated_at'] is! int || (r['updated_at'] as int) < 0) {
        throw ArgumentError('Backup contains an invalid recurring bill');
      }
    }

    final budgetKeys = <String>{};
    for (final budget in backup.monthlyBudgets) {
      final month = budget['month'];
      final category = budget['category'];
      final amount = budget['amount_cents'];
      if (month is! String ||
          !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
          category is! String || category.trim().isEmpty ||
          category.length > 80 || amount is! int || amount <= 0 ||
          budget['updated_at'] is! int || (budget['updated_at'] as int) < 0 ||
          !budgetKeys.add('$month|$category')) {
        throw ArgumentError('Backup contains an invalid monthly budget');
      }
    }

    return _db.transaction((txn) async {
      await _requireWorkspaceOwner('restore a financial backup', executor: txn);
      var changed = 0;

      Future<void> merge(String table, Map<String, Object?> row) async {
        final old = await _queryOn(txn, 
          table,
          where: 'id = ?',
          whereArgs: [row['id']],
          limit: 1,
        );
        if (old.isNotEmpty) {
          final oldRow = Map<String, Object?>.from(old.first);
          final oldTime = oldRow['updated_at'] as int;
          final newTime = row['updated_at'] as int;
          if (oldTime > newTime) return;
          if (oldTime == newTime) {
            final identical = row.keys.every((key) => oldRow[key] == row[key]);
            if (!identical) {
              throw StateError(
                'Backup conflicts with a local record updated at the same time.',
              );
            }
            return;
          }
        }
        await _insertOn(txn, table, row, conflictAlgorithm: ConflictAlgorithm.replace);
        changed++;
      }

      for (final entry in backup.entries) {
        await merge('entries', entry.toMap());
      }
      for (final due in backup.dues) {
        await merge('dues', due.toMap());
      }
      for (final account in backup.financialAccounts) {
        await merge('financial_accounts', account);
      }
      for (final payment in backup.accountPayments) {
        await merge('account_payments', payment);
      }
      for (final bill in backup.recurringBills) {
        await merge('recurring_bills', bill);
      }
      for (final budget in backup.monthlyBudgets) {
        final old = await _queryOn(txn, 'monthly_budgets',
          where: 'month = ? AND category = ?',
          whereArgs: [budget['month'], budget['category']], limit: 1);
        if (old.isNotEmpty) {
          final oldRow = old.first;
          final oldTime = oldRow['updated_at'] as int;
          final newTime = budget['updated_at'] as int;
          if (oldTime > newTime) continue;
          if (oldTime == newTime && oldRow['amount_cents'] != budget['amount_cents']) {
            throw StateError('Backup conflicts with a local monthly budget updated at the same time.');
          }
          if (oldTime == newTime) continue;
        }
        await _insertOn(txn, 'monthly_budgets', budget, conflictAlgorithm: ConflictAlgorithm.replace);
        changed++;
      }
      return changed;
    });
  }

  /// Records for one month, newest first. [month] must be YYYY-MM.
  Future<List<Entry>> month(String month) async {
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)) {
      throw ArgumentError.value(month, 'month', 'Expected a valid YYYY-MM month');
    }
    final rows = await _query(
      'entries',
      where: 'deleted = 0 AND date LIKE ?',
      whereArgs: ['$month-%'],
      orderBy: 'date DESC, updated_at DESC',
    );
    return rows.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList();
  }

  Future<List<Entry>> all() async {
    final rows = await _query(
      'entries',
      where: 'deleted = 0',
      orderBy: 'date DESC, updated_at DESC',
    );
    return rows.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList();
  }

  /// Loads a bounded page of transactions directly from SQLite.
  /// Filtering and sorting happen in the database to avoid loading the full
  /// ledger into memory on lower-spec Android devices.
  Future<List<Entry>> entriesPage({
    int limit = 50,
    int offset = 0,
    String query = '',
    String type = 'All',
  }) async {
    if (!const {'All', 'Income', 'Expense'}.contains(type)) {
      throw ArgumentError.value(type, 'type', 'Unsupported transaction type');
    }
    if (offset < 0) throw ArgumentError.value(offset, 'offset');
    final safeLimit = limit.clamp(1, 100).toInt();
    final filters = <String>['deleted = 0'];
    final args = <Object?>[];
    if (type == 'Income' || type == 'Expense') {
      filters.add('is_income = ?');
      args.add(type == 'Income' ? 1 : 0);
    }
    final term = query.trim();
    if (term.isNotEmpty) {
      final pattern = '%$term%';
      filters.add('(category LIKE ? OR note LIKE ? OR date LIKE ?)');
      args.addAll([pattern, pattern, pattern]);
    }
    final rows = await _query(
      'entries',
      where: filters.join(' AND '),
      whereArgs: args,
      orderBy: 'date DESC, updated_at DESC, id DESC',
      limit: safeLimit,
      offset: offset,
    );
    return rows.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList();
  }

  /// Includes deleted IDs so an imported SMS cannot resurrect a deleted item.
  Future<Set<String>> allIds() async {
    final rows = await _query('entries', columns: ['id']);
    return rows.map((row) => row['id'] as String).toSet();
  }

  Future<void> save(Entry entry) async {
    _validateEntry(entry);
    await _db.transaction((txn) async {
      final rows = await _queryOn(txn, 
        'entries',
        columns: ['updated_at'],
        where: 'id = ?',
        whereArgs: [entry.id],
        limit: 1,
      );
      final row = entry.toMap();
      if (rows.isNotEmpty) {
        final previous = rows.first['updated_at'] as int;
        if ((row['updated_at'] as int) <= previous) {
          row['updated_at'] = previous + 1;
        }
      }
      await _insertOn(txn, 'entries', row, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Inserts a batch of new transactions atomically. Existing IDs are ignored,
  /// so re-running the same SMS import is safe and does not duplicate records.
  Future<int> saveNewEntries(List<Entry> entries) {
    final ids = <String>{};
    for (final entry in entries) {
      _validateEntry(entry);
      if (!ids.add(entry.id)) {
        throw ArgumentError('Duplicate record ID in import batch');
      }
    }
    return _db.transaction((txn) async {
      var inserted = 0;
      for (final entry in entries) {
        final rowId = await _insertOn(txn, 
          'entries',
          entry.toMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (rowId > 0) inserted++;
      }
      return inserted;
    });
  }

  Future<void> delete(String id) async {
    if (id.trim().isEmpty) throw ArgumentError('Record ID is required');
    await _db.transaction((txn) async {
      final rows = await _queryOn(txn, 
        'entries',
        columns: ['updated_at', 'deleted'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty || rows.first['deleted'] == 1) return;
      final previous = rows.first['updated_at'] as int;
      final now = DateTime.now().millisecondsSinceEpoch;
      await _updateOn(txn, 
        'entries',
        {'deleted': 1, 'updated_at': now > previous ? now : previous + 1},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  File billFile(String name) {
    if (name.isEmpty ||
        p.basename(name) != name ||
        name.contains('..') ||
        !RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(name)) {
      throw ArgumentError('Invalid bill attachment name');
    }
    return File(p.join(billDir.path, name));
  }

  Future<String> keepBill(String sourcePath) async {
    final key = _dataKey;
    if (key == null) throw StateError('Encrypted attachment key is unavailable.');
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Selected bill photo no longer exists', sourcePath);
    }
    final name = newId() + '.enc';
    await _attachments.write(
      destination: billFile(name),
      clearBytes: await source.readAsBytes(),
      dataKey: key,
      attachmentId: name,
      workspaceId: workspace.workspaceId,
    );
    return name;
  }

  Future<Uint8List> readBill(String name) async {
    final key = _dataKey;
    if (key == null) throw StateError('Encrypted attachment key is unavailable.');
    final bytes = await _attachments.read(
      source: billFile(name), dataKey: key, attachmentId: name,
      workspaceId: workspace.workspaceId,
    );
    return Uint8List.fromList(bytes);
  }

  Future<void> removeBill(String name) async {
    if (name.isEmpty) return;
    final file = billFile(name);
    if (await file.exists()) await file.delete();
  }


  /// Creates a consistent, versioned logical snapshot of every application
  /// table plus decrypted attachment bytes. The caller must encrypt the
  /// returned bytes before writing them outside private app storage.
  Future<Uint8List> createRecoveryPayload() async {
    await _requireWorkspaceOwner('create a full-device recovery backup');
    final snapshot = await _db.transaction((txn) async {
      await _requireWorkspaceOwner(
        'create a full-device recovery backup', executor: txn,
      );
      final tableRows = await txn.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
      );
      final tables = <String, List<Map<String, Object?>>>{};
      for (final item in tableRows) {
        final name = item['name'] as String;
        final rows = await _queryOn(txn, name);
        tables[name] = rows.map((row) => Map<String, Object?>.from(row)).toList();
      }
      return tables;
    });

    final attachmentNames = <String>{};
    for (final row in snapshot['entries'] ?? const <Map<String, Object?>>[]) {
      final name = row['bill_file'];
      if (name is String && name.isNotEmpty) attachmentNames.add(name);
    }

    final attachments = <Map<String, Object?>>[];
    for (final name in attachmentNames) {
      final clearBytes = await readBill(name);
      final digest = await Sha256().hash(clearBytes);
      attachments.add({
        'id': name,
        'sha256': digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        'bytes': base64Encode(clearBytes),
      });
    }

    final payload = <String, Object?>{
      'app': 'finance_app',
      'format': 1,
      'schema_version': await _db.getVersion(),
      'exported_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      'tables': snapshot,
      'attachments': attachments,
    };
    final encoded = utf8.encode(jsonEncode(payload));
    if (encoded.isEmpty || encoded.length > _maxRecoveryPayloadBytes) {
      throw StateError('The backup exceeds the supported 64 MiB payload limit.');
    }
    return Uint8List.fromList(encoded);
  }

  /// Replaces all application records atomically after validating the complete
  /// payload. Attachments are re-encrypted with this installation's DEK.
  Future<int> restoreRecoveryPayload(Uint8List payloadBytes) async {
    await _requireWorkspaceOwner('replace workspace data from a recovery backup');
    if (payloadBytes.isEmpty || payloadBytes.length > _maxRecoveryPayloadBytes) {
      throw const FormatException('Backup payload size is invalid.');
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(payloadBytes));
    } on FormatException {
      throw const FormatException('Backup payload is not valid UTF-8 JSON.');
    }
    if (decoded is! Map ||
        decoded['app'] != 'finance_app' ||
        decoded['format'] != 1 ||
        decoded['schema_version'] != await _db.getVersion() ||
        decoded['exported_at'] is! int ||
        (decoded['exported_at'] as int) < 0 ||
        decoded['tables'] is! Map ||
        decoded['attachments'] is! List) {
      throw const FormatException('Backup format or database schema is not supported by this app version.');
    }

    final currentRows = await _db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
    );
    final currentTables = currentRows.map((r) => r['name'] as String).toList();
    final rawTables = Map<String, dynamic>.from(decoded['tables'] as Map);
    if (rawTables.keys.toSet().difference(currentTables.toSet()).isNotEmpty ||
        currentTables.toSet().difference(rawTables.keys.toSet()).isNotEmpty) {
      throw const FormatException('Backup table inventory does not match this app version.');
    }

    final tables = <String, List<Map<String, Object?>>>{};
    for (final table in currentTables) {
      final rawRows = rawTables[table];
      if (rawRows is! List || rawRows.length > 1000000) {
        throw const FormatException('Backup contains an invalid table.');
      }
      final columnRows = await _db.rawQuery('PRAGMA table_info("$table")');
      final allowedColumns = columnRows.map((column) => column['name'] as String).toSet();
      tables[table] = rawRows.map((row) {
        if (row is! Map ||
            row.keys.any((key) => key is! String || !allowedColumns.contains(key)) ||
            row.values.any((value) =>
                value is Map || value is List || value is bool)) {
          throw const FormatException('Backup contains an invalid database row.');
        }
        return Map<String, Object?>.from(row);
      }).toList();
    }

    bool safeAttachmentId(String id) {
      if (id.isEmpty || id.length > 128 || id.contains('..') || p.basename(id) != id) return false;
      return id.codeUnits.every((c) =>
          (c >= 48 && c <= 57) || (c >= 65 && c <= 90) ||
          (c >= 97 && c <= 122) || c == 46 || c == 95 || c == 45);
    }

    final attachmentRows = <String, List<int>>{};
    for (final item in decoded['attachments'] as List) {
      if (item is! Map ||
          item['id'] is! String ||
          item['bytes'] is! String ||
          item['sha256'] is! String) {
        throw const FormatException('Backup contains an invalid attachment entry.');
      }
      final id = item['id'] as String;
      if (!safeAttachmentId(id) || attachmentRows.containsKey(id)) {
        throw const FormatException('Backup contains an unsafe or duplicate attachment ID.');
      }
      final bytes = base64Decode(item['bytes'] as String);
      final digest = await Sha256().hash(bytes);
      final actualHash = digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      if (actualHash != item['sha256']) {
        throw const FormatException('Backup attachment integrity check failed.');
      }
      attachmentRows[id] = bytes;
    }

    final referenced = <String>{};
    for (final row in tables['entries'] ?? const <Map<String, Object?>>[]) {
      final name = row['bill_file'];
      if (name is String && name.isNotEmpty) referenced.add(name);
    }
    if (!referenced.containsAll(attachmentRows.keys) ||
        !attachmentRows.keys.toSet().containsAll(referenced)) {
      throw const FormatException('Backup attachment manifest does not match its transaction records.');
    }

    final key = _dataKey;
    if (key == null) throw StateError('Encrypted attachment key is unavailable.');
    final staged = Directory(billDir.path + '.restore-tmp');
    if (await staged.exists()) await staged.delete(recursive: true);
    await staged.create(recursive: true);

    final previousAttachmentNames = <String>{};
    final previousRows = await _query('entries', columns: ['bill_file']);
    for (final row in previousRows) {
      final name = row['bill_file'];
      if (name is String && name.isNotEmpty) previousAttachmentNames.add(name);
    }

    final replacementIds = <String, String>{};
    final installedFiles = <File>[];
    try {
      for (final entry in attachmentRows.entries) {
        final replacementId = newId() + '.enc';
        replacementIds[entry.key] = replacementId;
        await _attachments.write(
          destination: File(p.join(staged.path, replacementId)),
          clearBytes: entry.value,
          dataKey: key,
          attachmentId: replacementId,
          workspaceId: workspace.workspaceId,
        );
      }

      for (final entry in replacementIds.entries) {
        final source = File(p.join(staged.path, entry.value));
        final destination = billFile(entry.value);
        await source.rename(destination.path);
        installedFiles.add(destination);
      }

      final restoredEntries = tables['entries'];
      if (restoredEntries != null) {
        for (final row in restoredEntries) {
          final oldName = row['bill_file'];
          if (oldName is String && oldName.isNotEmpty) {
            final replacementId = replacementIds[oldName];
            if (replacementId == null) {
              throw const FormatException('A transaction references a missing attachment.');
            }
            row['bill_file'] = replacementId;
          }
        }
      }

      try {
        // Workspace identity and membership are local security state. A
        // recovery restore must never replace them or temporarily remove the
        // active personal workspace required by the database isolation triggers.
        const localWorkspaceTables = <String>{
          'workspaces',
          'workspace_members',
          'workspace_devices',
          'workspace_account_visibility',
          'workspace_migration_state',
        };
        final activePersonal = await _query(
          'workspaces',
          columns: ['workspace_id'],
          where: "workspace_type='personal' AND status='active'",
        );
        if (activePersonal.length != 1) {
          throw StateError('Cannot restore without exactly one active personal workspace.');
        }
        final personalWorkspaceId = activePersonal.single['workspace_id'] as String;
        for (final table in WorkspaceSchema.scopedTables) {
          final rows = tables[table];
          if (rows == null) continue;
          for (final row in rows) {
            if (row['workspace_id'] != personalWorkspaceId) {
              throw const FormatException(
                'Backup contains records outside this device personal workspace.',
              );
            }
          }
        }

        await _db.transaction((txn) async {
          await _requireWorkspaceOwner(
            'replace workspace data from a recovery backup', executor: txn,
          );
          // Delete only application data. Keep local workspace identity and
          // authorization metadata intact throughout the replacement.
          for (final table in currentTables.reversed) {
            if (localWorkspaceTables.contains(table)) continue;
            await _deleteOn(txn, table);
          }
          // The workspace registry remains present, so personal-only triggers
          // can validate every inserted record during restore.
          for (final table in currentTables) {
            if (localWorkspaceTables.contains(table)) continue;
            for (final row in tables[table]!) {
              await _insertOn(txn, table, row);
            }
          }
        });
      } catch (_) {
        for (final file in installedFiles) {
          if (await file.exists()) await file.delete();
        }
        rethrow;
      }

      for (final oldName in previousAttachmentNames) {
        try {
          final oldFile = billFile(oldName);
          if (await oldFile.exists()) await oldFile.delete();
        } catch (_) {}
      }
    } catch (_) {
      for (final file in installedFiles) {
        if (await file.exists()) await file.delete();
      }
      rethrow;
    } finally {
      if (await staged.exists()) {
        try { await staged.delete(recursive: true); } catch (_) {}
      }
    }
    return tables.values.fold<int>(0, (count, rows) => count + rows.length);
  }


  bool _isWorkspaceScoped(String table) =>
      WorkspaceSchema.scopedTables.contains(table);

  ({String? where, List<Object?>? whereArgs}) _scopePredicate(
    String table,
    String? where,
    List<Object?>? whereArgs,
  ) {
    if (!_isWorkspaceScoped(table)) {
      return (where: where, whereArgs: whereArgs);
    }
    return (
      where: where == null ? 'workspace_id = ?' : '($where) AND workspace_id = ?',
      whereArgs: [...?whereArgs, workspace.workspaceId],
    );
  }

  Map<String, Object?> _scopeValues(
    String table,
    Map<String, Object?> values,
  ) {
    if (!_isWorkspaceScoped(table)) return values;
    final suppliedWorkspace = values['workspace_id'];
    if (suppliedWorkspace != null && suppliedWorkspace != workspace.workspaceId) {
      throw StateError('Write rejected: record belongs to a different workspace.');
    }
    return {...values, 'workspace_id': workspace.workspaceId};
  }

  Future<List<Map<String, Object?>>> _query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) => _queryOn(_db, table,
    distinct: distinct, columns: columns, where: where, whereArgs: whereArgs,
    groupBy: groupBy, having: having, orderBy: orderBy,
    limit: limit, offset: offset);

  Future<List<Map<String, Object?>>> _queryOn(
    DatabaseExecutor executor,
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) {
    final scoped = _scopePredicate(table, where, whereArgs);
    return executor.query(table, distinct: distinct, columns: columns,
      where: scoped.where, whereArgs: scoped.whereArgs,
      groupBy: groupBy, having: having, orderBy: orderBy,
      limit: limit, offset: offset);
  }

  Future<int> _insert(
    String table,
    Map<String, Object?> values, {
    ConflictAlgorithm? conflictAlgorithm,
  }) => _insertOn(_db, table, values, conflictAlgorithm: conflictAlgorithm);

  Future<int> _insertOn(
    DatabaseExecutor executor,
    String table,
    Map<String, Object?> values, {
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    var safeValues = _scopeValues(table, values);
    if (_isWorkspaceScoped(table)) {
      safeValues = {
        ...safeValues,
        if (safeValues['device_id'] == null) 'device_id': workspace.deviceId,
        if (safeValues['created_by'] == null) 'created_by': workspace.memberId,
      };
    }
    if (_isWorkspaceScoped(table) &&
        conflictAlgorithm == ConflictAlgorithm.replace) {
      final info = await executor.rawQuery('PRAGMA table_info("$table")');
      final primaryKeys = info
          .where((column) => (column['pk'] as int? ?? 0) > 0)
          .toList()
        ..sort((a, b) => (a['pk'] as int).compareTo(b['pk'] as int));
      if (primaryKeys.isNotEmpty &&
          primaryKeys.every((column) => safeValues.containsKey(column['name']))) {
        final where = primaryKeys.map((column) => '"${column['name']}" = ?').toList();
        final whereArgs = primaryKeys.map((column) => safeValues[column['name']]).toList();
        final existing = await executor.query(
          table,
          where: '(${where.join(' AND ')}) AND workspace_id = ?',
          whereArgs: [...whereArgs, workspace.workspaceId],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          final previous = existing.single;
          if (previous['record_id'] != null) {
            safeValues['record_id'] = previous['record_id'];
          }
          if (previous['created_by'] != null) {
            safeValues['created_by'] = previous['created_by'];
          }
          final previousClock = previous['lamport_clock'];
          if (previousClock is int) {
            if (previousClock >= 0x7ffffffffffffffe) {
              throw StateError('Workspace record Lamport clock is exhausted.');
            }
            safeValues['lamport_clock'] = previousClock + 1;
          }
          final previousUpdatedAt = previous['updated_at'];
          if (previousUpdatedAt is int) {
            final suppliedUpdatedAt = safeValues['updated_at'];
            if (suppliedUpdatedAt is! int || suppliedUpdatedAt <= previousUpdatedAt) {
              if (previousUpdatedAt >= 0x7ffffffffffffffe) {
                throw StateError('Workspace record timestamp is exhausted.');
              }
              safeValues['updated_at'] = previousUpdatedAt + 1;
            }
          }
          if (safeValues.containsKey('deleted')) {
            safeValues['is_deleted'] = safeValues['deleted'];
          } else if (previous['is_deleted'] != null) {
            safeValues['is_deleted'] = previous['is_deleted'];
          }
        }
      }
    }
    return executor.insert(table, safeValues, conflictAlgorithm: conflictAlgorithm);
  }

  Future<int> _update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) => _updateOn(_db, table, values, where: where, whereArgs: whereArgs,
    conflictAlgorithm: conflictAlgorithm);

  Future<int> _updateOn(
    DatabaseExecutor executor,
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final scoped = _scopePredicate(table, where, whereArgs);
    var safeValues = _scopeValues(table, values);
    if (_isWorkspaceScoped(table)) {
      safeValues = {...safeValues, 'device_id': workspace.deviceId};
      safeValues.remove('record_id');
      safeValues.remove('created_by');
    }
    if (!_isWorkspaceScoped(table)) {
      return executor.update(table, safeValues,
        where: scoped.where, whereArgs: scoped.whereArgs,
        conflictAlgorithm: conflictAlgorithm);
    }

    // Update rows individually so every mutation advances its own Lamport
    // clock and timestamp without replacing stable record identity metadata.
    final matches = await executor.query(
      table,
      columns: ['rowid', 'lamport_clock', 'updated_at'],
      where: scoped.where,
      whereArgs: scoped.whereArgs,
    );
    var changed = 0;
    for (final row in matches) {
      final rowId = row['rowid'];
      if (rowId is! int) throw StateError('Workspace update could not identify the target row.');
      final oldClock = row['lamport_clock'] as int? ?? 0;
      final oldUpdatedAt = row['updated_at'] as int? ?? 0;
      if (oldClock >= 0x7ffffffffffffffe || oldUpdatedAt >= 0x7ffffffffffffffe) {
        throw StateError('Workspace record metadata counter is exhausted.');
      }
      final suppliedUpdatedAt = safeValues['updated_at'];
      var nextUpdatedAt = suppliedUpdatedAt is int
          ? suppliedUpdatedAt
          : DateTime.now().millisecondsSinceEpoch;
      if (nextUpdatedAt <= oldUpdatedAt) nextUpdatedAt = oldUpdatedAt + 1;
      final rowValues = <String, Object?>{
        ...safeValues,
        'lamport_clock': oldClock + 1,
        'updated_at': nextUpdatedAt,
      };
      if (rowValues.containsKey('deleted')) {
        rowValues['is_deleted'] = rowValues['deleted'];
      }
      changed += await executor.update(
        table,
        rowValues,
        where: 'rowid = ? AND workspace_id = ?',
        whereArgs: [rowId, workspace.workspaceId],
        conflictAlgorithm: conflictAlgorithm,
      );
    }
    return changed;
  }

  Future<int> _delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) => _deleteOn(_db, table, where: where, whereArgs: whereArgs);

  Future<int> _deleteOn(
    DatabaseExecutor executor,
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) {
    final scoped = _scopePredicate(table, where, whereArgs);
    return executor.delete(table, where: scoped.where, whereArgs: scoped.whereArgs);
  }


  /// Binds the local cryptographic identity to the one active workspace-device
  /// row. Existing non-empty public keys are immutable; mismatches fail closed.
  Future<void> registerDeviceIdentity(DeviceIdentity identity) async {
    bool validPublicKey(String encoded) {
      try {
        return base64Decode(encoded).length == 32;
      } on FormatException {
        return false;
      }
    }
    if (identity.deviceId != workspace.deviceId ||
        identity.keyVersion != DeviceIdentityVault.keyVersion ||
        !validPublicKey(identity.encryptionPublicKey) ||
        !validPublicKey(identity.signingPublicKey) ||
        identity.keyProtection.trim().isEmpty ||
        identity.keyProtection.length > 64) {
      throw StateError('Device identity does not match the validated local device.');
    }
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'workspace_devices',
        columns: ['public_encryption_key', 'public_signing_key', 'key_protection'],
        where: 'workspace_id = ? AND member_id = ? AND device_id = ? AND revoked_at IS NULL',
        whereArgs: [workspace.workspaceId, workspace.memberId, workspace.deviceId],
        limit: 2,
      );
      if (rows.length != 1) {
        throw StateError('Exactly one active local device record is required.');
      }
      final current = rows.single;
      final encryptionKey = current['public_encryption_key'] as String? ?? '';
      final signingKey = current['public_signing_key'] as String? ?? '';
      if ((encryptionKey.isNotEmpty && encryptionKey != identity.encryptionPublicKey) ||
          (signingKey.isNotEmpty && signingKey != identity.signingPublicKey)) {
        throw StateError(
          'Registered device public keys do not match secure storage. '
          'Do not reset or replace this device identity.',
        );
      }
      final changed = await txn.update(
        'workspace_devices',
        {
          'public_encryption_key': identity.encryptionPublicKey,
          'public_signing_key': identity.signingPublicKey,
          'key_protection': identity.keyProtection,
          'last_seen_at': DateTime.now().toUtc().millisecondsSinceEpoch,
        },
        where: 'workspace_id = ? AND member_id = ? AND device_id = ? AND revoked_at IS NULL',
        whereArgs: [workspace.workspaceId, workspace.memberId, workspace.deviceId],
      );
      if (changed != 1) {
        throw StateError('Could not bind the cryptographic identity to this device.');
      }
    });
  }

  Future<void> close() => _db.close();
}
