import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'backup.dart';
import '../bills/models/bill_item.dart';
import 'database_encryption.dart';
import '../bills/models/due.dart';
import '../records/models/entry.dart';
import '../records/accounting/accounting.dart';
import '../records/matching/matching.dart';
import '../inbox/sms/sms_queue.dart';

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
  Store._(this._db, this.billDir);

  /// Creates a store around an already-open database for integration tests.
  Store.testing(Database database, Directory billDirectory)
      : this._(database, billDirectory);

  final Database _db;
  final Directory billDir;

  static Future<Store> open() async {
    final path = p.join(await getDatabasesPath(), 'finance.db');
    final key = await databaseKey();
    await encryptPlainDatabase(path, key);
    final db = await openDatabase(
      path,
      password: key,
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
        await addAccountingTables(db);
        await _addAccountingTables(db);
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
      final docs = await getApplicationDocumentsDirectory();
      final billDir = Directory(p.join(docs.path, 'bills'));
      await billDir.create(recursive: true);
      await removePlainCopy(path);
    return Store._(db, billDir);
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

  /// Local ledger accounts and immutable accounting events. Existing card
  /// balances continue to live in financial_accounts; card IDs are shared.
  static Future<void> addAccountingTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS accounting_accounts (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL CHECK (kind IN ('bank', 'wallet', 'cash', 'loanReceivable', 'loanPayable')),
        name TEXT NOT NULL,
        provider TEXT NOT NULL DEFAULT '',
        opening_balance_cents INTEGER NOT NULL,
        balance_cents INTEGER NOT NULL,
        active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS accounting_transactions (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
        date TEXT NOT NULL,
        source_account_id TEXT,
        destination_account_id TEXT,
        category TEXT NOT NULL DEFAULT '',
        payment_channel TEXT NOT NULL DEFAULT '',
        counterparty TEXT NOT NULL DEFAULT '',
        note TEXT NOT NULL DEFAULT '',
        related_transaction_id TEXT,
        spending_delta_cents INTEGER NOT NULL DEFAULT 0,
        income_delta_cents INTEGER NOT NULL DEFAULT 0,
        postings_json TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_accounting_transactions_date ON accounting_transactions(date DESC, updated_at DESC)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_accounting_transactions_related ON accounting_transactions(related_transaction_id)');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS accounting_statement_lines (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL,
        account_kind TEXT NOT NULL CHECK (account_kind IN ('bankOrWallet', 'creditCard')),
        direction TEXT NOT NULL CHECK (direction IN ('debit', 'credit')),
        amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
        date TEXT NOT NULL,
        description TEXT NOT NULL,
        reference TEXT NOT NULL DEFAULT '',
        related_account_id TEXT,
        paired INTEGER NOT NULL DEFAULT 0 CHECK (paired IN (0, 1)),
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS accounting_card_payment_pairs (
        id TEXT PRIMARY KEY,
        bank_line_id TEXT NOT NULL,
        card_line_id TEXT NOT NULL,
        amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
        status TEXT NOT NULL CHECK (status IN ('pending', 'posted')),
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('CREATE UNIQUE INDEX IF NOT EXISTS idx_card_payment_bank_line ON accounting_card_payment_pairs(bank_line_id)');
    await db.execute('CREATE UNIQUE INDEX IF NOT EXISTS idx_card_payment_card_line ON accounting_card_payment_pairs(card_line_id)');
  }

  /// Returns asset/loan accounts plus each active card as a distinct liability.
  Future<List<LedgerAccount>> accountingAccounts({bool includeInactive = false}) async {
    final rows = await _db.query('accounting_accounts',
      where: includeInactive ? null : 'active = 1',
      orderBy: 'kind, name');
    final cards = await _db.query('financial_accounts',
      where: includeInactive ? "account_type = 'creditCard'" : "account_type = 'creditCard' AND active = 1",
      orderBy: 'name');
    return [
      for (final row in rows)
        LedgerAccount(
          id: row['id'] as String,
          name: row['name'] as String,
          kind: AccountKind.values.byName(row['kind'] as String),
          openingBalanceCents: row['opening_balance_cents'] as int,
          balanceCents: row['balance_cents'] as int,
        ),
      for (final row in cards)
        LedgerAccount(
          id: row['id'] as String,
          name: row['name'] as String,
          kind: AccountKind.creditCard,
          openingBalanceCents: row['outstanding_cents'] as int,
          balanceCents: row['outstanding_cents'] as int,
        ),
    ];
  }

  /// Creates or renames a non-card account without resetting its live balance.
  Future<void> saveAccountingAccount({
    required String id,
    required AccountKind kind,
    required String name,
    String provider = '',
    required int openingBalanceCents,
  }) async {
    if (id.trim().isEmpty || name.trim().isEmpty ||
        {AccountKind.creditCard}.contains(kind) || openingBalanceCents < 0) {
      throw ArgumentError('Invalid bank, wallet, cash or loan account');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      final old = await txn.query('accounting_accounts',
        where: 'id = ?', whereArgs: [id], limit: 1);
      final row = <String, Object?>{
        'id': id,
        'kind': kind.name,
        'name': name.trim(),
        'provider': provider.trim(),
        'opening_balance_cents': old.isEmpty ? openingBalanceCents : old.first['opening_balance_cents'],
        'balance_cents': old.isEmpty ? openingBalanceCents : old.first['balance_cents'],
        'active': 1,
        'updated_at': now,
      };
      await txn.insert('accounting_accounts', row,
        conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Posts an event and its balance/reporting effects atomically. Replaying an
  /// already-posted ID is a no-op, including all account balance changes.
  Future<bool> postAccountingTransaction(LedgerTransaction event) async {
    final existing = await _db.query('accounting_transactions',
      columns: ['id'], where: 'id = ?', whereArgs: [event.id], limit: 1);
    if (existing.isNotEmpty) return false;
    return _db.transaction((txn) async {
      final duplicate = await txn.query('accounting_transactions',
        columns: ['id'], where: 'id = ?', whereArgs: [event.id], limit: 1);
      if (duplicate.isNotEmpty) return false;

      final accountRows = await txn.query('accounting_accounts', where: 'active = 1');
      final cardRows = await txn.query('financial_accounts',
        where: "account_type = 'creditCard' AND active = 1");
      final accounts = <String, LedgerAccount>{
        for (final row in accountRows)
          row['id'] as String: LedgerAccount(
            id: row['id'] as String,
            name: row['name'] as String,
            kind: AccountKind.values.byName(row['kind'] as String),
            openingBalanceCents: row['opening_balance_cents'] as int,
            balanceCents: row['balance_cents'] as int,
          ),
        for (final row in cardRows)
          row['id'] as String: LedgerAccount(
            id: row['id'] as String,
            name: row['name'] as String,
            kind: AccountKind.creditCard,
            openingBalanceCents: row['outstanding_cents'] as int,
            balanceCents: row['outstanding_cents'] as int,
          ),
      };
      const paymentChannels = {'', 'online', 'inStore', 'atm', 'qr', 'bankTransfer', 'other'};
    if (!paymentChannels.contains(event.paymentChannel)) {
      throw ArgumentError('Unsupported payment channel');
    }
    if (event.relatedTransactionId != null) {
      final originalRows = await txn.query('accounting_transactions',
        where: 'id = ?', whereArgs: [event.relatedTransactionId], limit: 1);
      if (originalRows.isEmpty) {
        throw ArgumentError('The original transaction could not be found.');
      }
      final original = originalRows.single;
      final originalKind = original['kind'] as String;
      if (event.kind == TransactionKind.sharedExpenseContribution &&
          !{TransactionKind.expense.name, TransactionKind.cardPurchase.name}.contains(originalKind)) {
        throw ArgumentError('A shared contribution must link to an original expense.');
      }
      if ({TransactionKind.refundToBank, TransactionKind.cardRefund}.contains(event.kind) &&
          !{TransactionKind.expense.name, TransactionKind.cardPurchase.name,
            TransactionKind.cardInterestOrFee.name}.contains(originalKind)) {
        throw ArgumentError('A refund must link to an original purchase or fee.');
      }
      final priorRows = await txn.rawQuery(
        'SELECT COALESCE(SUM(amount_cents), 0) AS total FROM accounting_transactions '
        'WHERE related_transaction_id = ? AND kind IN (?, ?, ?)',
        [event.relatedTransactionId, TransactionKind.sharedExpenseContribution.name,
          TransactionKind.refundToBank.name, TransactionKind.cardRefund.name]);
      final prior = (priorRows.first['total'] as num).toInt();
      final originalAmount = original['amount_cents'] as int;
      if (prior + event.amountCents > originalAmount) {
        throw ArgumentError('Linked contributions and refunds cannot exceed the original amount.');
      }
    }
    final result = AccountingRules.evaluate(event, accounts);
      for (final change in result.accountDeltas) {
        final account = accounts[change.accountId]!;
        final next = account.balanceCents + change.balanceDeltaCents;
        if (next < 0) {
          throw StateError('The transaction would make a liability or receivable balance negative.');
        }
        if (account.kind == AccountKind.creditCard) {
          final limits = await txn.query('financial_accounts',
            columns: ['credit_limit_cents'],
            where: 'id = ? AND account_type = ?',
            whereArgs: [account.id, 'creditCard'], limit: 1);
          if (limits.isEmpty || (limits.first['credit_limit_cents'] is int &&
              next > (limits.first['credit_limit_cents'] as int))) {
            throw StateError('Credit-card transaction exceeds the available credit limit.');
          }
          await txn.update('financial_accounts', {
            'outstanding_cents': next,
            'updated_at': DateTime.now().millisecondsSinceEpoch,
          }, where: 'id = ?', whereArgs: [account.id]);
        } else {
          await txn.update('accounting_accounts', {
            'balance_cents': next,
            'updated_at': DateTime.now().millisecondsSinceEpoch,
          }, where: 'id = ?', whereArgs: [account.id]);
        }
      }

      final postings = [
        for (final delta in result.accountDeltas)
          {'account_id': delta.accountId, 'balance_delta_cents': delta.balanceDeltaCents}
      ];
      await txn.insert('accounting_transactions', {
        'id': event.id,
        'kind': event.kind.name,
        'amount_cents': event.amountCents,
        'date': event.date,
        'source_account_id': event.sourceAccountId,
        'destination_account_id': event.destinationAccountId,
        'category': event.category,
        'payment_channel': event.paymentChannel,
        'counterparty': event.counterparty,
        'note': event.note,
        'related_transaction_id': event.relatedTransactionId,
        'spending_delta_cents': result.spendingDeltaCents,
        'income_delta_cents': result.incomeDeltaCents,
        'postings_json': jsonEncode(postings),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      });
      return true;
    });
  }

  Future<List<Map<String, Object?>>> accountingTransactions({String? month}) async {
    if (month != null && !RegExp(r'^\\d{4}-(0[1-9]|1[0-2])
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

  Future<void> _takeQueuedSms() async {
    try {
      await drainSmsQueue(_db, p.join(p.dirname(_db.path), 'sms_queue.db'));
    } catch (_) {
      // The scan may be writing now. The rows stay and are taken next time.
    }
  }

  /// Pending, masked messages captured by the Android weekly worker.
  Future<List<Map<String, Object?>>> pendingSmsMessages({int limit = 500}) async {
    await _takeQueuedSms();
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
    await _takeQueuedSms();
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
    'billNotice',
    'security',
    'unknown',
  ];

  String defaultSmsAction(String kind) {
    if (kind == 'security') return 'ignore';
    if (kind == 'purchase' || kind == 'billPayment' || kind == 'billNotice') return 'allow';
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
        return Backup(
          entries.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList(),
          dues.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList(),
          links.map((row) => Link.fromMap(Map<String, Object?>.from(row))).toList(),
          accounts.map((row) => Map<String, Object?>.from(row)).toList(),
          billItems.map((row) => BillItemRecord.fromMap(Map<String, Object?>.from(row))).toList(),
          {
            for (final table in _extraColumns.keys)
              table: [
                for (final row in await txn.query(table)) Map<String, Object?>.from(row)
              ],
          }..removeWhere((_, rows) => (rows as List).isEmpty),
        );
      });

  /// Tables a backup also carries, and the only columns taken from it.
  static const _extraColumns = {
    'sms_sources': ['sender_key', 'display_name', 'status', 'updated_at'],
    'sms_source_rules': ['sender_key', 'message_kind', 'action', 'updated_at'],
    'sms_templates': [
      'sender_key', 'fingerprint', 'message_kind', 'approved', 'sample_masked', 'updated_at',
    ],
    'sms_offers': ['id', 'sender_key', 'fingerprint', 'received_at', 'masked_body', 'dismissed'],
    'accounting_accounts': ['id', 'kind', 'name', 'provider', 'opening_balance_cents', 'balance_cents', 'active', 'updated_at'],
    'accounting_transactions': ['id', 'kind', 'amount_cents', 'date', 'source_account_id', 'destination_account_id', 'category', 'payment_channel', 'counterparty', 'note', 'related_transaction_id', 'spending_delta_cents', 'income_delta_cents', 'postings_json', 'updated_at'],
    'accounting_statement_lines': ['id', 'account_id', 'account_kind', 'direction', 'amount_cents', 'date', 'description', 'reference', 'related_account_id', 'paired', 'updated_at'],
    'accounting_card_payment_pairs': ['id', 'bank_line_id', 'card_line_id', 'amount_cents', 'status', 'updated_at'],
  };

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
      // Choices already on this phone win. A damaged row is left out.
      for (final table in _extraColumns.entries) {
        final rows = backup.extras[table.key];
        if (rows is! List) continue;
        for (final row in rows.whereType<Map>()) {
          final values = <String, Object?>{
            for (final column in table.value)
              if (row.containsKey(column) && (row[column] == null || row[column] is String || row[column] is int)) column: row[column]
          };
          if (values.length != table.value.length) continue;
          await txn.insert(table.key, values, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
      return changed;
    });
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
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Selected bill photo no longer exists', sourcePath);
    }
    final extension = p.extension(sourcePath).toLowerCase();
    final safeExtension = RegExp(r'^\.[a-z0-9]{1,8}$').hasMatch(extension)
        ? extension
        : '.img';
    final name = '${newId()}$safeExtension';
    await source.copy(billFile(name).path);
    return name;
  }

  Future<void> removeBill(String name) async {
    if (name.isEmpty) return;
    final file = billFile(name);
    if (await file.exists()) await file.delete();
  }

  Future<void> close() => _db.close();
}
).hasMatch(month)) {
      throw ArgumentError.value(month, 'month', 'Expected YYYY-MM');
    }
    final rows = await _db.query('accounting_transactions',
      where: month == null ? null : 'date LIKE ?',
      whereArgs: month == null ? null : ['$month-%'],
      orderBy: 'date DESC, updated_at DESC');
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Future<({int spendingCents, int incomeCents})> accountingTotals({String? month}) async {
    if (month != null && !RegExp(r'^\\d{4}-(0[1-9]|1[0-2])
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sms_sources (
        sender_key TEXT PRIMARY KEY,
        display_name TEXT NOT NULL,
        status TEXT NOT NULL CHECK (status IN ('pending', 'approved', 'paused', 'blocked')),
        updated_at INTEGER NOT NULL
      )
    ''');
  }
  
  /// Saves imported statement evidence and pairs card repayments regardless
  /// of which statement arrives first. Amount/date alone are never sufficient:
  /// a non-empty exact bank reference and a unique one-to-one match are required.
  Future<int> importStatementObservations(List<StatementObservation> incoming) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final line in incoming) {
      if (line.id.trim().isEmpty || line.accountId.trim().isEmpty ||
          line.amountCents <= 0 || !isValidEntryDate(line.date) ||
          line.description.trim().isEmpty || !{'bankOrWallet', 'creditCard'}.contains(line.accountKind.name)) {
        throw ArgumentError('Invalid statement observation');
      }
    }

    await _db.transaction((txn) async {
      for (final line in incoming) {
        await txn.insert('accounting_statement_lines', {
          'id': line.id,
          'account_id': line.accountId,
          'account_kind': line.accountKind.name,
          'direction': line.direction.name,
          'amount_cents': line.amountCents,
          'date': line.date,
          'description': line.description,
          'reference': line.reference,
          'related_account_id': line.relatedAccountId,
          'paired': 0,
          'updated_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }

      final all = await txn.query('accounting_statement_lines', where: 'paired = 0');
      final banks = all.where((row) =>
        row['account_kind'] == StatementAccountKind.bankOrWallet.name &&
        row['direction'] == StatementDirection.debit &&
        (row['reference'] as String).trim().isNotEmpty).toList();
      final cards = all.where((row) =>
        row['account_kind'] == StatementAccountKind.creditCard.name &&
        row['direction'] == StatementDirection.credit &&
        (row['reference'] as String).trim().isNotEmpty &&
        RegExp(r'^payment\\b', caseSensitive: false)
          .hasMatch((row['description'] as String).trim())).toList();

      bool matches(Map<String, Object?> bank, Map<String, Object?> card) {
        if (bank['reference'] != card['reference'] ||
            bank['amount_cents'] != card['amount_cents']) return false;
        final bankDate = DateTime.parse(bank['date'] as String);
        final cardDate = DateTime.parse(card['date'] as String);
        if (bankDate.difference(cardDate).inDays.abs() > 3) return false;
        final bankRelated = bank['related_account_id'];
        final cardRelated = card['related_account_id'];
        if (bankRelated != null && bankRelated != card['account_id']) return false;
        if (cardRelated != null && cardRelated != bank['account_id']) return false;
        return true;
      }

      for (final bank in banks) {
        final cardMatches = cards.where((card) => matches(bank, card)).toList();
        if (cardMatches.length != 1) continue;
        final card = cardMatches.single;
        final bankMatches = banks.where((candidate) => matches(candidate, card)).toList();
        if (bankMatches.length != 1) continue;
        final bankId = bank['id'] as String;
        final cardId = card['id'] as String;
        final pairId = 'card-payment-$bankId-$cardId';
        await txn.insert('accounting_card_payment_pairs', {
          'id': pairId,
          'bank_line_id': bankId,
          'card_line_id': cardId,
          'amount_cents': bank['amount_cents'],
          'status': 'pending',
          'updated_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.update('accounting_statement_lines', {'paired': 1},
          where: 'id IN (?, ?)', whereArgs: [bankId, cardId]);
      }
    });

    final pending = await _db.query('accounting_card_payment_pairs',
      where: "status = 'pending'", orderBy: 'updated_at, id');
    var posted = 0;
    for (final pair in pending) {
      final bankRows = await _db.query('accounting_statement_lines',
        where: 'id = ?', whereArgs: [pair['bank_line_id']], limit: 1);
      final cardRows = await _db.query('accounting_statement_lines',
        where: 'id = ?', whereArgs: [pair['card_line_id']], limit: 1);
      if (bankRows.isEmpty || cardRows.isEmpty) continue;
      final bank = bankRows.single;
      final card = cardRows.single;
      await postAccountingTransaction(LedgerTransaction(
        id: pair['id'] as String,
        kind: TransactionKind.cardPayment,
        amountCents: pair['amount_cents'] as int,
        date: bank['date'] as String,
        sourceAccountId: bank['account_id'] as String,
        destinationAccountId: card['account_id'] as String,
        note: 'Card payment reconciled from both statements',
      ));
      await _db.update('accounting_card_payment_pairs', {
        'status': 'posted',
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      }, where: 'id = ?', whereArgs: [pair['id']]);
      posted++;
    }
    return posted;
  }

  Future<List<Map<String, Object?>>> unmatchedAccountingStatementLines() async {
    final rows = await _db.query('accounting_statement_lines',
      where: 'paired = 0', orderBy: 'date DESC, id');
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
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

  Future<void> _takeQueuedSms() async {
    try {
      await drainSmsQueue(_db, p.join(p.dirname(_db.path), 'sms_queue.db'));
    } catch (_) {
      // The scan may be writing now. The rows stay and are taken next time.
    }
  }

  /// Pending, masked messages captured by the Android weekly worker.
  Future<List<Map<String, Object?>>> pendingSmsMessages({int limit = 500}) async {
    await _takeQueuedSms();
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
    await _takeQueuedSms();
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
    'billNotice',
    'security',
    'unknown',
  ];

  String defaultSmsAction(String kind) {
    if (kind == 'security') return 'ignore';
    if (kind == 'purchase' || kind == 'billPayment' || kind == 'billNotice') return 'allow';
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
        return Backup(
          entries.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList(),
          dues.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList(),
          links.map((row) => Link.fromMap(Map<String, Object?>.from(row))).toList(),
          accounts.map((row) => Map<String, Object?>.from(row)).toList(),
          billItems.map((row) => BillItemRecord.fromMap(Map<String, Object?>.from(row))).toList(),
          {
            for (final table in _extraColumns.keys)
              table: [
                for (final row in await txn.query(table)) Map<String, Object?>.from(row)
              ],
          }..removeWhere((_, rows) => (rows as List).isEmpty),
        );
      });

  /// Tables a backup also carries, and the only columns taken from it.
  static const _extraColumns = {
    'sms_sources': ['sender_key', 'display_name', 'status', 'updated_at'],
    'sms_source_rules': ['sender_key', 'message_kind', 'action', 'updated_at'],
    'sms_templates': [
      'sender_key', 'fingerprint', 'message_kind', 'approved', 'sample_masked', 'updated_at',
    ],
    'sms_offers': ['id', 'sender_key', 'fingerprint', 'received_at', 'masked_body', 'dismissed'],
    'accounting_accounts': ['id', 'kind', 'name', 'provider', 'opening_balance_cents', 'balance_cents', 'active', 'updated_at'],
    'accounting_transactions': ['id', 'kind', 'amount_cents', 'date', 'source_account_id', 'destination_account_id', 'category', 'counterparty', 'note', 'related_transaction_id', 'spending_delta_cents', 'income_delta_cents', 'postings_json', 'updated_at'],
  };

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
      // Choices already on this phone win. A damaged row is left out.
      for (final table in _extraColumns.entries) {
        final rows = backup.extras[table.key];
        if (rows is! List) continue;
        for (final row in rows.whereType<Map>()) {
          final values = <String, Object?>{
            for (final column in table.value)
              if (row[column] is String || row[column] is int) column: row[column]
          };
          if (values.length != table.value.length) continue;
          await txn.insert(table.key, values, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
      return changed;
    });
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
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Selected bill photo no longer exists', sourcePath);
    }
    final extension = p.extension(sourcePath).toLowerCase();
    final safeExtension = RegExp(r'^\.[a-z0-9]{1,8}$').hasMatch(extension)
        ? extension
        : '.img';
    final name = '${newId()}$safeExtension';
    await source.copy(billFile(name).path);
    return name;
  }

  Future<void> removeBill(String name) async {
    if (name.isEmpty) return;
    final file = billFile(name);
    if (await file.exists()) await file.delete();
  }

  Future<void> close() => _db.close();
}
).hasMatch(month)) {
      throw ArgumentError.value(month, 'month', 'Expected YYYY-MM');
    }
    final rows = await _db.rawQuery(
      'SELECT COALESCE(SUM(spending_delta_cents), 0) AS spending, '
      'COALESCE(SUM(income_delta_cents), 0) AS income '
      'FROM accounting_transactions' + (month == null ? '' : ' WHERE date LIKE ?'),
      month == null ? [] : ['$month-%']);
    return (
      spendingCents: (rows.first['spending'] as num).toInt(),
      incomeCents: (rows.first['income'] as num).toInt(),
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

  /// The least a credit card asks for each month, as the user confirmed it.
  static Future<void> addMinimumPayment(DatabaseExecutor db) async {
    final columns = await db.rawQuery('PRAGMA table_info(financial_accounts)');
    if (columns.any((c) => c['name'] == 'minimum_payment_cents')) return;
    await db.execute('ALTER TABLE financial_accounts ADD COLUMN minimum_payment_cents INTEGER');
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

  Future<void> _takeQueuedSms() async {
    try {
      await drainSmsQueue(_db, p.join(p.dirname(_db.path), 'sms_queue.db'));
    } catch (_) {
      // The scan may be writing now. The rows stay and are taken next time.
    }
  }

  /// Pending, masked messages captured by the Android weekly worker.
  Future<List<Map<String, Object?>>> pendingSmsMessages({int limit = 500}) async {
    await _takeQueuedSms();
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
    await _takeQueuedSms();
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
    'billNotice',
    'security',
    'unknown',
  ];

  String defaultSmsAction(String kind) {
    if (kind == 'security') return 'ignore';
    if (kind == 'purchase' || kind == 'billPayment' || kind == 'billNotice') return 'allow';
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
        return Backup(
          entries.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList(),
          dues.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList(),
          links.map((row) => Link.fromMap(Map<String, Object?>.from(row))).toList(),
          accounts.map((row) => Map<String, Object?>.from(row)).toList(),
          billItems.map((row) => BillItemRecord.fromMap(Map<String, Object?>.from(row))).toList(),
          {
            for (final table in _extraColumns.keys)
              table: [
                for (final row in await txn.query(table)) Map<String, Object?>.from(row)
              ],
          }..removeWhere((_, rows) => (rows as List).isEmpty),
        );
      });

  /// Tables a backup also carries, and the only columns taken from it.
  static const _extraColumns = {
    'sms_sources': ['sender_key', 'display_name', 'status', 'updated_at'],
    'sms_source_rules': ['sender_key', 'message_kind', 'action', 'updated_at'],
    'sms_templates': [
      'sender_key', 'fingerprint', 'message_kind', 'approved', 'sample_masked', 'updated_at',
    ],
    'sms_offers': ['id', 'sender_key', 'fingerprint', 'received_at', 'masked_body', 'dismissed'],
    'accounting_accounts': ['id', 'kind', 'name', 'provider', 'opening_balance_cents', 'balance_cents', 'active', 'updated_at'],
    'accounting_transactions': ['id', 'kind', 'amount_cents', 'date', 'source_account_id', 'destination_account_id', 'category', 'counterparty', 'note', 'related_transaction_id', 'spending_delta_cents', 'income_delta_cents', 'postings_json', 'updated_at'],
  };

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
      // Choices already on this phone win. A damaged row is left out.
      for (final table in _extraColumns.entries) {
        final rows = backup.extras[table.key];
        if (rows is! List) continue;
        for (final row in rows.whereType<Map>()) {
          final values = <String, Object?>{
            for (final column in table.value)
              if (row[column] is String || row[column] is int) column: row[column]
          };
          if (values.length != table.value.length) continue;
          await txn.insert(table.key, values, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
      return changed;
    });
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
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Selected bill photo no longer exists', sourcePath);
    }
    final extension = p.extension(sourcePath).toLowerCase();
    final safeExtension = RegExp(r'^\.[a-z0-9]{1,8}$').hasMatch(extension)
        ? extension
        : '.img';
    final name = '${newId()}$safeExtension';
    await source.copy(billFile(name).path);
    return name;
  }

  Future<void> removeBill(String name) async {
    if (name.isEmpty) return;
    final file = billFile(name);
    if (await file.exists()) await file.delete();
  }

  Future<void> close() => _db.close();
}
