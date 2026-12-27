import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart'
    show Database, DatabaseExecutor, ConflictAlgorithm;
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;

import 'security/encrypted_attachment_store.dart';

import 'backup.dart';
import 'due.dart';
import 'entry.dart';

/// Local-first SQLite store. Every write that affects multiple records is
/// committed in a single SQLite transaction.
class Store {
  Store._(this._db, this.billDir, this._dataKey);

  /// Creates a store around an already-open database for integration tests.
  Store.testing(Database database, Directory billDirectory, {List<int>? dataKey})
      : this._(database, billDirectory, dataKey);

  final Database _db;
  final Directory billDir;
  final List<int>? _dataKey;
  final EncryptedAttachmentStore _attachments = EncryptedAttachmentStore();

  static Future<Store> open({required List<int> dataKey}) async {
    if (dataKey.length != 32) throw ArgumentError('Database key must be 256 bits.');
    final databasePath = p.join(await cipher.getDatabasesPath(), 'finance.db');
    final password = base64Encode(dataKey);
    final db = await _openEncryptedDatabase(databasePath, password);
    try {
      await _ensureSchema(db);
      final docs = await getApplicationDocumentsDirectory();
      final billDir = Directory(p.join(docs.path, 'bills'));
      await billDir.create(recursive: true);
      await _encryptLegacyAttachments(db, billDir, dataKey);
      return Store._(db, billDir, dataKey);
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
    await db.execute('PRAGMA user_version = 8');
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
      path, password: password, version: 8,
      onCreate: (database, _) => _ensureSchema(database),
      onUpgrade: (database, _, __) => _ensureSchema(database),
    );
    try {
      await db.rawQuery('SELECT count(*) FROM sqlite_master');
      final integrity = await db.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty || integrity.first.values.first != 'ok') {
        throw StateError('Encrypted database integrity check failed.');
      }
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
      final integrity = await encrypted.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty || integrity.first.values.first != 'ok') {
        throw StateError('Database encryption migration verification failed.');
      }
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
        await verified.rawQuery('SELECT count(*) FROM sqlite_master');
        final check = await verified.rawQuery('PRAGMA integrity_check');
        if (check.isEmpty || check.first.values.first != 'ok') {
          throw StateError('Encrypted database failed post-migration verification.');
        }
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

