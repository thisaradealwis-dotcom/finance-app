import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'bill_attachment_cipher.dart';
import 'database_key_provider.dart';
import 'database_storage.dart';
import 'legacy_database_migration.dart';

import 'backup.dart';
import 'bill_item.dart';
import 'due.dart';
import 'entry.dart';
import 'matching.dart';
import 'private_data_cipher.dart';

/// One line of the SMS processing history.
class SmsDecision {
  const SmsDecision({
    required this.sender,
    required this.fingerprint,
    required this.kind,
    required this.decision,
    required this.reason,
    required this.occurredAt,
  });

  final String sender;
  final String fingerprint;
  final String kind;
  final String decision;
  final String reason;
  final int occurredAt;
}

/// Local-first SQLite store. Every write that affects multiple records is
/// committed in a single SQLite transaction.
class Store {
  Store._(this._db, this.billDir, {String? databaseKey})
      : _databaseKey = databaseKey;

  /// Creates a store around an already-open database for integration tests.
  Store.testing(Database database, Directory billDirectory)
      : this._(database, billDirectory);

  /// Test-only constructor for exercising the same attachment cipher used by
  /// production Store instances.
  Store.testingWithEncryption(
    Database database,
    Directory billDirectory,
    String databaseKey,
  ) : this._(database, billDirectory, databaseKey: databaseKey);

  final Database _db;
  final Directory billDir;
  String? _databaseKey;
  bool _closed = false;

  static Future<Store> open() async {
    // A process killed during local OCR may leave an ephemeral plaintext
    // working copy in the app cache. Remove it before opening financial data.
    final temporary = await getTemporaryDirectory();
    final ocrTemporary = Directory(p.join(temporary.path, 'finance-bill-ocr'));
    if (await ocrTemporary.exists()) {
      try {
        await ocrTemporary.delete(recursive: true);
      } catch (_) {
        throw StateError(
          'Unable to securely clean interrupted bill OCR temporary data.',
        );
      }
    }

    final databasePath = p.join(await getDatabasesPath(), 'finance.db');
    final databaseKey = await DatabaseKeyProvider.openKey();

    // The bill directory is outside SQLite. Create it before migration so all
    // referenced receipt photos can be validated without moving or rewriting
    // any attachment.
    final docs = await getApplicationDocumentsDirectory();
    final billDir = Directory(p.join(docs.path, 'bills'));
    await billDir.create(recursive: true);

    final migrationPending = await DatabaseKeyProvider.migrationPending();
    if (migrationPending) {
      await LegacyDatabaseMigration.migrate(
        databasePath: databasePath,
        databaseKey: databaseKey,
        billDirectory: billDir,
        availableBytesProvider: DatabaseStorage.availableBytes,
      );
    } else {
      // Also catches legacy/orphaned photo files if the database was
      // recreated independently; no plaintext attachment is left behind.
      await BillAttachmentCipher.migrateDirectory(
        directory: billDir,
        databaseKey: databaseKey,
      );
    }
    // Abandoned restore staging files are already encrypted; cleanup failure
    // is a storage-hygiene issue, not a reason to expose or replace data.
    try {
      await BillAttachmentCipher.cleanupRestoreStaging(billDir);
    } catch (_) {}

    final db = await openDatabase(
      databasePath,
      password: databaseKey,
      version: 12,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE entries (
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
        await addLinks(db);
        await _addSmsSources(db);
        await _addSmsSourceRules(db);
        await _addSmsIntelligence(db);
        await _addSmsPending(db);
        await _addFinancialAccounts(db);
        await addMinimumPayment(db);
        await _addLiabilityPayments(db);
        await addBillItems(db);
      },
      // Only adds what is missing. Existing records are never touched.
      onUpgrade: (db, _, __) async {
        await _addDuesAndIndex(db);
        await addLinks(db);
        await _addSmsSources(db);
        await _addSmsSourceRules(db);
        await _addSmsIntelligence(db);
        await _addSmsPending(db);
        await _addFinancialAccounts(db);
        await addMinimumPayment(db);
        await addBillItems(db);
      },
    );
    try {
      final cipherVersion = await db.rawQuery('PRAGMA cipher_version');
      final versionValue = cipherVersion.isEmpty || cipherVersion.first.isEmpty
          ? null
          : cipherVersion.first.values.first;
      if (versionValue is! String || versionValue.isEmpty) {
        throw StateError('SQLCipher is not active. The financial database remains locked.');
      }
      if (migrationPending) {
        final integrity = await db.rawQuery('PRAGMA integrity_check');
        if (integrity.length != 1 || integrity.first.values.first != 'ok') {
          throw StateError('The encrypted database failed integrity validation.');
        }
      }
      // Keep the native migration-pending marker until the encrypted
      // database and every attachment have been re-validated and all retained
      // plaintext copies have been safely retired.
      await LegacyDatabaseMigration.cleanupAfterVerifiedOpen(
        databasePath,
        billDir,
        databaseKey,
        activeDatabase: db,
      );
      await DatabaseKeyProvider.markInitialized();
      return Store._(db, billDir, databaseKey: databaseKey);
    } catch (_) {
      await db.close();
      rethrow;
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
      'CREATE INDEX IF NOT EXISTS idx_entries_month '
      'ON entries(deleted, date, updated_at)',
    );
  }


  /// Verified receipt line items linked to their aggregate expense.
  static Future<void> addBillItems(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS bill_items (
        id TEXT PRIMARY KEY,
        entry_id TEXT NOT NULL,
        description TEXT NOT NULL,
        category TEXT NOT NULL,
        quantity INTEGER NOT NULL CHECK (quantity > 0),
        unit_price_cents INTEGER,
        amount_cents INTEGER NOT NULL CHECK (amount_cents != 0),
        updated_at INTEGER NOT NULL,
        verified INTEGER NOT NULL CHECK (verified = 1),
        is_adjustment INTEGER NOT NULL CHECK (is_adjustment IN (0, 1)),
        CHECK (is_adjustment = 1 OR amount_cents > 0)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bill_items_entry '
      'ON bill_items(entry_id, updated_at, id)',
    );
  }

