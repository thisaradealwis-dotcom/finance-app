import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:finance_app/backup.dart';
import 'package:finance_app/due.dart';
import 'package:finance_app/entry.dart';
import 'package:finance_app/store.dart';
import 'package:finance_app/workspace/workspace_schema.dart';
import 'package:finance_app/workspace/workspace_context.dart';
import 'package:finance_app/workspace/device_identity_vault.dart';
import 'package:finance_app/security/encrypted_attachment_store.dart' as attachments;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database database;
  late Store store;
  late Directory billDirectory;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 8,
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
          await db.execute('''
            CREATE TABLE sms_sources (
              sender_key TEXT PRIMARY KEY,
              display_name TEXT NOT NULL,
              status TEXT NOT NULL CHECK (status IN ('pending', 'approved', 'paused', 'blocked')),
              updated_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE sms_source_rules (
              sender_key TEXT NOT NULL,
              message_kind TEXT NOT NULL,
              action TEXT NOT NULL CHECK (action IN ('allow', 'review', 'ignore')),
              updated_at INTEGER NOT NULL,
              PRIMARY KEY (sender_key, message_kind)
            )
          ''');
          await db.execute('''
            CREATE TABLE sms_templates (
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
            CREATE TABLE sms_audit (
              id TEXT PRIMARY KEY,
              sender_key TEXT NOT NULL,
              fingerprint TEXT NOT NULL,
              message_kind TEXT NOT NULL,
              decision TEXT NOT NULL,
              reason TEXT NOT NULL,
              occurred_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE sms_offers (
              id TEXT PRIMARY KEY,
              sender_key TEXT NOT NULL,
              fingerprint TEXT NOT NULL,
              received_at INTEGER NOT NULL,
              masked_body TEXT NOT NULL,
              dismissed INTEGER NOT NULL DEFAULT 0 CHECK (dismissed IN (0, 1))
            )
          ''');
          await db.execute('''
            CREATE TABLE sms_pending (
              id TEXT PRIMARY KEY,
              sender TEXT NOT NULL,
              body TEXT NOT NULL,
              received_at INTEGER NOT NULL,
              processed INTEGER NOT NULL DEFAULT 0 CHECK (processed IN (0, 1))
            )
          ''');
          await db.execute('''
            CREATE TABLE financial_accounts (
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
            CREATE TABLE account_payments (
              id TEXT PRIMARY KEY,
              account_id TEXT NOT NULL,
              amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
              payment_date TEXT NOT NULL,
              reference TEXT NOT NULL DEFAULT '',
              note TEXT NOT NULL DEFAULT '',
              updated_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE monthly_budgets (
              month TEXT NOT NULL,
              category TEXT NOT NULL,
              amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
              updated_at INTEGER NOT NULL,
              PRIMARY KEY (month, category)
            )
          ''');
          await db.execute('''
            CREATE TABLE recurring_bills (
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
        },
      ),
    );
    // Store recovery tests exercise the production workspace metadata and
    // personal-only database triggers, not a legacy schema without isolation.
    await WorkspaceSchema.ensure(database);
    billDirectory = await Directory.systemTemp.createTemp('finance-bills-');
    final workspace = await WorkspaceContext.loadPersonal(database);
    store = Store.testing(database, billDirectory, workspace: workspace,
      dataKey: List<int>.filled(32, 7));
  });

  tearDown(() async {
    await store.close();
    if (await billDirectory.exists()) {
      await billDirectory.delete(recursive: true);
    }
  });

  Entry entry({
    String id = 'entry-1',
    int amount = 10000,
    int updatedAt = 1,
    bool deleted = false,
  }) => Entry(
        id: id,
        isIncome: false,
        amountCents: amount,
        category: 'Food',
        date: '2026-12-26',
        note: 'Test',
        updatedAt: updatedAt,
        deleted: deleted,
      );

  test('credit card, loan and lease accounts save and archive safely', () async {
    final base = {
      'id': 'cc-1', 'account_type': 'creditCard', 'name': 'Visa', 'provider': 'Test Bank',
      'original_amount_cents': 200000, 'outstanding_cents': 250000,
      'credit_limit_cents': 500000, 'monthly_payment_cents': null,
      'interest_rate_bps': 3200, 'statement_day': 20, 'due_day': 10,
      'start_date': '2026-01-01', 'end_date': null, 'active': 1, 'updated_at': 100,
    };
    await store.saveFinancialAccount(base);
    expect((await store.financialAccounts(type: 'creditCard')).single['outstanding_cents'], 250000);
    await store.archiveFinancialAccount('cc-1');
    expect(await store.financialAccounts(), isEmpty);
    expect((await store.financialAccounts(includeInactive: true)).single['active'], 0);
    expect(() => store.saveFinancialAccount({...base, 'id': 'bad', 'credit_limit_cents': 100000}), throwsArgumentError);
  });

  test('account payments update balances once and reject overpayments', () async {
    final account = {
      'id': 'loan-1', 'account_type': 'loan', 'name': 'Personal loan',
      'provider': 'Test Finance', 'original_amount_cents': 500000,
      'outstanding_cents': 300000, 'credit_limit_cents': null,
      'monthly_payment_cents': 25000, 'interest_rate_bps': 1800,
      'statement_day': null, 'due_day': null, 'start_date': '2026-01-01',
      'end_date': null, 'active': 1, 'updated_at': 100,
    };
    await store.saveFinancialAccount(account);
    final payment = {
      'id': 'payment-1', 'account_id': 'loan-1', 'amount_cents': 50000,
      'payment_date': '2026-12-27', 'reference': 'TXN-01',
      'note': 'Monthly instalment', 'updated_at': 200,
    };
    expect(await store.recordAccountPayment(payment), isTrue);
    expect(await store.recordAccountPayment(payment), isFalse);
    expect((await store.financialAccounts()).single['outstanding_cents'], 250000);
    expect(await store.accountPayments('loan-1'), hasLength(1));
    await expectLater(store.recordAccountPayment({
      ...payment, 'id': 'payment-2', 'amount_cents': 300000,
    }), throwsArgumentError);
    expect((await store.financialAccounts()).single['outstanding_cents'], 250000);
  });

  test('recurring bills generate deterministic dues and clamp month-end dates', () async {
    await store.saveRecurringBill({
      'id': 'rent', 'title': 'House rent', 'amount_cents': 750000,
      'due_day': 31, 'minimum_cents': null, 'next_due_date': '2027-01-31',
      'active': 1, 'updated_at': 100,
    });
    expect(await store.generateRecurringDues(through: DateTime(2027, 3, 31)), 3);
    expect(await store.generateRecurringDues(through: DateTime(2027, 3, 31)), 0);
    final dues = await store.unpaidDues();
    expect(dues.map((d) => formatDate(d.date)).toList(),
      ['2027-01-31', '2027-02-28', '2027-03-31']);
    final template = (await store.recurringBills()).single;
    expect(template['next_due_date'], '2027-04-30');
    await store.archiveRecurringBill('rent');
    expect(await store.recurringBills(), isEmpty);
  });

  test('background SMS queue is persistent, deduplicated and dismissible', () async {
    await database.insert('sms_pending', {
      'id': 'pending-1',
      'sender': 'BANK',
      'body': 'Card purchase LKR 1,250 at SHOP',
      'received_at': 1000,
      'processed': 0,
    });
    await database.insert('sms_pending', {
      'id': 'pending-1',
      'sender': 'BANK',
      'body': 'Card purchase LKR 1,250 at SHOP',
      'received_at': 1000,
      'processed': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);

    expect((await store.pendingSmsMessages()).length, 1);
    await store.completePendingSms(['pending-1', 'pending-1']);
    expect(await store.pendingSmsMessages(), isEmpty);
  });

  test('bill attachments are encrypted at rest and decrypt on read', () async {
    final source = File('${billDirectory.path}/source.jpg');
    final clear = List<int>.generate(256, (i) => i % 251);
    await source.writeAsBytes(clear, flush: true);
    final name = await store.keepBill(source.path);
    final stored = await store.billFile(name).readAsBytes();
    expect(stored, isNot(equals(clear)));
    expect(await store.readBill(name), equals(clear));
    expect(await attachments.EncryptedAttachmentStore.isEncryptedFile(store.billFile(name)), isTrue);
  });

  test('transaction validation rejects oversized and malformed text', () async {
    await expectLater(
      store.save(entry(amount: 1000000000001)),
      throwsArgumentError,
    );
    await expectLater(
      store.save(Entry(
        id: 'entry-note-too-long',
        isIncome: false,
        amountCents: 100,
        category: 'Food',
        date: '2026-12-26',
        note: List<String>.filled(501, 'x').join(),
        updatedAt: 1,
      )),
      throwsArgumentError,
    );
    expect(await store.all(), isEmpty);
  });

  test('bill validation rejects oversized titles and amounts', () async {
    await expectLater(
      store.saveDue(Due(
        id: 'due-too-large',
        title: List<String>.filled(121, 'x').join(),
        amountCents: 100,
        date: DateTime(2026, 12, 27),
        updatedAt: 1,
      )),
      throwsArgumentError,
    );
    await expectLater(
      store.saveDue(Due(
        id: 'due-too-large-amount',
        title: 'Rent',
        amountCents: 1000000000001,
        date: DateTime(2026, 12, 27),
        updatedAt: 1,
      )),
      throwsArgumentError,
    );
    expect(await store.unpaidDues(), isEmpty);
  });

  test('batch import is atomic and safe to retry', () async {
    final records = [entry(), entry(id: 'entry-2', amount: 20000)];
    expect(await store.saveNewEntries(records), 2);
    expect(await store.saveNewEntries(records), 0);
    expect((await store.all()).length, 2);
  });

  test('batch import rejects duplicate IDs before writing any row', () async {
    expect(
      () => store.saveNewEntries([entry(), entry(amount: 30000)]),
      throwsArgumentError,
    );
    expect(await store.all(), isEmpty);
  });

  test('restore keeps newer local data and adds missing rows', () async {
    await store.save(entry(amount: 15000, updatedAt: 20));
    final backup = Backup([
      entry(amount: 9000, updatedAt: 10),
      entry(id: 'new-row', amount: 5000, updatedAt: 11),
    ], []);

    expect(await store.restore(backup), 1);
    final rows = await store.all();
    expect(rows.map((e) => e.id).toSet(), {'entry-1', 'new-row'});
    expect(rows.singleWhere((e) => e.id == 'entry-1').amountCents, 15000);
  });

  test('restore rolls back the entire batch on same-time conflict', () async {
    await store.save(entry(amount: 15000, updatedAt: 20));
    final backup = Backup([
      entry(amount: 20000, updatedAt: 20),
      entry(id: 'must-not-appear', updatedAt: 21),
    ], []);

    expect(() => store.restore(backup), throwsStateError);
    expect(await store.allIds(), {'entry-1'});
  });

  test('saving an edit advances its update timestamp', () async {
    await store.save(entry(updatedAt: 100));
    await store.save(entry(amount: 20000, updatedAt: 100));
    final saved = (await store.backup()).entries.single;
    expect(saved.amountCents, 20000);
    expect(saved.updatedAt, 101);
  });

  test('SMS bill refresh cannot undo a paid decision', () async {
    final original = Due(
      id: 'card-2027-01',
      title: 'Card bill',
      amountCents: 100000,
      date: DateTime(2027, 1, 10),
      paid: true,
      updatedAt: 10,
    );
    await store.saveDue(original);
    await store.refreshDueFromSms(Due(
      id: original.id,
      title: original.title,
      amountCents: 120000,
      date: original.date,
      minimumCents: 5000,
      updatedAt: 20,
    ));

    final saved = (await store.backup()).dues.single;
    expect(saved.paid, isTrue);
    expect(saved.amountCents, 100000);
  });

  test('SMS source approval is persistent and sender keys are normalised', () async {
    await store.discoverSmsSources(['  Sampath Bank  ']);
    expect(await store.smsSourceStatus('SAMPATH BANK'), 'pending');
    await store.setSmsSourceStatus('Sampath Bank', 'approved');
    expect(await store.smsSourceStatus('  sampath bank '), 'approved');
    expect((await store.smsSources()).single['display_name'], 'Sampath Bank');
  });

  test('message type rules default to review and persist independently', () async {
    await store.discoverSmsSources(['BANK']);
    expect(await store.smsSourceRule('BANK', 'purchase'), 'review');
    expect(await store.smsSourceRule('BANK', 'security'), 'ignore');
    await store.setSmsSourceRule('BANK', 'purchase', 'allow');
    await store.setSmsSourceRule('BANK', 'billPayment', 'ignore');
    expect(await store.smsSourceRule('BANK', 'purchase'), 'allow');
    expect(await store.smsSourceRule('BANK', 'billPayment'), 'ignore');
    expect(await store.smsSourceRule('BANK', 'incomingTransfer'), 'review');
  });

  test('security SMS cannot be authorised and promotions use separate handling', () async {
    expect(() => store.setSmsSourceRule('BANK', 'security', 'allow'), throwsArgumentError);
    expect(() => store.setSmsSourceRule('BANK', 'promotion', 'ignore'), throwsArgumentError);
  });

  test('removing an SMS source never deletes financial history', () async {
    await store.save(entry());
    await store.discoverSmsSources(['BANK']);
    await store.removeSmsSource('BANK');
    expect(await store.smsSources(), isEmpty);
    expect((await store.all()).single.id, 'entry-1');
  });


  test('approved SMS templates persist by sender and fingerprint', () async {
    await store.approveSmsTemplate(
      sender: 'BANK',
      fingerprint: 'fp-123',
      kind: 'purchase',
      maskedSample: 'Purchase [amount] at SHOP',
    );
    expect(await store.approvedSmsTemplateKind('bank', 'fp-123'), 'purchase');
    expect(await store.approvedSmsTemplateKind('bank', 'other'), isNull);
    expect(() => store.approveSmsTemplate(
      sender: 'BANK', fingerprint: 'bad', kind: 'security', maskedSample: 'OTP',
    ), throwsArgumentError);
  });

  test('SMS audit history stores decisions once without raw message content', () async {
    final fields = {
      'sender': 'BANK', 'fingerprint': 'fp-1', 'kind': 'unknown',
      'decision': 'review', 'reason': 'Sender not approved',
      'occurredAt': 123456,
    };
    await store.recordSmsDecision(
      sender: fields['sender'] as String, fingerprint: fields['fingerprint'] as String,
      kind: fields['kind'] as String, decision: fields['decision'] as String,
      reason: fields['reason'] as String, occurredAt: fields['occurredAt'] as int,
    );
    await store.recordSmsDecision(
      sender: fields['sender'] as String, fingerprint: fields['fingerprint'] as String,
      kind: fields['kind'] as String, decision: fields['decision'] as String,
      reason: fields['reason'] as String, occurredAt: fields['occurredAt'] as int,
    );
    final history = await store.smsAuditHistory();
    expect(history, hasLength(1));
    expect(history.single.containsKey('raw_body'), isFalse);
    expect(history.single['decision'], 'review');
  });

  test('offers persist independently and can be dismissed', () async {
    await store.saveSmsOffer(
      sender: 'SHOP', fingerprint: 'offer-fp', receivedAt: 1000,
      maskedBody: '20% off [link]',
    );
    await store.saveSmsOffer(
      sender: 'SHOP', fingerprint: 'offer-fp', receivedAt: 1000,
      maskedBody: '20% off [link]',
    );
    expect(await store.smsOffers(), hasLength(1));
    final offer = (await store.smsOffers()).single;
    await store.dismissSmsOffer(offer['id'] as String);
    expect(await store.smsOffers(), isEmpty);
    expect(await store.smsOffers(includeDismissed: true), hasLength(1));
    expect((await store.all()), isEmpty);
  });

  test('consistent backup includes account balances, payment history and recurring rules', () async {
    await store.saveFinancialAccount({
      'id': 'loan-backup', 'account_type': 'loan', 'name': 'Vehicle loan',
      'provider': 'Test Finance', 'original_amount_cents': 500000,
      'outstanding_cents': 300000, 'credit_limit_cents': null,
      'monthly_payment_cents': 25000, 'interest_rate_bps': 1800,
      'statement_day': null, 'due_day': null, 'start_date': '2026-01-01',
      'end_date': null, 'active': 1, 'updated_at': 100,
    });
    await store.recordAccountPayment({
      'id': 'loan-pay-1', 'account_id': 'loan-backup',
      'amount_cents': 25000, 'payment_date': '2026-12-27',
      'reference': '', 'note': '', 'updated_at': 200,
    });
    await store.saveRecurringBill({
      'id': 'internet', 'title': 'Internet', 'amount_cents': 500000,
      'due_day': 15, 'minimum_cents': null, 'next_due_date': '2027-01-15',
      'active': 1, 'updated_at': 300,
    });
    final snapshot = await store.backup();
    expect(snapshot.financialAccounts.single['outstanding_cents'], 275000);
    expect(snapshot.accountPayments, hasLength(1));
    expect(snapshot.recurringBills, hasLength(1));
    final restored = Backup.decode(snapshot.encode());
    expect(restored.financialAccounts.single['outstanding_cents'], 275000);
    expect(restored.accountPayments.single['id'], 'loan-pay-1');
    expect(restored.recurringBills.single['id'], 'internet');
  });


  test('encrypted recovery payload captures and replaces every local table', () async {
    await store.save(entry());
    await store.discoverSmsSources(['BANK']);
    await store.setSmsSourceStatus('BANK', 'approved');
    await store.setSmsSourceRule('BANK', 'purchase', 'allow');
    await store.saveSmsOffer(
      sender: 'SHOP',
      fingerprint: 'offer-1',
      receivedAt: 1234,
      maskedBody: 'Discount offer',
    );
    await database.insert('sms_pending', {
      'id': 'pending-backup',
      'sender': 'BANK',
      'body': 'Card purchase LKR 1,250',
      'received_at': 1234,
      'processed': 0,
    });

    final payload = await store.createRecoveryPayload();
    await store.delete('entry-1');
    await store.removeSmsSource('BANK');
    final offerId = (await store.smsOffers()).single['id'] as String;
    await store.dismissSmsOffer(offerId);
    await store.completePendingSms(['pending-backup']);

    final restoredCount = await store.restoreRecoveryPayload(payload);
    expect(restoredCount, greaterThan(0));
    expect((await store.all()).single.id, 'entry-1');
    expect(await store.smsSourceStatus('BANK'), 'approved');
    expect(await store.smsSourceRule('BANK', 'purchase'), 'allow');
    expect(await store.smsOffers(), hasLength(1));
    expect(await store.pendingSmsMessages(), hasLength(1));
  });


  test('recovery payload restores encrypted bill-photo attachments', () async {
    final source = File('${billDirectory.path}/recovery-source.jpg');
    final clearBytes = List<int>.generate(128, (index) => index % 251);
    await source.writeAsBytes(clearBytes, flush: true);
    final attachmentName = await store.keepBill(source.path);
    await store.save(Entry(
      id: 'entry-with-bill',
      isIncome: false,
      amountCents: 12345,
      category: 'Utilities',
      date: '2026-12-27',
      note: 'Synthetic test attachment',
      billFile: attachmentName,
      updatedAt: 100,
    ));

    final payload = await store.createRecoveryPayload();
    await store.delete('entry-with-bill');
    await store.removeBill(attachmentName);
    await store.restoreRecoveryPayload(payload);

    final restoredEntry = (await store.all()).single;
    expect(restoredEntry.billFile, isNot(attachmentName));
    expect(await store.readBill(restoredEntry.billFile), clearBytes);
  });


  test('invalid recovery rows leave existing database records unchanged', () async {
    await store.save(entry());
    final payload = await store.createRecoveryPayload();
    final decoded = jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
    final tables = decoded['tables'] as Map<String, dynamic>;
    final rows = tables['entries'] as List<dynamic>;
    (rows.first as Map<String, dynamic>)['category'] = null;
    final invalidPayload = Uint8List.fromList(utf8.encode(jsonEncode(decoded)));

    await expectLater(
      store.restoreRecoveryPayload(invalidPayload),
      throwsA(isA<Exception>()),
    );
    expect((await store.all()).single.id, 'entry-1');
    expect((await store.all()).single.category, 'Food');
  });

  test('backup snapshot includes deleted records for safe future sync', () async {
    await store.save(entry());
    await store.delete('entry-1');
    expect(await store.all(), isEmpty);
    expect(await store.allIds(), {'entry-1'});
    final backup = await store.backup();
    expect(backup.entries.single.deleted, isTrue);
  });

  test('transaction pages filter, search and exclude deleted records', () async {
    await store.save(entry(id: 'expense-1', amount: 12500));
    await store.save(Entry(
      id: 'income-1',
      isIncome: true,
      amountCents: 250000,
      category: 'Salary',
      date: '2026-12-27',
      note: 'Monthly pay',
      updatedAt: 2,
    ));
    await store.save(entry(id: 'deleted-1', deleted: true));

    final firstPage = await store.entriesPage(limit: 1);
    expect(firstPage, hasLength(1));
    expect(firstPage.single.id, 'income-1');

    final secondPage = await store.entriesPage(limit: 1, offset: 1);
    expect(secondPage, hasLength(1));
    expect(secondPage.single.id, 'expense-1');

    final income = await store.entriesPage(type: 'Income');
    expect(income.map((row) => row.id), ['income-1']);

    final searched = await store.entriesPage(query: 'Salary');
    expect(searched.map((row) => row.id), ['income-1']);

    expect(
      () => store.entriesPage(type: 'Unknown'),
      throwsArgumentError,
    );
    expect(
      () => store.entriesPage(offset: -1),
      throwsArgumentError,
    );
  });


  test('ledger reads and writes are restricted to the validated workspace', () async {
    final personalWorkspaceId = store.workspace.workspaceId;
    await database.execute('DROP TRIGGER IF EXISTS trg_entries_personal_insert');
    await database.insert('entries', {
      'id': 'foreign-entry',
      'is_income': 0,
      'amount_cents': 99900,
      'category': 'Private',
      'date': '2026-12-27',
      'note': 'Synthetic cross-workspace fixture',
      'tax_cents': 0,
      'bill_file': '',
      'updated_at': 500,
      'deleted': 0,
      'workspace_id': 'family-fixture',
      'record_id': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'device_id': 'fixture-device',
      'lamport_clock': 1,
      'is_deleted': 0,
      'created_by': 'fixture-member',
    });

    expect(await store.allIds(), isNot(contains('foreign-entry')));
    expect(await store.month('2026-12'), isEmpty);
    expect(await store.entriesPage(query: 'cross-workspace'), isEmpty);

    await store.save(entry(id: 'personal-entry'));
    final saved = await database.query('entries',
      columns: ['workspace_id'], where: 'id = ?', whereArgs: ['personal-entry']);
    expect(saved.single['workspace_id'], personalWorkspaceId);
  });


  test('Store enforces live account visibility and owner-only backup permissions', () async {
    const accountId = 'member-account';
    final workspaceId = store.workspace.workspaceId;
    await store.saveFinancialAccount({
      'id': accountId, 'account_type': 'loan', 'name': 'Test loan',
      'provider': 'Synthetic provider', 'original_amount_cents': 100000,
      'outstanding_cents': 80000, 'credit_limit_cents': null,
      'monthly_payment_cents': 5000, 'interest_rate_bps': 1200,
      'statement_day': null, 'due_day': null, 'start_date': '2026-01-01',
      'end_date': null, 'active': 1, 'updated_at': 1,
    });

    await database.update('workspace_members', {'role': 'MEMBER'},
      where: 'workspace_id = ? AND member_id = ?',
      whereArgs: [workspaceId, WorkspaceSchema.ownerMemberId]);

    expect(await store.financialAccounts(), isEmpty);
    await database.insert('workspace_account_visibility', {
      'workspace_id': workspaceId, 'account_id': accountId,
      'member_id': WorkspaceSchema.ownerMemberId, 'can_view': 1,
      'can_edit': 0, 'updated_at': 2,
    });
    expect((await store.financialAccounts()).map((row) => row['id']), [accountId]);
    expect(await store.accountPayments(accountId), isEmpty);

    await expectLater(
      store.saveFinancialAccount({
        'id': accountId, 'account_type': 'loan', 'name': 'Changed loan',
        'provider': 'Synthetic provider', 'original_amount_cents': 100000,
        'outstanding_cents': 80000, 'credit_limit_cents': null,
        'monthly_payment_cents': 5000, 'interest_rate_bps': 1200,
        'statement_day': null, 'due_day': null, 'start_date': '2026-01-01',
        'end_date': null, 'active': 1, 'updated_at': 3,
      }),
      throwsA(isA<StateError>()),
    );
    await expectLater(store.backup(), throwsA(isA<StateError>()));

    await database.update('workspace_account_visibility', {'can_edit': 1},
      where: 'workspace_id = ? AND account_id = ? AND member_id = ?',
      whereArgs: [workspaceId, accountId, WorkspaceSchema.ownerMemberId]);
    final inserted = await store.recordAccountPayment({
      'id': 'member-payment', 'account_id': accountId,
      'amount_cents': 1000, 'payment_date': '2026-12-27',
      'reference': '', 'note': '', 'updated_at': 4,
    });
    expect(inserted, isTrue);
    expect((await store.accountPayments(accountId)), hasLength(1));
  });


  test('updates preserve record identity and advance the workspace Lamport clock', () async {
    await store.save(entry(id: 'stable-record', updatedAt: 10));
    final before = await database.query('entries',
      columns: ['record_id', 'device_id', 'created_by', 'lamport_clock'],
      where: 'id = ?', whereArgs: ['stable-record']);
    await store.save(entry(id: 'stable-record', updatedAt: 20));
    final after = await database.query('entries',
      columns: ['record_id', 'device_id', 'created_by', 'lamport_clock'],
      where: 'id = ?', whereArgs: ['stable-record']);

    expect(after.single['record_id'], before.single['record_id']);
    expect(before.single['device_id'], store.workspace.deviceId);
    expect(after.single['device_id'], store.workspace.deviceId);
    expect(after.single['created_by'], before.single['created_by']);
    expect(after.single['lamport_clock'],
      (before.single['lamport_clock'] as int) + 1);

    await store.delete('stable-record');
    final tombstone = await database.query('entries',
      columns: ['record_id', 'lamport_clock', 'deleted', 'is_deleted'],
      where: 'id = ?', whereArgs: ['stable-record']);
    expect(tombstone.single['record_id'], after.single['record_id']);
    expect(tombstone.single['lamport_clock'],
      (after.single['lamport_clock'] as int) + 1);
    expect(tombstone.single['deleted'], 1);
    expect(tombstone.single['is_deleted'], 1);
  });


  test('all financial and SMS data families receive validated workspace metadata', () async {
    final workspaceId = store.workspace.workspaceId;
    final deviceId = store.workspace.deviceId;

    await store.save(entry(id: 'metadata-entry'));
    await store.saveDue(Due(
      id: 'metadata-due',
      title: 'Synthetic utility bill',
      amountCents: 12500,
      date: DateTime(2026, 12, 27),
      updatedAt: 100,
    ));
    await store.discoverSmsSources(['SYNTHETIC-BANK']);
    await store.setSmsSourceRule('SYNTHETIC-BANK', 'purchase', 'review');
    await store.approveSmsTemplate(
      sender: 'SYNTHETIC-BANK',
      fingerprint: 'synthetic-purchase-v1',
      kind: 'purchase',
      maskedSample: 'Card purchase at [merchant]',
    );
    await store.recordSmsDecision(
      sender: 'SYNTHETIC-BANK',
      fingerprint: 'synthetic-purchase-v1',
      kind: 'purchase',
      decision: 'review',
      reason: 'Synthetic integration fixture',
      occurredAt: 100,
    );
    await store.saveSmsOffer(
      sender: 'SYNTHETIC-BANK',
      fingerprint: 'synthetic-offer-v1',
      receivedAt: 101,
      maskedBody: 'Synthetic offer',
    );
    await database.insert('sms_pending', {
      'id': 'metadata-pending',
      'sender': 'SYNTHETIC-BANK',
      'body': 'Synthetic masked message',
      'received_at': 102,
      'processed': 0,
      'workspace_id': workspaceId,
      'record_id': 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
      'device_id': deviceId,
      'updated_at': 102,
      'lamport_clock': 0,
      'is_deleted': 0,
      'created_by': WorkspaceSchema.ownerMemberId,
    });

    await store.saveFinancialAccount({
      'id': 'metadata-loan',
      'account_type': 'loan',
      'name': 'Synthetic loan',
      'provider': 'Synthetic provider',
      'original_amount_cents': 100000,
      'outstanding_cents': 90000,
      'credit_limit_cents': null,
      'monthly_payment_cents': 5000,
      'interest_rate_bps': 1200,
      'statement_day': null,
      'due_day': null,
      'start_date': '2026-01-01',
      'end_date': null,
      'active': 1,
      'updated_at': 103,
    });
    await store.recordAccountPayment({
      'id': 'metadata-payment',
      'account_id': 'metadata-loan',
      'amount_cents': 1000,
      'payment_date': '2026-12-27',
      'reference': '',
      'note': 'Synthetic payment',
      'updated_at': 104,
    });
    await store.saveRecurringBill({
      'id': 'metadata-recurring',
      'title': 'Synthetic monthly bill',
      'amount_cents': 5000,
      'due_day': 15,
      'minimum_cents': null,
      'next_due_date': '2027-01-15',
      'active': 1,
      'updated_at': 105,
    });
    await store.saveMonthlyBudget(
      month: '2026-12',
      category: 'Synthetic category',
      amountCents: 20000,
    );

    for (final table in WorkspaceSchema.scopedTables) {
      final rows = await database.query(
        table,
        columns: ['workspace_id', 'device_id', 'created_by', 'record_id'],
      );
      expect(rows, isNotEmpty, reason: '$table should have a synthetic test record');
      for (final row in rows) {
        expect(row['workspace_id'], workspaceId, reason: '$table workspace scope');
        expect(row['device_id'], deviceId, reason: '$table device identity');
        expect(row['created_by'], WorkspaceSchema.ownerMemberId,
            reason: '$table creator identity');
        expect(row['record_id'], isA<String>(), reason: '$table record identity');
        expect((row['record_id'] as String).isNotEmpty, isTrue);
      }
    }
  });


  test('recovery export excludes foreign workspace rows and restore rejects them', () async {
    final personalWorkspaceId = store.workspace.workspaceId;
    final localDeviceId = store.workspace.deviceId;
    await store.save(entry(id: 'personal-recovery-row'));

    await database.execute('DROP TRIGGER IF EXISTS trg_entries_personal_insert');
    await database.insert('entries', {
      'id': 'foreign-recovery-row',
      'is_income': 0,
      'amount_cents': 99000,
      'category': 'Foreign fixture',
      'date': '2026-12-27',
      'note': 'Must never enter this device backup',
      'tax_cents': 0,
      'bill_file': '',
      'updated_at': 600,
      'deleted': 0,
      'workspace_id': 'family-fixture',
      'record_id': 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
      'device_id': 'foreign-device',
      'lamport_clock': 1,
      'is_deleted': 0,
      'created_by': 'foreign-member',
    });

    final payload = await store.createRecoveryPayload();
    final decoded = jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
    final tables = decoded['tables'] as Map<String, dynamic>;
    final exportedEntries = tables['entries'] as List<dynamic>;
    expect(exportedEntries.map((row) => (row as Map)['id']),
        contains('personal-recovery-row'));
    expect(exportedEntries.map((row) => (row as Map)['id']),
        isNot(contains('foreign-recovery-row')));
    expect(exportedEntries.every((row) =>
        (row as Map)['workspace_id'] == personalWorkspaceId), isTrue);

    final tamperedRows = List<dynamic>.from(exportedEntries);
    tamperedRows.add({
      'id': 'injected-foreign-row',
      'is_income': 0,
      'amount_cents': 99000,
      'category': 'Injected fixture',
      'date': '2026-12-27',
      'note': 'Rejected by workspace validation',
      'tax_cents': 0,
      'bill_file': '',
      'updated_at': 700,
      'deleted': 0,
      'workspace_id': 'family-fixture',
      'record_id': 'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
      'device_id': 'foreign-device',
      'lamport_clock': 2,
      'is_deleted': 0,
      'created_by': 'foreign-member',
    });
    tables['entries'] = tamperedRows;
    final invalidPayload = Uint8List.fromList(utf8.encode(jsonEncode(decoded)));

    await expectLater(
      store.restoreRecoveryPayload(invalidPayload),
      throwsA(isA<FormatException>()),
    );
    expect((await store.all()).map((row) => row.id),
        contains('personal-recovery-row'));
    expect((await store.all()).map((row) => row.id),
        isNot(contains('injected-foreign-row')));
    expect(store.workspace.workspaceId, personalWorkspaceId);
    expect(store.workspace.deviceId, localDeviceId);
  });


  test('registered device identity is immutable and bound to the active device row', () async {
    final deviceId = store.workspace.deviceId;
    final identity = DeviceIdentity(
      deviceId: deviceId,
      encryptionPublicKey: base64Encode(List<int>.generate(32, (i) => i + 1)),
      signingPublicKey: base64Encode(List<int>.generate(32, (i) => 255 - i)),
      createdAtEpochMs: 1000,
      keyVersion: 1,
      keyProtection: 'platform_secure_storage_unverified',
    );

    await store.registerDeviceIdentity(identity);
    await store.registerDeviceIdentity(identity);

    final rows = await database.query(
      'workspace_devices',
      columns: ['public_encryption_key', 'public_signing_key', 'key_protection'],
      where: 'device_id = ?',
      whereArgs: [deviceId],
    );
    expect(rows, hasLength(1));
    expect(rows.single['public_encryption_key'], identity.encryptionPublicKey);
    expect(rows.single['public_signing_key'], identity.signingPublicKey);
    expect(rows.single['key_protection'], identity.keyProtection);

    final substituted = DeviceIdentity(
      deviceId: deviceId,
      encryptionPublicKey: base64Encode(List<int>.filled(32, 7)),
      signingPublicKey: identity.signingPublicKey,
      createdAtEpochMs: 1000,
      keyVersion: 1,
      keyProtection: 'platform_secure_storage_unverified',
    );
    await expectLater(
      store.registerDeviceIdentity(substituted),
      throwsA(isA<StateError>()),
    );

    final wrongDevice = DeviceIdentity(
      deviceId: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
      encryptionPublicKey: identity.encryptionPublicKey,
      signingPublicKey: identity.signingPublicKey,
      createdAtEpochMs: 1000,
      keyVersion: 1,
      keyProtection: 'platform_secure_storage_unverified',
    );
    await expectLater(
      store.registerDeviceIdentity(wrongDevice),
      throwsA(isA<StateError>()),
    );
  });

}
