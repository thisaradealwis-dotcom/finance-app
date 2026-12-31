import 'dart:io';

import 'package:finance_app/backup.dart';
import 'package:finance_app/bill_attachment_cipher.dart';
import 'package:finance_app/bill_item.dart';
import 'package:finance_app/due.dart';
import 'package:finance_app/entry.dart';
import 'package:finance_app/matching.dart';
import 'package:finance_app/store.dart';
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
              updated_at INTEGER NOT NULL,
              minimum_payment_cents INTEGER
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
          await Store.addLinks(db);
          await Store.addBillItems(db);
          await Store.addLiabilityPayments(db);
        },
      ),
    );
    billDirectory = await Directory.systemTemp.createTemp('finance-bills-');
    store = Store.testing(database, billDirectory);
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


  test('income stores net cash and separately records withheld tax', () async {
    final dividend = Entry(
      id: 'dividend-net-tax',
      isIncome: true,
      amountCents: 1000,
      category: 'Dividends',
      date: '2026-12-31',
      note: 'Synthetic dividend test',
      taxCents: 1500,
      updatedAt: 2,
    );
    await store.save(dividend);
    final saved = (await store.all()).singleWhere((e) => e.id == dividend.id);
    expect(saved.amountCents, 1000);
    expect(saved.taxCents, 1500);
    expect(saved.isIncome, isTrue);
  });

  test('card and loan repayments are enabled for conservative liability review', () async {
    expect(Store.smsMessageKinds, contains('cardRepayment'));
    expect(Store.smsMessageKinds, contains('loanRepayment'));
    expect(store.defaultSmsAction('cardRepayment'), 'allow');
    expect(store.defaultSmsAction('loanRepayment'), 'allow');
    await store.discoverSmsSources(['SAMPLE BANK']);
    await store.setSmsSourceRule('SAMPLE BANK', 'loanRepayment', 'allow');
    expect(await store.smsSourceRule('SAMPLE BANK', 'loanRepayment'), 'allow');
  });

  test('a card over its limit saves, with a minimum payment that is not negative', () async {
    final card = <String, Object?>{
      'id': 'cc-2', 'account_type': 'creditCard', 'name': 'Card', 'provider': '',
      'original_amount_cents': 100000, 'outstanding_cents': 120000,
      'credit_limit_cents': 100000, 'minimum_payment_cents': 5000,
      'statement_day': 20, 'due_day': 10, 'start_date': '2026-12-01',
      'active': 1, 'updated_at': 1,
    };
    await store.saveFinancialAccount(card);
    expect((await store.financialAccounts()).single['minimum_payment_cents'], 5000);
    expect(() => store.saveFinancialAccount({...card, 'minimum_payment_cents': -1}), throwsArgumentError);
  });

  test('adding the minimum payment column keeps accounts and can run twice', () async {
    final old = await databaseFactoryFfi.openDatabase(':memory:', options: OpenDatabaseOptions(singleInstance: false));
    await old.execute('CREATE TABLE financial_accounts (id TEXT PRIMARY KEY, name TEXT)');
    await old.insert('financial_accounts', {'id': 'a', 'name': 'Card'});
    await Store.addMinimumPayment(old);
    await Store.addMinimumPayment(old);
    final row = (await old.query('financial_accounts')).single;
    expect(row['name'], 'Card');
    expect(row.containsKey('minimum_payment_cents'), isTrue);
    await old.close();
  });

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

    await expectLater(store.restore(backup), throwsStateError);
    expect(await store.allIds(), {'entry-1'});
  });

  test('saving an edit advances its update timestamp', () async {
    await store.save(entry(updatedAt: 100));
    await store.save(entry(amount: 20000, updatedAt: 100));
    final saved = (await store.backup()).entries.single;
    expect(saved.amountCents, 20000);
    expect(saved.updatedAt, 101);
  });

  test('reading a bill again keeps what the user changed', () async {
    final original = Due(
      id: 'card-2027-01',
      title: 'Card bill',
      amountCents: 100000,
      date: DateTime(2027, 1, 10),
      paid: true,
      updatedAt: 10,
    );
    await store.saveDue(original);
    await store.addDueIfNew(Due(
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

  test('reading a bill again keeps an edit to an unpaid bill', () async {
    Due bill(int amount, int time) => Due(
          id: 'b', title: 'Card', amountCents: amount, date: DateTime(2027, 1, 10), updatedAt: time);
    await store.addDueIfNew(bill(100000, 1));
    await store.saveDue(bill(40000, 2));
    await store.addDueIfNew(bill(100000, 3));
    expect((await store.unpaidDues()).single.amountCents, 40000);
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
    expect(await store.smsSourceRule('BANK', 'purchase'), 'allow');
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

  test('backup snapshot includes deleted records for safe future sync', () async {
    await store.save(entry());
    await store.delete('entry-1');
    expect(await store.all(), isEmpty);
    expect(await store.allIds(), {'entry-1'});
    final backup = await store.backup();
    expect(backup.entries.single.deleted, isTrue);
  });

  test('SMS history is written together and not repeated', () async {
    const decision = SmsDecision(
      sender: 'TESTBANK',
      fingerprint: 'abc',
      kind: 'purchase',
      decision: 'review',
      reason: 'Made-up',
      occurredAt: 1000,
    );
    await store.recordSmsDecisions([decision, decision]);
    await store.recordSmsDecisions([decision]);
    expect(await store.smsAuditHistory(), hasLength(1));
  });

  test('answering a statement line saves the record and the answer', () async {
    final line = Link(
      id: 'stm-made-up',
      account: 'Test account',
      date: '2026-12-26',
      description: 'MADE UP SHOP',
      cents: 5000,
      moneyIn: false,
      status: 'ask',
      updatedAt: 100,
    );
    await store.saveLink(line.change('added', line.id), add: line.toEntry());
    expect((await store.all()).single.id, line.id);
    expect((await store.links()).single.status, 'added');

    // A record that cannot be saved must leave the answer unchanged.
    final bad = Link(
      id: 'stm-bad',
      account: 'Test account',
      date: '2026-12-26',
      description: 'MADE UP SHOP',
      cents: 0,
      moneyIn: false,
      status: 'ask',
      updatedAt: 100,
    );
    await expectLater(
        store.saveLink(bad.change('added', bad.id), add: bad.toEntry()),
        throwsA(isA<ArgumentError>()));
    expect(await store.links(), hasLength(1));
  });

  test('bill expense and verified item lines save atomically', () async {
    final parent = Entry(
      id: 'receipt-1',
      isIncome: false,
      amountCents: 30000,
      category: 'Shopping',
      date: '2026-12-26',
      note: 'Grocery receipt',
      billFile: 'receipt.jpg',
      updatedAt: 100,
    );
    final items = [
      BillItemRecord(
        id: 'receipt-1-a',
        entryId: parent.id,
        description: 'Rice',
        category: 'Food',
        quantity: 2,
        unitPriceCents: 10000,
        amountCents: 20000,
        updatedAt: 100,
      verified: true,
      ),
      BillItemRecord(
        id: 'receipt-1-b',
        entryId: parent.id,
        description: 'Milk',
        category: 'Food',
        quantity: 1,
        unitPriceCents: 10000,
        amountCents: 10000,
        updatedAt: 100,
      verified: true,
      ),
    ];

    await store.saveBillExpense(parent, items);
    expect((await store.all()).single.toMap(), parent.toMap());
    expect((await store.billItems(parent.id)).map((i) => i.description),
        ['Rice', 'Milk']);

    expect(
      () => store.saveBillExpense(parent, [items.first]),
      throwsArgumentError,
    );
    expect((await store.billItems(parent.id)).length, 2);

    final unverified = BillItemRecord(
      id: 'receipt-1-unverified',
      entryId: parent.id,
      description: 'Juice',
      category: 'Food',
      quantity: 1,
      amountCents: 10000,
      updatedAt: 100,
      verified: false,
    );
    await expectLater(
      store.saveBillExpense(parent, [items.first, unverified]),
      throwsA(isA<ArgumentError>()),
    );
    expect((await store.billItems(parent.id)).length, 2);
  });

  test('bill item lines prevent parent expense amount drifting', () async {
    final parent = Entry(
      id: 'receipt-2',
      isIncome: false,
      amountCents: 15000,
      category: 'Shopping',
      date: '2026-12-26',
      billFile: 'receipt-2.jpg',
      updatedAt: 100,
    );
    final item = BillItemRecord(
      id: 'receipt-2-a',
      entryId: parent.id,
      description: 'Soap',
      category: 'Shopping',
      quantity: 1,
      amountCents: 15000,
      updatedAt: 100,
      verified: true,
    );
    await store.saveBillExpense(parent, [item]);

    final changed = Entry(
      id: parent.id,
      isIncome: false,
      amountCents: 14000,
      category: parent.category,
      date: parent.date,
      billFile: parent.billFile,
      updatedAt: 101,
    );
    await expectLater(store.save(changed), throwsA(isA<ArgumentError>()));
  });

  test('bill items are included in backup and validated against parent totals', () {
    final parent = Entry(
      id: 'receipt-backup',
      isIncome: false,
      amountCents: 12500,
      category: 'Shopping',
      date: '2026-12-26',
      billFile: 'bill.jpg',
      updatedAt: 100,
    );
    final item = BillItemRecord(
      id: 'receipt-backup-1',
      entryId: parent.id,
      description: 'Tea',
      category: 'Food',
      quantity: 1,
      amountCents: 12500,
      updatedAt: 100,
      verified: true,
    );
    final backup = Backup([parent], [], const [], const [], [item]);
    final restored = Backup.decode(backup.encode());

    expect(restored.billItems.single.toMap(), item.toMap());
    final invalid = backup.encode().replaceFirst('"amount_cents":12500,"updated_at":100,"verified":1,"is_adjustment":0}', '"amount_cents":12400,"updated_at":100,"verified":1,"is_adjustment":0}');
    expect(() => Backup.decode(invalid), throwsFormatException);
  });

  test('bill item table migration is safe to run repeatedly', () async {
    await Store.addBillItems(database);
    await Store.addBillItems(database);
    final columns = await database.rawQuery('PRAGMA table_info(bill_items)');
    expect(columns.map((column) => column['name']),
        containsAll(['id', 'entry_id', 'description', 'category', 'quantity',
          'unit_price_cents', 'amount_cents', 'updated_at', 'verified', 'is_adjustment']));
  });


  test('store backup and restore preserve verified bill item rows', () async {
    final parent = Entry(
      id: 'receipt-restore',
      isIncome: false,
      amountCents: 5000,
      category: 'Shopping',
      date: '2026-12-26',
      billFile: 'restore.jpg',
      updatedAt: 500,
    );
    final item = BillItemRecord(
      id: 'receipt-restore-item',
      entryId: parent.id,
      description: 'Tea',
      category: 'Food',
      quantity: 1,
      amountCents: 5000,
      updatedAt: 500,
      verified: true,
    );
    await store.saveBillExpense(parent, [item]);
    final snapshot = await store.backup();

    await database.delete('bill_items');
    await store.restore(Backup.decode(snapshot.encode()));

    expect((await store.billItems(parent.id)).single.toMap(),
        containsPair('description', 'Tea'));
  });


  test('stores bill photographs encrypted and decrypts only through Store', () async {
    const databaseKey = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=';
    store = Store.testingWithEncryption(database, billDirectory, databaseKey);
    final sourceDirectory =
        await Directory.systemTemp.createTemp('finance-bill-source-');
    try {
      final plaintext = List<int>.generate(2048, (index) => index % 239);
      final source = File('${sourceDirectory.path}/source.jpg');
      await source.writeAsBytes(plaintext);

      final name = await store.keepBill(source.path);
      final stored = await File('${billDirectory.path}/$name').readAsBytes();

      expect(BillAttachmentCipher.isEncrypted(stored), isTrue);
      expect(stored, isNot(plaintext));
      expect(await store.readBillBytes(name), plaintext);
    } finally {
      await sourceDirectory.delete(recursive: true);
    }
  });

  test('persists discounts as negative adjustment rows', () async {
    final parent = Entry(
      id: 'receipt-discount',
      isIncome: false,
      amountCents: 17000,
      category: 'Shopping',
      date: '2026-12-26',
      billFile: 'discount.jpg',
      updatedAt: 700,
    );
    final items = [
      BillItemRecord(
        id: 'receipt-discount-tea',
        entryId: parent.id,
        description: 'Tea',
        category: 'Food',
        quantity: 1,
        amountCents: 18000,
        updatedAt: 700,
        verified: true,
      ),
      BillItemRecord(
        id: 'receipt-discount-promo',
        entryId: parent.id,
        description: 'Discount',
        category: 'Other',
        quantity: 1,
        amountCents: -1000,
        updatedAt: 700,
        verified: true,
        isAdjustment: true,
      ),
    ];

    await store.saveBillExpense(parent, items);
    final saved = await store.billItems(parent.id);
    expect(saved.map((item) => item.amountCents), [18000, -1000]);
    expect(saved.fold<int>(0, (sum, item) => sum + item.amountCents), 17000);
    final restored = Backup.decode((await store.backup()).encode());
    expect(restored.billItems.last.isAdjustment, isTrue);
    expect(restored.billItems.last.amountCents, -1000);
  });

  test('backup restores durable SMS learning metadata but excludes pending messages', () async {
    await store.discoverSmsSources(['BANK']);
    await store.setSmsSourceStatus('BANK', 'approved');
    await store.setSmsSourceRule('BANK', 'purchase', 'allow');
    await database.insert('sms_templates', {
      'sender_key': 'BANK',
      'fingerprint': 'fp-1',
      'message_kind': 'purchase',
      'approved': 1,
      'sample_masked': 'Card purchase [AMOUNT] at [MERCHANT]',
      'updated_at': 20,
    });
    await database.insert('sms_audit', {
      'id': 'audit-1',
      'sender_key': 'BANK',
      'fingerprint': 'fp-1',
      'message_kind': 'purchase',
      'decision': 'approved',
      'reason': 'user approved',
      'occurred_at': 21,
    });
    await database.insert('sms_offers', {
      'id': 'offer-1',
      'sender_key': 'BANK',
      'fingerprint': 'fp-offer',
      'received_at': 22,
      'masked_body': 'Sample bank offer',
      'dismissed': 1,
    });
    await database.insert('sms_pending', {
      'id': 'pending-secret',
      'sender': 'BANK',
      'body': 'Raw message must not be backed up',
      'received_at': 23,
      'processed': 0,
    });

    final backup = await store.backup();
    expect(backup.smsSources, hasLength(1));
    expect(backup.smsSourceRules, hasLength(1));
    expect(backup.smsTemplates, hasLength(1));
    expect(backup.smsAudit, hasLength(1));
    expect(backup.smsOffers, hasLength(1));

    await database.delete('sms_sources');
    await database.delete('sms_source_rules');
    await database.delete('sms_templates');
    await database.delete('sms_audit');
    await database.delete('sms_offers');
    await database.delete('sms_pending');

    final changed = await store.restore(backup);
    expect(changed, 5);
    expect(await store.smsSourceStatus('BANK'), 'approved');
    expect(await store.smsSourceRule('BANK', 'purchase'), 'allow');
    expect((await database.query('sms_templates')).single['fingerprint'], 'fp-1');
    expect((await database.query('sms_audit')).single['id'], 'audit-1');
    expect((await database.query('sms_offers')).single['dismissed'], 1);
    expect(await store.pendingSmsMessages(), isEmpty);
  });

  test('restoring an older SMS rule never overwrites a newer local choice', () async {
    await store.discoverSmsSources(['BANK']);
    await store.setSmsSourceStatus('BANK', 'approved');
    await store.setSmsSourceRule('BANK', 'purchase', 'ignore');
    final backup = Backup(
      const [],
      const [],
      const [],
      const [],
      const [],
      [
        {'sender_key': 'BANK', 'display_name': 'BANK', 'status': 'approved', 'updated_at': 10},
      ],
      [
        {'sender_key': 'BANK', 'message_kind': 'purchase', 'action': 'allow', 'updated_at': 5},
      ],
    );

    await store.restore(backup);
    expect(await store.smsSourceRule('BANK', 'purchase'), 'ignore');
  });


  test('restore rejects unexpected SMS payload fields before writing', () async {
    final backup = Backup(
      const [],
      const [],
      const [],
      const [],
      const [],
      [
        {'sender_key': 'BANK', 'display_name': 'BANK', 'status': 'approved',
         'updated_at': 10, 'raw_body': 'must never enter backup restore'},
      ],
    );
    expect(() => store.restore(backup), throwsArgumentError);
    expect(await store.smsSources(), isEmpty);
  });

  test('restoring an older backup never undismisses a local SMS offer', () async {
    const offer = {
      'id': 'offer-1',
      'sender_key': 'BANK',
      'fingerprint': 'fp-offer',
      'received_at': 10,
      'masked_body': 'Sample bank offer',
    };
    await database.insert('sms_offers', {...offer, 'dismissed': 1});
    final backup = Backup(
      const [],
      const [],
      const [],
      const [],
      const [],
      const [],
      const [],
      const [],
      const [],
      [{...offer, 'dismissed': 0}],
    );

    await store.restore(backup);
    expect((await database.query('sms_offers')).single['dismissed'], 1);
  });

  test('loan repayment learning rules and templates survive encrypted backup restore', () async {
    await store.discoverSmsSources(['LOANBANK']);
    await store.setSmsSourceStatus('LOANBANK', 'approved');
    await store.setSmsSourceRule('LOANBANK', 'loanRepayment', 'allow');
    await database.insert('sms_templates', {
      'sender_key': 'LOANBANK',
      'fingerprint': 'loan-fp-1',
      'message_kind': 'loanRepayment',
      'approved': 1,
      'sample_masked': 'Loan instalment [AMOUNT] received',
      'updated_at': 30,
    });

    final backup = await store.backup();
    expect(backup.smsSourceRules.single['message_kind'], 'loanRepayment');
    expect(backup.smsTemplates.single['message_kind'], 'loanRepayment');

    await database.delete('sms_source_rules');
    await database.delete('sms_templates');
    await store.restore(backup);

    expect(await store.smsSourceRule('LOANBANK', 'loanRepayment'), 'allow');
    expect((await database.query('sms_templates')).single['message_kind'], 'loanRepayment');
  });

  test('card repayment reduces liability once without double-counting an expense', () async {
    await store.saveFinancialAccount({
      'id': 'card-1',
      'account_type': 'creditCard',
      'name': 'Test card',
      'provider': 'Test bank',
      'original_amount_cents': 200000,
      'outstanding_cents': 100000,
      'credit_limit_cents': 300000,
      'monthly_payment_cents': 10000,
      'minimum_payment_cents': 5000,
      'interest_rate_bps': 2800,
      'statement_day': 5,
      'due_day': 20,
      'start_date': '2026-01-01',
      'end_date': null,
      'active': 1,
      'updated_at': 10,
    });

    await store.recordLiabilityPayment(
      id: 'sms-liability-card-1',
      accountId: 'card-1',
      sourceFingerprint: 'fp-card-1',
      paymentKind: 'cardRepayment',
      amountCents: 50000,
      principalCents: 50000,
      interestCents: 0,
      occurredOn: '2026-12-29',
    );

    expect((await store.financialAccounts()).single['outstanding_cents'], 50000);
    expect(await store.all(), isEmpty);
    expect(await store.liabilityPayments(), hasLength(1));
    await expectLater(
      store.recordLiabilityPayment(
        id: 'sms-liability-card-1',
        accountId: 'card-1',
        sourceFingerprint: 'fp-card-1',
        paymentKind: 'cardRepayment',
        amountCents: 50000,
        principalCents: 50000,
        interestCents: 0,
        occurredOn: '2026-12-29',
      ),
      throwsStateError,
    );
    expect((await store.financialAccounts()).single['outstanding_cents'], 50000);

    final backup = await store.backup();
    expect(backup.liabilityPayments, hasLength(1));
    final decoded = Backup.decode(backup.encode());
    expect(decoded.liabilityPayments.single['source_fingerprint'], 'fp-card-1');
    await database.delete('liability_payments');
    await store.restore(decoded);
    expect(await store.liabilityPayments(), hasLength(1));
  });

  test('loan repayment splits principal from interest and records only interest as expense', () async {
    await store.saveFinancialAccount({
      'id': 'loan-1',
      'account_type': 'loan',
      'name': 'Test loan',
      'provider': 'Test bank',
      'original_amount_cents': 500000,
      'outstanding_cents': 400000,
      'credit_limit_cents': null,
      'monthly_payment_cents': 15000,
      'minimum_payment_cents': null,
      'interest_rate_bps': 1800,
      'statement_day': null,
      'due_day': null,
      'start_date': '2026-01-01',
      'end_date': null,
      'active': 1,
      'updated_at': 10,
    });

    await store.recordLiabilityPayment(
      id: 'sms-liability-loan-1',
      accountId: 'loan-1',
      sourceFingerprint: 'fp-loan-1',
      paymentKind: 'loanRepayment',
      amountCents: 12000,
      principalCents: 10000,
      interestCents: 2000,
      occurredOn: '2026-12-29',
    );

    expect((await store.financialAccounts()).single['outstanding_cents'], 390000);
    final expenses = await store.all();
    expect(expenses, hasLength(1));
    expect(expenses.single.amountCents, 2000);
    expect(expenses.single.category, 'Bank charges and interest');
    expect(expenses.single.note, 'Loan interest: Test loan');
    final backup = Backup.decode((await store.backup()).encode());
    expect(backup.liabilityPayments.single['interest_cents'], 2000);

    await expectLater(
      store.delete('liability-interest-sms-liability-loan-1'),
      throwsStateError,
    );
    await expectLater(
      store.save(Entry(
        id: 'liability-interest-sms-liability-loan-1',
        isIncome: false,
        amountCents: 2100,
        category: 'Bank charges and interest',
        date: '2026-12-29',
        note: 'Changed amount',
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      )),
      throwsStateError,
    );
  });

}