  /// Statement lines already handled.
  static Future<void> addLinks(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS links (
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
  }

  /// All statement lines, newest first.
  Future<List<Link>> links() async {
    final rows = await _db.query('links', orderBy: 'date DESC, id');
    return rows.map((row) => Link.fromMap(Map<String, Object?>.from(row))).toList();
  }

  /// Saves one statement import: all of it, or nothing.
  Future<void> applyImport(ImportPlan plan) async {
    for (final entry in plan.records) {
      _validateEntry(entry);
    }
    await _db.transaction((txn) async {
      for (final entry in plan.records) {
        await txn.insert('entries', entry.toMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final link in plan.links) {
        await txn.insert('links', link.toMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final link in plan.updates) {
        await txn.insert('links', link.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  /// Stores the user's answer for a line, with the new record if there is one.
  Future<void> saveLink(Link link, {Entry? add}) async {
    if (add != null) _validateEntry(add);
    await _db.transaction((txn) async {
      if (add != null) await _saveEntry(txn, add);
      await txn.insert('links', link.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Takes back what was decided for a line. A record the import made is
  /// removed; a record the user made is kept.
  Future<void> undoLink(Link link) async {
    if (link.entryId == link.id) await delete(link.id);
    await saveLink(link.change('ask'));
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

  /// The least a credit card asks for each month, as the user confirmed it.
  static Future<void> addMinimumPayment(DatabaseExecutor db) async {
    final columns = await db.rawQuery('PRAGMA table_info(financial_accounts)');
    if (columns.any((c) => c['name'] == 'minimum_payment_cents')) return;
    await db.execute('ALTER TABLE financial_accounts ADD COLUMN minimum_payment_cents INTEGER');
  }

  static Future<void> _addLiabilityPayments(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS liability_payments (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL,
        source_fingerprint TEXT NOT NULL UNIQUE,
        payment_kind TEXT NOT NULL CHECK (payment_kind IN ('cardRepayment', 'loanRepayment')),
        amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
        principal_cents INTEGER NOT NULL CHECK (principal_cents >= 0),
        interest_cents INTEGER NOT NULL CHECK (interest_cents >= 0),
        occurred_on TEXT NOT NULL,
        interest_entry_id TEXT,
        created_at INTEGER NOT NULL,
        CHECK (principal_cents + interest_cents = amount_cents),
        FOREIGN KEY(account_id) REFERENCES financial_accounts(id) ON DELETE RESTRICT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_liability_payments_account '
      'ON liability_payments(account_id, occurred_on DESC)',
    );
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
    final rows = await _db.query(
      'sms_pending',
      where: 'processed = 0',
      orderBy: 'received_at DESC',
      limit: limit.clamp(1, 2000).toInt(),
    );
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  /// Removes the copies the weekly scan made.
  Future<void> clearPendingSms() async {
    await _db.delete('sms_pending');
  }

  Future<void> completePendingSms(Iterable<String> ids) async {
    final values = ids.where((id) => id.trim().isNotEmpty).toSet().toList();
    if (values.isEmpty) return;
    await _db.transaction((txn) async {
      for (final id in values) {
        await txn.update('sms_pending', {'processed': 1}, where: 'id = ?', whereArgs: [id]);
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
    await _db.insert('sms_templates', {
      'sender_key': senderKey,
      'fingerprint': fingerprint,
      'message_kind': kind,
      'approved': 1,
      'sample_masked': maskedSample,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<String?> approvedSmsTemplateKind(String sender, String fingerprint) async {
    final rows = await _db.query('sms_templates',
      columns: ['message_kind', 'approved'],
      where: 'sender_key = ? AND fingerprint = ?',
      whereArgs: [_senderKey(sender), fingerprint],
      limit: 1);
    if (rows.isEmpty || rows.first['approved'] != 1) return null;
    return rows.first['message_kind'] as String;
  }

  Future<List<Map<String, Object?>>> smsAuditHistory({int limit = 100}) async {
    final safeLimit = limit.clamp(1, 500).toInt();
    final rows = await _db.query('sms_audit',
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
  }) =>
      recordSmsDecisions([
        SmsDecision(
          sender: sender,
          fingerprint: fingerprint,
          kind: kind,
          decision: decision,
          reason: reason,
          occurredAt: occurredAt,
        )
      ]);

  /// Writes the history of one SMS read in one go, which is much quicker than
  /// one write for every message.
  Future<void> recordSmsDecisions(List<SmsDecision> decisions) async {
    final batch = _db.batch();
    for (final d in decisions) {
      final senderKey = _senderKey(d.sender);
      if (senderKey.isEmpty || d.fingerprint.isEmpty || d.occurredAt < 0) continue;
      final id = 'audit-${_stableHash('$senderKey|${d.fingerprint}|${d.occurredAt}|${d.decision}')}';
      batch.insert('sms_audit', {
        'id': id,
        'sender_key': senderKey,
        'fingerprint': d.fingerprint,
        'message_kind': d.kind,
        'decision': d.decision,
        'reason': d.reason,
        'occurred_at': d.occurredAt,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await batch.commit(noResult: true);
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
    await _db.insert('sms_offers', {
      'id': id,
      'sender_key': senderKey,
      'fingerprint': fingerprint,
      'received_at': receivedAt,
      'masked_body': maskedBody,
      'dismissed': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<List<Map<String, Object?>>> smsOffers({bool includeDismissed = false, int limit = 200}) async {
    final rows = await _db.query('sms_offers',
      where: includeDismissed ? null : 'dismissed = 0',
      orderBy: 'received_at DESC', limit: limit.clamp(1, 1000).toInt());
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Future<void> dismissSmsOffer(String id) async {
    if (id.trim().isEmpty) return;
    await _db.update('sms_offers', {'dismissed': 1},
      where: 'id = ?', whereArgs: [id]);
  }

  static const smsMessageKinds = <String>[
    'purchase',
    'billPayment',
    'incomingTransfer',
    'outgoingTransfer',
    'refundOrReversal',
    'cardRepayment',
    'loanRepayment',
    'billNotice',
    'security',
    'unknown',
  ];

  String defaultSmsAction(String kind) {
    if (kind == 'security') return 'ignore';
    if (kind == 'purchase' || kind == 'billPayment' || kind == 'billNotice' ||
        kind == 'cardRepayment' || kind == 'loanRepayment') return 'allow';
    return 'review';
  }

  Future<Map<String, String>> smsSourceRules(String sender) async {
    final rows = await _db.query(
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
    await _db.insert('sms_source_rules', {
      'sender_key': key,
      'message_kind': kind,
      'action': action,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static const _smsKinds = {
    'purchase', 'billPayment', 'incomingTransfer', 'outgoingTransfer',
    'refundOrReversal', 'cardRepayment', 'loanRepayment', 'billNotice', 'security', 'unknown',
  };

  String _senderKey(String sender) => sender.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Sender policies are local to this phone until encrypted sync is implemented.
  Future<List<Map<String, Object?>>> smsSources() async {
    final rows = await _db.query('sms_sources', orderBy: 'status, display_name');
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Future<void> discoverSmsSources(Iterable<String> senders) async {
    await _db.transaction((txn) async {
      for (final sender in senders) {
        final display = sender.trim();
        if (display.isEmpty) continue;
        await txn.insert('sms_sources', {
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
    await _db.insert('sms_sources', {
      'sender_key': _senderKey(display),
      'display_name': display,
      'status': status,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Removes only the sender policy. Existing financial entries are untouched.
  Future<void> removeSmsSource(String sender) async {
    await _db.delete('sms_sources', where: 'sender_key = ?', whereArgs: [_senderKey(sender)]);
  }

  Future<String> smsSourceStatus(String sender) async {
    final rows = await _db.query('sms_sources',
      columns: ['status'], where: 'sender_key = ?', whereArgs: [_senderKey(sender)], limit: 1);
    return rows.isEmpty ? 'pending' : rows.first['status'] as String;
  }

  void _validateEntry(Entry entry) {
    if (entry.id.trim().isEmpty) throw ArgumentError('Record ID is required');
    if (entry.amountCents <= 0) {
      throw ArgumentError('Amount must be greater than zero');
    }
    if (entry.category.trim().isEmpty) {
      throw ArgumentError('Category is required');
    }
    if (!isValidEntryDate(entry.date)) {
      throw ArgumentError.value(entry.date, 'date', 'Expected a valid YYYY-MM-DD date');
    }
    if (entry.taxCents < 0 ||
        (!entry.isIncome && entry.taxCents != 0) ||
        (entry.isIncome && entry.taxCents > entry.amountCents)) {
      throw ArgumentError('Tax must be between zero and income amount');
    }
    if (entry.updatedAt < 0) {
      throw ArgumentError('Record update timestamp cannot be negative');
    }
    final end = String.fromCharCode(36);
    if (entry.billFile.isNotEmpty &&
        (entry.billFile == BillAttachmentCipher.directoryMarkerFileName ||
            !RegExp('^[A-Za-z0-9._-]{1,128}' + end).hasMatch(entry.billFile) ||
            entry.billFile.contains('..'))) {
      throw ArgumentError('Invalid bill attachment name');
    }
  }

  void _validateDue(Due due) {
    if (due.id.trim().isEmpty || due.title.trim().isEmpty) {
      throw ArgumentError('Bill name and ID are required');
    }
    if (due.amountCents <= 0) {
      throw ArgumentError('Bill amount must be greater than zero');
    }
    if (due.minimumCents != null &&
        (due.minimumCents! < 0 || due.minimumCents! > due.amountCents)) {
      throw ArgumentError('Minimum payment must be between zero and the bill amount');
    }
    if (!isValidEntryDate(formatDate(due.date)) || due.updatedAt < 0) {
      throw ArgumentError('Bill date or update timestamp is invalid');
    }
  }

    Future<List<Map<String, Object?>>> financialAccounts({String? type, bool includeInactive = false}) async {
    final clauses = <String>[];
    final args = <Object?>[];
    if (!includeInactive) clauses.add('active = 1');
    if (type != null) { clauses.add('account_type = ?'); args.add(type); }
    final rows = await _db.query('financial_accounts',
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'account_type, name');
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Future<void> saveFinancialAccount(Map<String, Object?> account) async {
    const types = {'creditCard', 'loan', 'lease'};
    final type = account['account_type'];
    final name = (account['name'] as String? ?? '').trim();
    final id = (account['id'] as String? ?? '').trim();
    final original = account['original_amount_cents'];
    final outstanding = account['outstanding_cents'];
    final updated = account['updated_at'];
    if (!types.contains(type) || id.isEmpty || name.isEmpty ||
        original is! int || original <= 0 || outstanding is! int ||
        outstanding < 0 || updated is! int || updated < 0) {
      throw ArgumentError('Invalid financial account details');
    }
    if (type == 'creditCard') {
      final limit = account['credit_limit_cents'];
      final statementDay = account['statement_day'];
      final dueDay = account['due_day'];
      if (limit is! int || limit < original || statementDay is! int ||
          statementDay < 1 || statementDay > 31 || dueDay is! int ||
          dueDay < 1 || dueDay > 31) {
        throw ArgumentError('Credit cards require a valid limit, statement day and due day');
      }
    }
    if (type != 'creditCard' && outstanding > original) {
      throw ArgumentError('Outstanding balance cannot exceed the original loan amount');
    }
    if (account['monthly_payment_cents'] != null &&
        (account['monthly_payment_cents'] is! int || (account['monthly_payment_cents'] as int) < 0)) {
      throw ArgumentError('Monthly payment must be zero or greater');
    }
    final minimum = account['minimum_payment_cents'];
    if (minimum != null && (minimum is! int || minimum < 0)) {
      throw ArgumentError('Minimum payment must be zero or greater');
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
    await _db.insert('financial_accounts', account, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Applies a user-confirmed repayment exactly once. Card repayments reduce
  /// the card liability without creating another expense. Loan interest alone
  /// becomes an expense; principal reduces the outstanding loan balance.
  Future<void> recordLiabilityPayment({
    required String id,
    required String accountId,
    required String sourceFingerprint,
    required String paymentKind,
    required int amountCents,
    required int principalCents,
    required int interestCents,
    required String occurredOn,
  }) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}
    if (id.trim().isEmpty) return;
    await _db.update('financial_accounts', {
      'active': 0, 'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: [id]);
  }

  /// Unpaid bills, earliest first.
  Future<List<Due>> unpaidDues() async {
    final rows = await _db.query(
      'dues',
      where: 'paid = 0 AND deleted = 0',
      orderBy: 'date',
    );
    return rows.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList();
  }

  Future<void> saveDue(Due due) async {
    _validateDue(due);
    await _db.transaction((txn) async {
      final rows = await txn.query(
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
      await txn.insert('dues', row, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Keeps what the user already did with a bill that is read again.
  Future<void> addDueIfNew(Due due) async {
    _validateDue(due);
    await _db.insert('dues', due.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// Reads both tables in one transaction for a consistent backup snapshot.
  Future<Backup> backup() => _db.transaction((txn) async {
        final entries = await txn.query('entries');
        final dues = await txn.query('dues');
        final links = await txn.query('links');
        final accounts = await txn.query('financial_accounts');
        final billItems = await txn.query('bill_items');
        final smsSources = await txn.query('sms_sources');
        final smsSourceRules = await txn.query('sms_source_rules');
        final smsTemplates = await txn.query('sms_templates');
        final smsAudit = await txn.query('sms_audit');
        final smsOffers = await txn.query('sms_offers');
        final liabilityPayments = await txn.query('liability_payments');
        return Backup(
          entries.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList(),
          dues.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList(),
          links.map((row) => Link.fromMap(Map<String, Object?>.from(row))).toList(),
          accounts.map((row) => Map<String, Object?>.from(row)).toList(),
          billItems.map((row) => BillItemRecord.fromMap(Map<String, Object?>.from(row))).toList(),
          smsSources.map((row) => Map<String, Object?>.from(row)).toList(),
          smsSourceRules.map((row) => Map<String, Object?>.from(row)).toList(),
          smsTemplates.map((row) => Map<String, Object?>.from(row)).toList(),
          smsAudit.map((row) => Map<String, Object?>.from(row)).toList(),
          smsOffers.map((row) => Map<String, Object?>.from(row)).toList(),
          liabilityPayments.map((row) => Map<String, Object?>.from(row)).toList(),
        );
      });

  /// Merges a validated backup atomically. Newer local rows always win.
  Future<int> restore(Backup backup) {
    for (final entry in backup.entries) {
      _validateEntry(entry);
    }
    for (final due in backup.dues) {
      _validateDue(due);
    }
    if (backup.entries.map((e) => e.id).toSet().length != backup.entries.length ||
        backup.dues.map((d) => d.id).toSet().length != backup.dues.length ||
        backup.billItems.map((item) => item.id).toSet().length != backup.billItems.length) {
      throw ArgumentError('Backup contains duplicate record IDs');
    }
    _validateBackupMetadata(backup);
    final backupEntries = {for (final entry in backup.entries) entry.id: entry};
    final itemTotals = <String, int>{};
    for (final item in backup.billItems) {
      final parent = backupEntries[item.entryId];
      _validateBillItem(item);
      if (parent == null || parent.isIncome || parent.billFile.isEmpty) {
        throw ArgumentError('Bill item has no valid parent expense');
      }
      itemTotals[item.entryId] = (itemTotals[item.entryId] ?? 0) + item.amountCents;
    }
    for (final total in itemTotals.entries) {
      if (backupEntries[total.key]!.amountCents != total.value) {
        throw ArgumentError('Bill item total does not match its expense');
      }
    }

    return _db.transaction((txn) async {
      var changed = 0;

      Future<void> merge(String table, Map<String, Object?> row) async {
        final old = await txn.query(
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
        await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
        changed++;
      }

      for (final entry in backup.entries) {
        await merge('entries', entry.toMap());
      }
      for (final due in backup.dues) {
        await merge('dues', due.toMap());
      }
      for (final link in backup.links) {
        await merge('links', link.toMap());
      }
      for (final account in backup.accounts) {
        await merge('financial_accounts', account);
      }
      for (final item in backup.billItems) {
        // Do not attach older bill lines to a newer local parent expense.
        final parentRows = await txn.query(
          'entries',
          columns: ['updated_at', 'amount_cents', 'deleted'],
          where: 'id = ?',
          whereArgs: [item.entryId],
          limit: 1,
        );
        if (parentRows.isEmpty ||
            parentRows.first['amount_cents'] != itemTotals[item.entryId] ||
            (parentRows.first['updated_at'] as int) >
                backupEntries[item.entryId]!.updatedAt) {
          continue;
        }
        await merge('bill_items', item.toMap());
      }

      Future<void> mergeByKey(
        String table,
        Map<String, Object?> row,
        List<String> keyColumns,
      ) async {
        final where = keyColumns.map((key) => '$key = ?').join(' AND ');
        final old = await txn.query(
          table,
          where: where,
          whereArgs: keyColumns.map((key) => row[key]).toList(),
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
              throw StateError('Backup conflicts with a local SMS rule updated at the same time.');
            }
            return;
          }
        }
        await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
        changed++;
      }

      for (final row in backup.smsSources) {
        await mergeByKey('sms_sources', row, ['sender_key']);
      }
      for (final row in backup.smsSourceRules) {
        await mergeByKey('sms_source_rules', row, ['sender_key', 'message_kind']);
      }
      for (final row in backup.smsTemplates) {
        await mergeByKey('sms_templates', row, ['sender_key', 'fingerprint']);
      }
      for (final row in backup.smsAudit) {
        final old = await txn.query(
          'sms_audit', where: 'id = ?', whereArgs: [row['id']], limit: 1,
        );
        if (old.isEmpty) {
          await txn.insert('sms_audit', row, conflictAlgorithm: ConflictAlgorithm.abort);
          changed++;
        } else {
          final oldRow = Map<String, Object?>.from(old.first);
          if (!row.keys.every((key) => oldRow[key] == row[key])) {
            throw StateError('Backup contains a conflicting SMS audit record.');
          }
        }
      }
      for (final row in backup.liabilityPayments) {
        final old = await txn.query(
          'liability_payments',
          where: 'id = ? OR source_fingerprint = ?',
          whereArgs: [row['id'], row['source_fingerprint']],
          limit: 1,
        );
        if (old.isEmpty) {
          await txn.insert('liability_payments', row, conflictAlgorithm: ConflictAlgorithm.abort);
          changed++;
        } else {
          final oldRow = Map<String, Object?>.from(old.first);
          if (!row.keys.every((key) => oldRow[key] == row[key])) {
            throw StateError('Backup contains a conflicting liability repayment.');
          }
        }
      }
      for (final row in backup.smsOffers) {
        final old = await txn.query(
          'sms_offers', where: 'id = ?', whereArgs: [row['id']], limit: 1,
        );
        if (old.isEmpty) {
          await txn.insert('sms_offers', row, conflictAlgorithm: ConflictAlgorithm.abort);
          changed++;
        } else {
          final oldRow = Map<String, Object?>.from(old.first);
          if (oldRow['sender_key'] != row['sender_key'] ||
              oldRow['fingerprint'] != row['fingerprint'] ||
              oldRow['received_at'] != row['received_at'] ||
              oldRow['masked_body'] != row['masked_body']) {
            throw StateError('Backup contains a conflicting SMS offer.');
          }
          // A dismissed offer must never be made visible again by restoring
          // an older backup.
          if (oldRow['dismissed'] != 1 && row['dismissed'] == 1) {
            await txn.update(
              'sms_offers', {'dismissed': 1},
              where: 'id = ?', whereArgs: [row['id']],
            );
            changed++;
          }
        }
      }
      return changed;
    });
  }


  void _validateBackupMetadata(Backup backup) {
    bool onlyKeys(Map<String, Object?> row, Set<String> allowed) =>
        row.keys.every(allowed.contains);
    final sourceIds = <String>{};
    for (final row in backup.smsSources) {
      final sender = row['sender_key'];
      final name = row['display_name'];
      final status = row['status'];
      final updated = row['updated_at'];
      if (!onlyKeys(row, const {'sender_key', 'display_name', 'status', 'updated_at'}) ||
          sender is! String || sender.trim().isEmpty ||
          name is! String || name.trim().isEmpty ||
          status is! String ||
          !const {'pending', 'approved', 'paused', 'blocked'}.contains(status) ||
          updated is! int || updated < 0 ||
          !sourceIds.add(sender)) {
        throw ArgumentError('Backup contains invalid SMS source metadata');
      }
    }
    const validSmsKinds = {'purchase', 'billPayment', 'incomingTransfer', 'outgoingTransfer', 'refundOrReversal', 'cardRepayment', 'loanRepayment', 'billNotice', 'security', 'unknown'};
    const validTemplateKinds = {'purchase', 'billPayment', 'incomingTransfer', 'outgoingTransfer', 'refundOrReversal', 'cardRepayment', 'loanRepayment', 'billNotice'};
    final ruleIds = <String>{};
    for (final row in backup.smsSourceRules) {
      final sender = row['sender_key'];
      final kind = row['message_kind'];
      final action = row['action'];
      final updated = row['updated_at'];
      if (!onlyKeys(row, const {'sender_key', 'message_kind', 'action', 'updated_at'}) ||
          sender is! String || sender.trim().isEmpty ||
          kind is! String || !validSmsKinds.contains(kind) ||
          action is! String ||
          !const {'allow', 'review', 'ignore'}.contains(action) ||
          (kind == 'security' && action != 'ignore') ||
          updated is! int || updated < 0 ||
          !ruleIds.add('$sender|$kind')) {
        throw ArgumentError('Backup contains invalid SMS source rules');
      }
    }
    final templateIds = <String>{};
    for (final row in backup.smsTemplates) {
      final sender = row['sender_key'];
      final fingerprint = row['fingerprint'];
      final kind = row['message_kind'];
      final approved = row['approved'];
      final sample = row['sample_masked'];
      final updated = row['updated_at'];
      if (!onlyKeys(row, const {'sender_key', 'fingerprint', 'message_kind', 'approved', 'sample_masked', 'updated_at'}) ||
          sender is! String || sender.trim().isEmpty ||
          fingerprint is! String || fingerprint.trim().isEmpty ||
          kind is! String || !validTemplateKinds.contains(kind) ||
          approved is! int || (approved != 0 && approved != 1) ||
          sample is! String ||
          updated is! int || updated < 0 ||
          !templateIds.add('$sender|$fingerprint')) {
        throw ArgumentError('Backup contains invalid SMS templates');
      }
    }
    final auditIds = <String>{};
    for (final row in backup.smsAudit) {
      final id = row['id'];
      final sender = row['sender_key'];
      final fingerprint = row['fingerprint'];
      final kind = row['message_kind'];
      final decision = row['decision'];
      final reason = row['reason'];
      final occurred = row['occurred_at'];
      if (!onlyKeys(row, const {'id', 'sender_key', 'fingerprint', 'message_kind', 'decision', 'reason', 'occurred_at'}) ||
          id is! String || id.trim().isEmpty ||
          sender is! String || sender.trim().isEmpty ||
          fingerprint is! String || fingerprint.trim().isEmpty ||
          kind is! String || kind.trim().isEmpty ||
          decision is! String || decision.trim().isEmpty ||
          reason is! String ||
          occurred is! int || occurred < 0 ||
          !auditIds.add(id)) {
        throw ArgumentError('Backup contains invalid SMS audit metadata');
      }
    }
    final offerIds = <String>{};
    for (final row in backup.smsOffers) {
      final id = row['id'];
      final sender = row['sender_key'];
      final fingerprint = row['fingerprint'];
      final received = row['received_at'];
      final body = row['masked_body'];
      final dismissed = row['dismissed'];
      if (!onlyKeys(row, const {'id', 'sender_key', 'fingerprint', 'received_at', 'masked_body', 'dismissed'}) ||
          id is! String || id.trim().isEmpty ||
          sender is! String || sender.trim().isEmpty ||
          fingerprint is! String || fingerprint.trim().isEmpty ||
          received is! int || received < 0 ||
          body is! String ||
          dismissed is! int || (dismissed != 0 && dismissed != 1) ||
          !offerIds.add(id)) {
        throw ArgumentError('Backup contains invalid SMS offer metadata');
      }
    }
    final accountById = {
      for (final account in backup.accounts)
        if (account['id'] is String) account['id'] as String: account,
    };
    final entryById = {for (final entry in backup.entries) entry.id: entry};
    final liabilityIds = <String>{};
    final liabilityFingerprints = <String>{};
    for (final row in backup.liabilityPayments) {
      final id = row['id'];
      final accountId = row['account_id'];
      final fingerprint = row['source_fingerprint'];
      final kind = row['payment_kind'];
      final amount = row['amount_cents'];
      final principal = row['principal_cents'];
      final interest = row['interest_cents'];
      final date = row['occurred_on'];
      final interestEntryId = row['interest_entry_id'];
      final created = row['created_at'];
      if (!onlyKeys(row, const {
            'id', 'account_id', 'source_fingerprint', 'payment_kind',
            'amount_cents', 'principal_cents', 'interest_cents',
            'occurred_on', 'interest_entry_id', 'created_at',
          }) ||
          id is! String || id.trim().isEmpty ||
          accountId is! String || accountId.trim().isEmpty ||
          fingerprint is! String || fingerprint.trim().isEmpty ||
          !const {'cardRepayment', 'loanRepayment'}.contains(kind) ||
          amount is! int || amount <= 0 ||
          principal is! int || principal < 0 ||
          interest is! int || interest < 0 ||
          principal + interest != amount ||
          date is! String || !isValidEntryDate(date) ||
          (interestEntryId != null && interestEntryId is! String) ||
          created is! int || created < 0 ||
          !liabilityIds.add(id) ||
          !liabilityFingerprints.add(fingerprint)) {
        throw ArgumentError('Backup contains invalid liability repayment metadata');
      }
      final account = accountById[accountId];
      if (account == null) {
        throw ArgumentError('Liability repayment references a missing account');
      }
      final accountType = account['account_type'];
      if ((kind == 'cardRepayment' &&
              (accountType != 'creditCard' || principal != amount || interest != 0)) ||
          (kind == 'loanRepayment' &&
              accountType != 'loan' && accountType != 'lease')) {
        throw ArgumentError('Liability repayment does not match its account type');
      }
      if (interest > 0) {
        final interestEntry = entryById[interestEntryId];
        if (interestEntry == null ||
            interestEntry.isIncome ||
            interestEntry.amountCents != interest ||
            interestEntry.category != 'Bank charges and interest' ||
            interestEntry.date != date) {
          throw ArgumentError('Liability repayment has no matching interest expense');
        }
      } else if (interestEntryId != null) {
        throw ArgumentError('Unexpected interest expense reference');
      }
    }
  }

  void _validateBillItem(BillItemRecord item) {
    if (item.id.trim().isEmpty ||
        item.entryId.trim().isEmpty ||
        item.description.trim().isEmpty ||
        item.category.trim().isEmpty ||
        item.quantity < 1 ||
        item.quantity > 999 ||
        item.amountCents == 0 ||
        (!item.isAdjustment && item.amountCents < 0) ||
        (item.unitPriceCents != null && item.unitPriceCents! <= 0) ||
        item.updatedAt < 0 ||
        !item.verified) {
      throw ArgumentError('Invalid bill item details');
    }
  }

  /// Saves a parent expense and all its verified line items atomically.
  /// The parent amount must equal the sum of item amounts exactly.
  Future<void> saveBillExpense(Entry entry, List<BillItemRecord> items) async {
    _validateEntry(entry);
    if (entry.isIncome || entry.billFile.isEmpty || items.isEmpty) {
      throw ArgumentError('A bill expense requires a photo and at least one item');
    }
    final ids = <String>{};
    var total = 0;
    for (final item in items) {
      _validateBillItem(item);
      if (item.entryId != entry.id || !ids.add(item.id)) {
        throw ArgumentError('Bill item IDs and parent references must be valid and unique');
      }
      total += item.amountCents;
    }
    if (total != entry.amountCents) {
      throw ArgumentError('Bill item total must exactly match the expense amount');
    }

    await _db.transaction((txn) async {
      final rows = await txn.query(
        'entries',
        columns: ['updated_at'],
        where: 'id = ?',
        whereArgs: [entry.id],
        limit: 1,
      );
      final parent = entry.toMap();
      if (rows.isNotEmpty) {
        final previous = rows.first['updated_at'] as int;
        if ((parent['updated_at'] as int) <= previous) {
          parent['updated_at'] = previous + 1;
        }
      }
      await txn.insert('entries', parent,
          conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.delete('bill_items', where: 'entry_id = ?', whereArgs: [entry.id]);
      for (final item in items) {
        final row = item.toMap();
        row['updated_at'] = parent['updated_at'];
        await txn.insert('bill_items', row);
      }
    });
  }

  /// Verified item lines for an active parent expense.
  Future<List<BillItemRecord>> billItems(String entryId) async {
    if (entryId.trim().isEmpty) return [];
    final rows = await _db.rawQuery(
      'SELECT bi.* FROM bill_items bi '
      'INNER JOIN entries e ON e.id = bi.entry_id '
      'WHERE bi.entry_id = ? AND e.deleted = 0 '
      'ORDER BY bi.rowid',
      [entryId],
    );
    return rows
        .map((row) => BillItemRecord.fromMap(Map<String, Object?>.from(row)))
        .toList();
  }

  /// Records for one month, newest first. [month] must be YYYY-MM.
  Future<List<Entry>> month(String month) async {
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)) {
      throw ArgumentError.value(month, 'month', 'Expected a valid YYYY-MM month');
    }
    final rows = await _db.query(
      'entries',
      where: 'deleted = 0 AND date LIKE ?',
      whereArgs: ['$month-%'],
      orderBy: 'date DESC, updated_at DESC',
    );
    return rows.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList();
  }

  Future<List<Entry>> all() async {
    final rows = await _db.query(
      'entries',
      where: 'deleted = 0',
      orderBy: 'date DESC, updated_at DESC',
    );
    return rows.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList();
  }

  /// Includes deleted IDs so an imported SMS cannot resurrect a deleted item.
  Future<Set<String>> allIds() async {
    final rows = await _db.query('entries', columns: ['id']);
    return rows.map((row) => row['id'] as String).toSet();
  }

  Future<void> save(Entry entry) async {
    _validateEntry(entry);
    await _db.transaction((txn) => _saveEntry(txn, entry));
  }

  Future<void> _saveEntry(Transaction txn, Entry entry) async {
    final rows = await txn.query(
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
    final itemRows = await txn.query(
      'bill_items',
      columns: ['amount_cents'],
      where: 'entry_id = ?',
      whereArgs: [entry.id],
    );
    if (itemRows.isNotEmpty) {
      final itemTotal = itemRows.fold<int>(
        0,
        (sum, item) => sum + (item['amount_cents'] as int),
      );
      if (itemTotal != entry.amountCents || entry.isIncome || entry.billFile.isEmpty) {
        throw ArgumentError('Expense amount cannot differ from its verified bill item total');
      }
    }
    await txn.insert('entries', row, conflictAlgorithm: ConflictAlgorithm.replace);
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
        final rowId = await txn.insert(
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
      final rows = await txn.query(
        'entries',
        columns: ['updated_at', 'deleted'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty || rows.first['deleted'] == 1) return;
      final previous = rows.first['updated_at'] as int;
      final now = DateTime.now().millisecondsSinceEpoch;
      await txn.update(
        'entries',
        {'deleted': 1, 'updated_at': now > previous ? now : previous + 1},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  File _billFile(String name) {
    final end = String.fromCharCode(36);
    if (name.isEmpty ||
        p.basename(name) != name ||
        name.contains('..') ||
        name == BillAttachmentCipher.directoryMarkerFileName ||
        !RegExp('^[A-Za-z0-9._-]{1,128}' + end).hasMatch(name)) {
      throw ArgumentError('Invalid bill attachment name');
    }
    return File(p.join(billDir.path, name));
  }

  Future<Uint8List> readBillBytes(String name) async {
    _ensureOpen();
    final file = _billFile(name);
    if (!await file.exists()) {
      throw FileSystemException('Bill attachment is unavailable');
    }
    final stored = await file.readAsBytes();
    final key = _databaseKey;
    if (key == null) return Uint8List.fromList(stored);
    return BillAttachmentCipher.decryptBytes(stored, key, fileName: name);
  }

  Future<Uint8List> encodeBillBytes(String name, List<int> plaintext) async {
    _ensureOpen();
    _billFile(name);
    final key = _databaseKey;
    if (key == null) return Uint8List.fromList(plaintext);
    return BillAttachmentCipher.encryptBytes(plaintext, key, fileName: name);
  }

  Future<void> writeBillBytes(String name, List<int> plaintext) async {
    final encoded = await encodeBillBytes(name, plaintext);
    await _billFile(name).writeAsBytes(encoded, flush: true);
    await refreshBillAttachmentManifest();
  }

  Future<void> refreshBillAttachmentManifest() async {
    _ensureOpen();
    final key = _databaseKey;
    if (key == null) return;
    try {
      await BillAttachmentCipher.refreshDirectoryMarkerIfPresent(billDir, key);
    } catch (_) {
      // The marker is a startup optimisation, not the source of truth.
      // Per-file AES-GCM authentication remains mandatory on every read.
    }
  }

  Future<String> keepBillBytes(
    List<int> bytes, {
    String? extension,
  }) async {
    _ensureOpen();
    final requestedExtension = (extension ?? '').toLowerCase();
    final safeExtension =
        RegExp(r'^\.[a-z0-9]{1,8}' + String.fromCharCode(36))
                .hasMatch(requestedExtension)
            ? requestedExtension
            : '.img';
    final name = newId() + safeExtension;
    await writeBillBytes(name, bytes);
    return name;
  }

  Future<String> keepBill(String sourcePath) async {
    _ensureOpen();
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Selected bill photo no longer exists');
    }
    return keepBillBytes(
      await source.readAsBytes(),
      extension: p.extension(sourcePath),
    );
  }

  Future<void> removeBill(String name) async {
    _ensureOpen();
    if (name.isEmpty) return;
    final file = _billFile(name);
    if (await file.exists()) {
      await file.delete();
      await refreshBillAttachmentManifest();
    }
  }

  /// Reads a small app-private setting encrypted with a key derived from the
  /// SQLCipher database key. This avoids plaintext preference files and does
  /// not require a database schema migration.
  Future<String?> readEncryptedPrivateSetting(String name) async {
    _ensureOpen();
    _validatePrivateSettingName(name);
    final key = _databaseKey;
    if (key == null || key.isEmpty) {
      throw StateError('Encrypted private settings are unavailable in this store.');
    }
    final directory = Directory(p.join(billDir.parent.path, 'private-settings'));
    final file = File(p.join(directory.path, '$name.enc'));
    if (!await file.exists()) return null;
    final encrypted = await file.readAsBytes();
    final plaintext = await PrivateDataCipher.decryptBytes(
      encrypted,
      key,
      settingName: name,
    );
    try {
      return utf8.decode(plaintext);
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
  }

  /// Atomically writes a small app-private setting as authenticated ciphertext.
  Future<void> writeEncryptedPrivateSetting(String name, String value) async {
    _ensureOpen();
    _validatePrivateSettingName(name);
    final key = _databaseKey;
    if (key == null || key.isEmpty) {
      throw StateError('Encrypted private settings are unavailable in this store.');
    }
    final directory = Directory(p.join(billDir.parent.path, 'private-settings'));
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, '$name.enc'));
    final temporary = File('${file.path}.new');
    final plaintext = Uint8List.fromList(utf8.encode(value));
    try {
      final encrypted = await PrivateDataCipher.encryptBytes(
        plaintext,
        key,
        settingName: name,
      );
      await temporary.writeAsBytes(encrypted, flush: true);
      await temporary.rename(file.path);
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
      if (await temporary.exists()) {
        await temporary.delete();
      }
    }
  }

  void _validatePrivateSettingName(String name) {
    if (!RegExp(r'^[a-z0-9_-]{1,64}$').hasMatch(name)) {
      throw ArgumentError.value(name, 'name', 'Invalid private setting name');
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('The financial store is closed.');
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _databaseKey = null;
    await _db.close();
  }
}
).hasMatch(id) ||
        accountId.trim().isEmpty ||
        sourceFingerprint.trim().isEmpty ||
        !const {'cardRepayment', 'loanRepayment'}.contains(paymentKind) ||
        amountCents <= 0 ||
        principalCents < 0 ||
        interestCents < 0 ||
        principalCents + interestCents != amountCents ||
        !isValidEntryDate(occurredOn)) {
      throw ArgumentError('Invalid liability repayment details');
    }
    if (paymentKind == 'cardRepayment' &&
        (principalCents != amountCents || interestCents != 0)) {
      throw ArgumentError('A card repayment must reduce the card balance in full');
    }

    await _db.transaction((txn) async {
      final duplicate = await txn.query(
        'liability_payments',
        where: 'id = ? OR source_fingerprint = ?',
        whereArgs: [id, sourceFingerprint],
        limit: 1,
      );
      if (duplicate.isNotEmpty) {
        throw StateError('This liability repayment has already been recorded.');
      }

      final rows = await txn.query(
        'financial_accounts',
        where: 'id = ? AND active = 1',
        whereArgs: [accountId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('The selected liability is no longer active.');
      final account = Map<String, Object?>.from(rows.single);
      final type = account['account_type'];
      if ((paymentKind == 'cardRepayment' && type != 'creditCard') ||
          (paymentKind == 'loanRepayment' && type != 'loan' && type != 'lease')) {
        throw ArgumentError('The selected account does not match this repayment type');
      }
      final outstanding = account['outstanding_cents'];
      if (outstanding is! int || principalCents > outstanding) {
        throw ArgumentError('Principal repayment cannot exceed the outstanding balance');
      }

      final now = DateTime.now().millisecondsSinceEpoch;
      final oldUpdated = account['updated_at'] as int? ?? 0;
      final updatedAt = now > oldUpdated ? now : oldUpdated + 1;
      await txn.update(
        'financial_accounts',
        {
          'outstanding_cents': outstanding - principalCents,
          'updated_at': updatedAt,
        },
        where: 'id = ?',
        whereArgs: [accountId],
      );

      String? interestEntryId;
      if (interestCents > 0) {
        interestEntryId = 'liability-interest-$id';
        await txn.insert(
          'entries',
          Entry(
            id: interestEntryId,
            isIncome: false,
            amountCents: interestCents,
            category: 'Bank charges and interest',
            date: occurredOn,
            note: 'Loan interest: ${account['name']}',
            updatedAt: updatedAt,
          ).toMap(),
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      }

      await txn.insert('liability_payments', {
        'id': id,
        'account_id': accountId,
        'source_fingerprint': sourceFingerprint,
        'payment_kind': paymentKind,
        'amount_cents': amountCents,
        'principal_cents': principalCents,
        'interest_cents': interestCents,
        'occurred_on': occurredOn,
        'interest_entry_id': interestEntryId,
        'created_at': updatedAt,
      }, conflictAlgorithm: ConflictAlgorithm.abort);
    });
  }

  Future<bool> hasLiabilityPayment(String sourceFingerprint) async {
    final rows = await _db.query(
      'liability_payments',
      columns: ['id'],
      where: 'source_fingerprint = ?',
      whereArgs: [sourceFingerprint],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<List<Map<String, Object?>>> liabilityPayments() async {
    final rows = await _db.query(
      'liability_payments',
      orderBy: 'occurred_on DESC, created_at DESC',
    );
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Future<void> archiveFinancialAccount(String id) async {
    if (id.trim().isEmpty) return;
    await _db.update('financial_accounts', {
      'active': 0, 'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: [id]);
  }

  /// Unpaid bills, earliest first.
  Future<List<Due>> unpaidDues() async {
    final rows = await _db.query(
      'dues',
      where: 'paid = 0 AND deleted = 0',
      orderBy: 'date',
    );
    return rows.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList();
  }

  Future<void> saveDue(Due due) async {
    _validateDue(due);
    await _db.transaction((txn) async {
      final rows = await txn.query(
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
      await txn.insert('dues', row, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Keeps what the user already did with a bill that is read again.
  Future<void> addDueIfNew(Due due) async {
    _validateDue(due);
    await _db.insert('dues', due.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// Reads both tables in one transaction for a consistent backup snapshot.
  Future<Backup> backup() => _db.transaction((txn) async {
        final entries = await txn.query('entries');
        final dues = await txn.query('dues');
        final links = await txn.query('links');
        final accounts = await txn.query('financial_accounts');
        final billItems = await txn.query('bill_items');
        final smsSources = await txn.query('sms_sources');
        final smsSourceRules = await txn.query('sms_source_rules');
        final smsTemplates = await txn.query('sms_templates');
        final smsAudit = await txn.query('sms_audit');
        final smsOffers = await txn.query('sms_offers');
        return Backup(
          entries.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList(),
          dues.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList(),
          links.map((row) => Link.fromMap(Map<String, Object?>.from(row))).toList(),
          accounts.map((row) => Map<String, Object?>.from(row)).toList(),
          billItems.map((row) => BillItemRecord.fromMap(Map<String, Object?>.from(row))).toList(),
          smsSources.map((row) => Map<String, Object?>.from(row)).toList(),
          smsSourceRules.map((row) => Map<String, Object?>.from(row)).toList(),
          smsTemplates.map((row) => Map<String, Object?>.from(row)).toList(),
          smsAudit.map((row) => Map<String, Object?>.from(row)).toList(),
          smsOffers.map((row) => Map<String, Object?>.from(row)).toList(),
        );
      });

  /// Merges a validated backup atomically. Newer local rows always win.
  Future<int> restore(Backup backup) {
    for (final entry in backup.entries) {
      _validateEntry(entry);
    }
    for (final due in backup.dues) {
      _validateDue(due);
    }
    if (backup.entries.map((e) => e.id).toSet().length != backup.entries.length ||
        backup.dues.map((d) => d.id).toSet().length != backup.dues.length ||
        backup.billItems.map((item) => item.id).toSet().length != backup.billItems.length) {
      throw ArgumentError('Backup contains duplicate record IDs');
    }
    _validateBackupMetadata(backup);
    final backupEntries = {for (final entry in backup.entries) entry.id: entry};
    final itemTotals = <String, int>{};
    for (final item in backup.billItems) {
      final parent = backupEntries[item.entryId];
      _validateBillItem(item);
      if (parent == null || parent.isIncome || parent.billFile.isEmpty) {
        throw ArgumentError('Bill item has no valid parent expense');
      }
      itemTotals[item.entryId] = (itemTotals[item.entryId] ?? 0) + item.amountCents;
    }
    for (final total in itemTotals.entries) {
      if (backupEntries[total.key]!.amountCents != total.value) {
        throw ArgumentError('Bill item total does not match its expense');
      }
    }

    return _db.transaction((txn) async {
      var changed = 0;

      Future<void> merge(String table, Map<String, Object?> row) async {
        final old = await txn.query(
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
        await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
        changed++;
      }

      for (final entry in backup.entries) {
        await merge('entries', entry.toMap());
      }
      for (final due in backup.dues) {
        await merge('dues', due.toMap());
      }
      for (final link in backup.links) {
        await merge('links', link.toMap());
      }
      for (final account in backup.accounts) {
        await merge('financial_accounts', account);
      }
      for (final item in backup.billItems) {
        // Do not attach older bill lines to a newer local parent expense.
        final parentRows = await txn.query(
          'entries',
          columns: ['updated_at', 'amount_cents', 'deleted'],
          where: 'id = ?',
          whereArgs: [item.entryId],
          limit: 1,
        );
        if (parentRows.isEmpty ||
            parentRows.first['amount_cents'] != itemTotals[item.entryId] ||
            (parentRows.first['updated_at'] as int) >
                backupEntries[item.entryId]!.updatedAt) {
          continue;
        }
        await merge('bill_items', item.toMap());
      }

      Future<void> mergeByKey(
        String table,
        Map<String, Object?> row,
        List<String> keyColumns,
      ) async {
        final where = keyColumns.map((key) => '$key = ?').join(' AND ');
        final old = await txn.query(
          table,
          where: where,
          whereArgs: keyColumns.map((key) => row[key]).toList(),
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
              throw StateError('Backup conflicts with a local SMS rule updated at the same time.');
            }
            return;
          }
        }
        await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
        changed++;
      }

      for (final row in backup.smsSources) {
        await mergeByKey('sms_sources', row, ['sender_key']);
      }
      for (final row in backup.smsSourceRules) {
        await mergeByKey('sms_source_rules', row, ['sender_key', 'message_kind']);
      }
      for (final row in backup.smsTemplates) {
        await mergeByKey('sms_templates', row, ['sender_key', 'fingerprint']);
      }
      for (final row in backup.smsAudit) {
        final old = await txn.query(
          'sms_audit', where: 'id = ?', whereArgs: [row['id']], limit: 1,
        );
        if (old.isEmpty) {
          await txn.insert('sms_audit', row, conflictAlgorithm: ConflictAlgorithm.abort);
          changed++;
        } else {
          final oldRow = Map<String, Object?>.from(old.first);
          if (!row.keys.every((key) => oldRow[key] == row[key])) {
            throw StateError('Backup contains a conflicting SMS audit record.');
          }
        }
      }
      for (final row in backup.smsOffers) {
        final old = await txn.query(
          'sms_offers', where: 'id = ?', whereArgs: [row['id']], limit: 1,
        );
        if (old.isEmpty) {
          await txn.insert('sms_offers', row, conflictAlgorithm: ConflictAlgorithm.abort);
          changed++;
        } else {
          final oldRow = Map<String, Object?>.from(old.first);
          if (oldRow['sender_key'] != row['sender_key'] ||
              oldRow['fingerprint'] != row['fingerprint'] ||
              oldRow['received_at'] != row['received_at'] ||
              oldRow['masked_body'] != row['masked_body']) {
            throw StateError('Backup contains a conflicting SMS offer.');
          }
          // A dismissed offer must never be made visible again by restoring
          // an older backup.
          if (oldRow['dismissed'] != 1 && row['dismissed'] == 1) {
            await txn.update(
              'sms_offers', {'dismissed': 1},
              where: 'id = ?', whereArgs: [row['id']],
            );
            changed++;
          }
        }
      }
      return changed;
    });
  }


  void _validateBackupMetadata(Backup backup) {
    bool onlyKeys(Map<String, Object?> row, Set<String> allowed) =>
        row.keys.every(allowed.contains);
    final sourceIds = <String>{};
    for (final row in backup.smsSources) {
      final sender = row['sender_key'];
      final name = row['display_name'];
      final status = row['status'];
      final updated = row['updated_at'];
      if (!onlyKeys(row, const {'sender_key', 'display_name', 'status', 'updated_at'}) ||
          sender is! String || sender.trim().isEmpty ||
          name is! String || name.trim().isEmpty ||
          status is! String ||
          !const {'pending', 'approved', 'paused', 'blocked'}.contains(status) ||
          updated is! int || updated < 0 ||
          !sourceIds.add(sender)) {
        throw ArgumentError('Backup contains invalid SMS source metadata');
      }
    }
    const validSmsKinds = {'purchase', 'billPayment', 'incomingTransfer', 'outgoingTransfer', 'refundOrReversal', 'cardRepayment', 'loanRepayment', 'billNotice', 'security', 'unknown'};
    const validTemplateKinds = {'purchase', 'billPayment', 'incomingTransfer', 'outgoingTransfer', 'refundOrReversal', 'cardRepayment', 'loanRepayment', 'billNotice'};
    final ruleIds = <String>{};
    for (final row in backup.smsSourceRules) {
      final sender = row['sender_key'];
      final kind = row['message_kind'];
      final action = row['action'];
      final updated = row['updated_at'];
      if (!onlyKeys(row, const {'sender_key', 'message_kind', 'action', 'updated_at'}) ||
          sender is! String || sender.trim().isEmpty ||
          kind is! String || !validSmsKinds.contains(kind) ||
          action is! String ||
          !const {'allow', 'review', 'ignore'}.contains(action) ||
          (kind == 'security' && action != 'ignore') ||
          updated is! int || updated < 0 ||
          !ruleIds.add('$sender|$kind')) {
        throw ArgumentError('Backup contains invalid SMS source rules');
      }
    }
    final templateIds = <String>{};
    for (final row in backup.smsTemplates) {
      final sender = row['sender_key'];
      final fingerprint = row['fingerprint'];
      final kind = row['message_kind'];
      final approved = row['approved'];
      final sample = row['sample_masked'];
      final updated = row['updated_at'];
      if (!onlyKeys(row, const {'sender_key', 'fingerprint', 'message_kind', 'approved', 'sample_masked', 'updated_at'}) ||
          sender is! String || sender.trim().isEmpty ||
          fingerprint is! String || fingerprint.trim().isEmpty ||
          kind is! String || !validTemplateKinds.contains(kind) ||
          approved is! int || (approved != 0 && approved != 1) ||
          sample is! String ||
          updated is! int || updated < 0 ||
          !templateIds.add('$sender|$fingerprint')) {
        throw ArgumentError('Backup contains invalid SMS templates');
      }
    }
    final auditIds = <String>{};
    for (final row in backup.smsAudit) {
      final id = row['id'];
      final sender = row['sender_key'];
      final fingerprint = row['fingerprint'];
      final kind = row['message_kind'];
      final decision = row['decision'];
      final reason = row['reason'];
      final occurred = row['occurred_at'];
      if (!onlyKeys(row, const {'id', 'sender_key', 'fingerprint', 'message_kind', 'decision', 'reason', 'occurred_at'}) ||
          id is! String || id.trim().isEmpty ||
          sender is! String || sender.trim().isEmpty ||
          fingerprint is! String || fingerprint.trim().isEmpty ||
          kind is! String || kind.trim().isEmpty ||
          decision is! String || decision.trim().isEmpty ||
          reason is! String ||
          occurred is! int || occurred < 0 ||
          !auditIds.add(id)) {
        throw ArgumentError('Backup contains invalid SMS audit metadata');
      }
    }
    final offerIds = <String>{};
    for (final row in backup.smsOffers) {
      final id = row['id'];
      final sender = row['sender_key'];
      final fingerprint = row['fingerprint'];
      final received = row['received_at'];
      final body = row['masked_body'];
      final dismissed = row['dismissed'];
      if (!onlyKeys(row, const {'id', 'sender_key', 'fingerprint', 'received_at', 'masked_body', 'dismissed'}) ||
          id is! String || id.trim().isEmpty ||
          sender is! String || sender.trim().isEmpty ||
          fingerprint is! String || fingerprint.trim().isEmpty ||
          received is! int || received < 0 ||
          body is! String ||
          dismissed is! int || (dismissed != 0 && dismissed != 1) ||
          !offerIds.add(id)) {
        throw ArgumentError('Backup contains invalid SMS offer metadata');
      }
    }
  }

  void _validateBillItem(BillItemRecord item) {
    if (item.id.trim().isEmpty ||
        item.entryId.trim().isEmpty ||
        item.description.trim().isEmpty ||
        item.category.trim().isEmpty ||
        item.quantity < 1 ||
        item.quantity > 999 ||
        item.amountCents == 0 ||
        (!item.isAdjustment && item.amountCents < 0) ||
        (item.unitPriceCents != null && item.unitPriceCents! <= 0) ||
        item.updatedAt < 0 ||
        !item.verified) {
      throw ArgumentError('Invalid bill item details');
    }
  }

  /// Saves a parent expense and all its verified line items atomically.
  /// The parent amount must equal the sum of item amounts exactly.
  Future<void> saveBillExpense(Entry entry, List<BillItemRecord> items) async {
    _validateEntry(entry);
    if (entry.isIncome || entry.billFile.isEmpty || items.isEmpty) {
      throw ArgumentError('A bill expense requires a photo and at least one item');
    }
    final ids = <String>{};
    var total = 0;
    for (final item in items) {
      _validateBillItem(item);
      if (item.entryId != entry.id || !ids.add(item.id)) {
        throw ArgumentError('Bill item IDs and parent references must be valid and unique');
      }
      total += item.amountCents;
    }
    if (total != entry.amountCents) {
      throw ArgumentError('Bill item total must exactly match the expense amount');
    }

    await _db.transaction((txn) async {
      final rows = await txn.query(
        'entries',
        columns: ['updated_at'],
        where: 'id = ?',
        whereArgs: [entry.id],
        limit: 1,
      );
      final parent = entry.toMap();
      if (rows.isNotEmpty) {
        final previous = rows.first['updated_at'] as int;
        if ((parent['updated_at'] as int) <= previous) {
          parent['updated_at'] = previous + 1;
        }
      }
      await txn.insert('entries', parent,
          conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.delete('bill_items', where: 'entry_id = ?', whereArgs: [entry.id]);
      for (final item in items) {
        final row = item.toMap();
        row['updated_at'] = parent['updated_at'];
        await txn.insert('bill_items', row);
      }
    });
  }

  /// Verified item lines for an active parent expense.
  Future<List<BillItemRecord>> billItems(String entryId) async {
    if (entryId.trim().isEmpty) return [];
    final rows = await _db.rawQuery(
      'SELECT bi.* FROM bill_items bi '
      'INNER JOIN entries e ON e.id = bi.entry_id '
      'WHERE bi.entry_id = ? AND e.deleted = 0 '
      'ORDER BY bi.rowid',
      [entryId],
    );
    return rows
        .map((row) => BillItemRecord.fromMap(Map<String, Object?>.from(row)))
        .toList();
  }

  /// Records for one month, newest first. [month] must be YYYY-MM.
  Future<List<Entry>> month(String month) async {
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)) {
      throw ArgumentError.value(month, 'month', 'Expected a valid YYYY-MM month');
    }
    final rows = await _db.query(
      'entries',
      where: 'deleted = 0 AND date LIKE ?',
      whereArgs: ['$month-%'],
      orderBy: 'date DESC, updated_at DESC',
    );
    return rows.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList();
  }

  Future<List<Entry>> all() async {
    final rows = await _db.query(
      'entries',
      where: 'deleted = 0',
      orderBy: 'date DESC, updated_at DESC',
    );
    return rows.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList();
  }

  /// Includes deleted IDs so an imported SMS cannot resurrect a deleted item.
  Future<Set<String>> allIds() async {
    final rows = await _db.query('entries', columns: ['id']);
    return rows.map((row) => row['id'] as String).toSet();
  }

  Future<void> save(Entry entry) async {
    _validateEntry(entry);
    await _db.transaction((txn) => _saveEntry(txn, entry));
  }

  Future<void> _saveEntry(Transaction txn, Entry entry) async {
    final rows = await txn.query(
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
    final itemRows = await txn.query(
      'bill_items',
      columns: ['amount_cents'],
      where: 'entry_id = ?',
      whereArgs: [entry.id],
    );
    if (itemRows.isNotEmpty) {
      final itemTotal = itemRows.fold<int>(
        0,
        (sum, item) => sum + (item['amount_cents'] as int),
      );
      if (itemTotal != entry.amountCents || entry.isIncome || entry.billFile.isEmpty) {
        throw ArgumentError('Expense amount cannot differ from its verified bill item total');
      }
    }
    await txn.insert('entries', row, conflictAlgorithm: ConflictAlgorithm.replace);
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
        final rowId = await txn.insert(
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
      final rows = await txn.query(
        'entries',
        columns: ['updated_at', 'deleted'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty || rows.first['deleted'] == 1) return;
      final previous = rows.first['updated_at'] as int;
      final now = DateTime.now().millisecondsSinceEpoch;
      await txn.update(
        'entries',
        {'deleted': 1, 'updated_at': now > previous ? now : previous + 1},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  File _billFile(String name) {
    final end = String.fromCharCode(36);
    if (name.isEmpty ||
        p.basename(name) != name ||
        name.contains('..') ||
        name == BillAttachmentCipher.directoryMarkerFileName ||
        !RegExp('^[A-Za-z0-9._-]{1,128}' + end).hasMatch(name)) {
      throw ArgumentError('Invalid bill attachment name');
    }
    return File(p.join(billDir.path, name));
  }

  Future<Uint8List> readBillBytes(String name) async {
    _ensureOpen();
    final file = _billFile(name);
    if (!await file.exists()) {
      throw FileSystemException('Bill attachment is unavailable');
    }
    final stored = await file.readAsBytes();
    final key = _databaseKey;
    if (key == null) return Uint8List.fromList(stored);
    return BillAttachmentCipher.decryptBytes(stored, key, fileName: name);
  }

  Future<Uint8List> encodeBillBytes(String name, List<int> plaintext) async {
    _ensureOpen();
    _billFile(name);
    final key = _databaseKey;
    if (key == null) return Uint8List.fromList(plaintext);
    return BillAttachmentCipher.encryptBytes(plaintext, key, fileName: name);
  }

  Future<void> writeBillBytes(String name, List<int> plaintext) async {
    final encoded = await encodeBillBytes(name, plaintext);
    await _billFile(name).writeAsBytes(encoded, flush: true);
    await refreshBillAttachmentManifest();
  }

  Future<void> refreshBillAttachmentManifest() async {
    _ensureOpen();
    final key = _databaseKey;
    if (key == null) return;
    try {
      await BillAttachmentCipher.refreshDirectoryMarkerIfPresent(billDir, key);
    } catch (_) {
      // The marker is a startup optimisation, not the source of truth.
      // Per-file AES-GCM authentication remains mandatory on every read.
    }
  }

  Future<String> keepBillBytes(
    List<int> bytes, {
    String? extension,
  }) async {
    _ensureOpen();
    final requestedExtension = (extension ?? '').toLowerCase();
    final safeExtension =
        RegExp(r'^\.[a-z0-9]{1,8}' + String.fromCharCode(36))
                .hasMatch(requestedExtension)
            ? requestedExtension
            : '.img';
    final name = newId() + safeExtension;
    await writeBillBytes(name, bytes);
    return name;
  }

  Future<String> keepBill(String sourcePath) async {
    _ensureOpen();
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Selected bill photo no longer exists');
    }
    return keepBillBytes(
      await source.readAsBytes(),
      extension: p.extension(sourcePath),
    );
  }

  Future<void> removeBill(String name) async {
    _ensureOpen();
    if (name.isEmpty) return;
    final file = _billFile(name);
    if (await file.exists()) {
      await file.delete();
      await refreshBillAttachmentManifest();
    }
  }

  /// Reads a small app-private setting encrypted with a key derived from the
  /// SQLCipher database key. This avoids plaintext preference files and does
  /// not require a database schema migration.
  Future<String?> readEncryptedPrivateSetting(String name) async {
    _ensureOpen();
    _validatePrivateSettingName(name);
    final key = _databaseKey;
    if (key == null || key.isEmpty) {
      throw StateError('Encrypted private settings are unavailable in this store.');
    }
    final directory = Directory(p.join(billDir.parent.path, 'private-settings'));
    final file = File(p.join(directory.path, '$name.enc'));
    if (!await file.exists()) return null;
    final encrypted = await file.readAsBytes();
    final plaintext = await PrivateDataCipher.decryptBytes(
      encrypted,
      key,
      settingName: name,
    );
    try {
      return utf8.decode(plaintext);
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
  }

  /// Atomically writes a small app-private setting as authenticated ciphertext.
  Future<void> writeEncryptedPrivateSetting(String name, String value) async {
    _ensureOpen();
    _validatePrivateSettingName(name);
    final key = _databaseKey;
    if (key == null || key.isEmpty) {
      throw StateError('Encrypted private settings are unavailable in this store.');
    }
    final directory = Directory(p.join(billDir.parent.path, 'private-settings'));
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, '$name.enc'));
    final temporary = File('${file.path}.new');
    final plaintext = Uint8List.fromList(utf8.encode(value));
    try {
      final encrypted = await PrivateDataCipher.encryptBytes(
        plaintext,
        key,
        settingName: name,
      );
      await temporary.writeAsBytes(encrypted, flush: true);
      await temporary.rename(file.path);
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
      if (await temporary.exists()) {
        await temporary.delete();
      }
    }
  }

  void _validatePrivateSettingName(String name) {
    if (!RegExp(r'^[a-z0-9_-]{1,64}$').hasMatch(name)) {
      throw ArgumentError.value(name, 'name', 'Invalid private setting name');
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('The financial store is closed.');
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _databaseKey = null;
    await _db.close();
  }
}