  static Future<void> _encryptLegacyAttachments(
    Database db, Directory directory, List<int> dataKey,
  ) async {
    await directory.create(recursive: true);
    final entries = await db.query('entries', columns: ['bill_file']);
    final names = entries.map((row) => row['bill_file'] as String)
        .where((name) => name.isNotEmpty).toSet();
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final filename = p.basename(entity.path);
      if (filename.endsWith('.plaintext-backup') ||
          filename.endsWith('.encrypted.tmp') ||
          filename.endsWith('.tmp')) continue;
      names.add(filename);
    }
    for (final name in names) {
      if (p.basename(name) != name || name.contains('..') ||
          !RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(name)) {
        throw StateError('Unsafe bill-photo filename found in storage.');
      }
      final file = File(p.join(directory.path, name));
      final backup = File(file.path + '.plaintext-backup');
      if (!await file.exists() && await backup.exists()) {
        await backup.rename(file.path);
      }
      if (!await file.exists()) continue;
      if (await EncryptedAttachmentStore.isEncryptedFile(file)) {
        if (await backup.exists()) await backup.delete();
        continue;
      }
      final clearBytes = await file.readAsBytes();
      final temporary = File(file.path + '.encrypted.tmp');
      if (await temporary.exists()) await temporary.delete();
      await EncryptedAttachmentStore().write(
        destination: temporary, clearBytes: clearBytes,
        dataKey: dataKey, attachmentId: name,
      );
      if (await backup.exists()) {
        await temporary.delete();
        throw StateError('A legacy bill-photo backup already exists.');
      }
      await file.rename(backup.path);
      try {
        await temporary.rename(file.path);
        await backup.delete();
      } catch (_) {
        if (!await file.exists() && await backup.exists()) {
          await backup.rename(file.path);
        }
        rethrow;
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
      'CREATE INDEX IF NOT EXISTS idx_entries_month '
      'ON entries(deleted, date, updated_at)',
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
  }) async {
    final senderKey = _senderKey(sender);
    if (senderKey.isEmpty || fingerprint.isEmpty || occurredAt < 0) return;
    final id = 'audit-${_stableHash('$senderKey|$fingerprint|$occurredAt|$decision')}';
    await _db.insert('sms_audit', {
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
    'billNotice',
    'security',
    'unknown',
  ];

  String defaultSmsAction(String kind) {
    if (kind == 'security') return 'ignore';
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
    'refundOrReversal', 'cardRepayment', 'billNotice', 'security', 'unknown',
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
    if (entry.billFile.isNotEmpty &&
        (!RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(entry.billFile) ||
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
      if (limit is! int || limit < original || outstanding > limit || statementDay is! int ||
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

  /// Refreshes a bill from a newer statement without undoing paid/deleted flags.
  Future<void> refreshDueFromSms(Due due) async {
    _validateDue(due);
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'dues',
        where: 'id = ?',
        whereArgs: [due.id],
        limit: 1,
      );
      if (rows.isEmpty) {
        await txn.insert('dues', due.toMap());
        return;
      }
      final old = Due.fromMap(Map<String, Object?>.from(rows.first));
      if (old.paid || old.deleted || due.updatedAt <= old.updatedAt) return;
      await txn.update(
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

  /// Reads both tables in one transaction for a consistent backup snapshot.
  Future<Backup> backup() => _db.transaction((txn) async {
        final entries = await txn.query('entries');
        final dues = await txn.query('dues');
        return Backup(
          entries.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList(),
          dues.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList(),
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
        backup.dues.map((d) => d.id).toSet().length != backup.dues.length) {
      throw ArgumentError('Backup contains duplicate record IDs');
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
      return changed;
    });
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
    await _db.transaction((txn) async {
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
      await txn.insert('entries', row, conflictAlgorithm: ConflictAlgorithm.replace);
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
    );
    return name;
  }

  Future<Uint8List> readBill(String name) async {
    final key = _dataKey;
    if (key == null) throw StateError('Encrypted attachment key is unavailable.');
    final bytes = await _attachments.read(
      source: billFile(name), dataKey: key, attachmentId: name,
    );
    return Uint8List.fromList(bytes);
  }

  Future<void> removeBill(String name) async {
    if (name.isEmpty) return;
    final file = billFile(name);
    if (await file.exists()) await file.delete();
  }

  Future<void> close() => _db.close();
}
).hasMatch(name)) {
        throw StateError('Unsafe bill-photo filename found in database.');
      }
      final file = File(p.join(directory.path, name));
      final backup = File(file.path + '.plaintext-backup');
      if (!await file.exists() && await backup.exists()) {
        await backup.rename(file.path);
      }
      if (!await file.exists()) continue;
      if (await EncryptedAttachmentStore.isEncryptedFile(file)) {
        if (await backup.exists()) await backup.delete();
        continue;
      }
      final clearBytes = await file.readAsBytes();
      final temporary = File(file.path + '.encrypted.tmp');
      if (await temporary.exists()) await temporary.delete();
      await EncryptedAttachmentStore().write(
        destination: temporary, clearBytes: clearBytes,
        dataKey: dataKey, attachmentId: name,
      );
      if (await backup.exists()) {
        await temporary.delete();
        throw StateError('A legacy bill-photo backup already exists.');
      }
      await file.rename(backup.path);
      try {
        await temporary.rename(file.path);
        await backup.delete();
      } catch (_) {
        if (!await file.exists() && await backup.exists()) {
          await backup.rename(file.path);
        }
        rethrow;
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
      'CREATE INDEX IF NOT EXISTS idx_entries_month '
      'ON entries(deleted, date, updated_at)',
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
  }) async {
    final senderKey = _senderKey(sender);
    if (senderKey.isEmpty || fingerprint.isEmpty || occurredAt < 0) return;
    final id = 'audit-${_stableHash('$senderKey|$fingerprint|$occurredAt|$decision')}';
    await _db.insert('sms_audit', {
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
    'billNotice',
    'security',
    'unknown',
  ];

  String defaultSmsAction(String kind) {
    if (kind == 'security') return 'ignore';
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
    'refundOrReversal', 'cardRepayment', 'billNotice', 'security', 'unknown',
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
    if (entry.billFile.isNotEmpty &&
        (!RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(entry.billFile) ||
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
      if (limit is! int || limit < original || outstanding > limit || statementDay is! int ||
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

  /// Refreshes a bill from a newer statement without undoing paid/deleted flags.
  Future<void> refreshDueFromSms(Due due) async {
    _validateDue(due);
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'dues',
        where: 'id = ?',
        whereArgs: [due.id],
        limit: 1,
      );
      if (rows.isEmpty) {
        await txn.insert('dues', due.toMap());
        return;
      }
      final old = Due.fromMap(Map<String, Object?>.from(rows.first));
      if (old.paid || old.deleted || due.updatedAt <= old.updatedAt) return;
      await txn.update(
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

  /// Reads both tables in one transaction for a consistent backup snapshot.
  Future<Backup> backup() => _db.transaction((txn) async {
        final entries = await txn.query('entries');
        final dues = await txn.query('dues');
        return Backup(
          entries.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList(),
          dues.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList(),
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
        backup.dues.map((d) => d.id).toSet().length != backup.dues.length) {
      throw ArgumentError('Backup contains duplicate record IDs');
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
      return changed;
    });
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
    await _db.transaction((txn) async {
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
      await txn.insert('entries', row, conflictAlgorithm: ConflictAlgorithm.replace);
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
    );
    return name;
  }

  Future<Uint8List> readBill(String name) async {
    final key = _dataKey;
    if (key == null) throw StateError('Encrypted attachment key is unavailable.');
    final bytes = await _attachments.read(
      source: billFile(name), dataKey: key, attachmentId: name,
    );
    return Uint8List.fromList(bytes);
  }

  Future<void> removeBill(String name) async {
    if (name.isEmpty) return;
    final file = billFile(name);
    if (await file.exists()) await file.delete();
  }

  Future<void> close() => _db.close();
}
