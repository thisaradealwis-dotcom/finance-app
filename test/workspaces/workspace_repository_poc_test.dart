import 'package:finance_app/workspaces/workspace_repository_poc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await db.execute('''
      CREATE TABLE workspace_members (
        id TEXT PRIMARY KEY, workspace_id TEXT NOT NULL,
        principal_digest TEXT, principal_binding_status TEXT NOT NULL,
        role TEXT NOT NULL, revoked_at INTEGER
      )
    ''');
    await db.execute('''
      CREATE TABLE workspace_member_accounts (
        workspace_id TEXT NOT NULL, member_id TEXT NOT NULL,
        account_id TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE financial_accounts (
        id TEXT PRIMARY KEY, workspace_id TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE entries (
        id TEXT PRIMARY KEY, workspace_id TEXT NOT NULL,
        created_by_member_id TEXT NOT NULL, account_id TEXT,
        date TEXT NOT NULL, amount_cents INTEGER NOT NULL,
        note TEXT NOT NULL, deleted INTEGER NOT NULL
      )
    ''');

    await db.insert('workspace_members', {
      'id': 'owner-a', 'workspace_id': 'workspace-a',
      'principal_digest': 'principal-owner-a',
      'principal_binding_status': 'verified', 'role': 'owner',
    });
    await db.insert('workspace_members', {
      'id': 'member-a', 'workspace_id': 'workspace-a',
      'principal_digest': 'principal-member-a',
      'principal_binding_status': 'verified', 'role': 'member',
    });
    await db.insert('workspace_members', {
      'id': 'reader-a', 'workspace_id': 'workspace-a',
      'principal_digest': 'principal-reader-a',
      'principal_binding_status': 'verified', 'role': 'readOnly',
    });
    await db.insert('workspace_members', {
      'id': 'member-b', 'workspace_id': 'workspace-b',
      'principal_digest': 'principal-member-b',
      'principal_binding_status': 'verified', 'role': 'member',
    });
    await db.insert('workspace_member_accounts', {
      'workspace_id': 'workspace-a', 'member_id': 'member-a',
      'account_id': 'account-a1',
    });
    await db.insert('workspace_member_accounts', {
      'workspace_id': 'workspace-a', 'member_id': 'reader-a',
      'account_id': 'account-a1',
    });
    // Deliberately malformed cross-workspace grant; repository must reject it.
    await db.insert('workspace_member_accounts', {
      'workspace_id': 'workspace-a', 'member_id': 'member-a',
      'account_id': 'account-b1',
    });
    for (final account in ['account-a1', 'account-a2']) {
      await db.insert('financial_accounts', {
        'id': account, 'workspace_id': 'workspace-a',
      });
    }
    await db.insert('financial_accounts', {
      'id': 'account-b1', 'workspace_id': 'workspace-b',
    });
    await db.insert('entries', {
      'id': 'entry-own', 'workspace_id': 'workspace-a',
      'created_by_member_id': 'member-a', 'account_id': 'account-a1',
      'date': '2026-12-01', 'amount_cents': 1000, 'note': 'own',
      'deleted': 0,
    });
    await db.insert('entries', {
      'id': 'entry-other-account', 'workspace_id': 'workspace-a',
      'created_by_member_id': 'owner-a', 'account_id': 'account-a2',
      'date': '2026-12-02', 'amount_cents': 2000, 'note': 'hidden account',
      'deleted': 0,
    });
    await db.insert('entries', {
      'id': 'entry-other-workspace', 'workspace_id': 'workspace-b',
      'created_by_member_id': 'member-b', 'account_id': 'account-b1',
      'date': '2026-12-03', 'amount_cents': 3000, 'note': 'other workspace',
      'deleted': 0,
    });
    await db.insert('entries', {
      'id': 'entry-cross-account-reference', 'workspace_id': 'workspace-a',
      'created_by_member_id': 'owner-a', 'account_id': 'account-b1',
      'date': '2026-12-04', 'amount_cents': 3500, 'note': 'invalid cross-workspace account',
      'deleted': 0,
    });
  });

  tearDown(() async => db.close());

  WorkspaceRepositoryPoc repository(String memberId, String principal,
          {String workspace = 'workspace-a'}) =>
      WorkspaceRepositoryPoc(
        database: db,
        session: WorkspacePocSession(
          workspaceId: workspace,
          memberId: memberId,
          verifiedPrincipalDigest: principal,
        ),
      );

  test('member reads only explicitly permitted accounts in own workspace', () async {
    final rows = await repository('member-a', 'principal-member-a').listEntries();
    expect(rows.map((row) => row['id']), ['entry-own']);
    expect(await repository('member-a', 'principal-member-a')
        .entryById('entry-other-account'), isNull);
    expect(await repository('member-a', 'principal-member-a')
        .entryById('entry-other-workspace'), isNull);
  });

  test('cross-workspace account grants and references do not expose records', () async {
    final memberRows = await repository('member-a', 'principal-member-a').listEntries();
    expect(memberRows.map((row) => row['id']), isNot(contains('entry-cross-account-reference')));
    final ownerRows = await repository('owner-a', 'principal-owner-a').listEntries();
    expect(ownerRows.map((row) => row['id']), isNot(contains('entry-cross-account-reference')));
  });

  test('member can edit own record but cannot edit another member record', () async {
    final repo = repository('member-a', 'principal-member-a');
    expect(await repo.updateEntry(id: 'entry-own', amountCents: 1100, note: 'updated'), isTrue);
    expect(await repo.updateEntry(
      id: 'entry-other-account', amountCents: 2100, note: 'attempt',
    ), isFalse);
  });

  test('read-only member cannot create, edit or delete', () async {
    final repo = repository('reader-a', 'principal-reader-a');
    await expectLater(
      repo.createEntry(
        id: 'reader-created', accountId: 'account-a1',
        date: '2026-12-04', amountCents: 400, note: 'no',
      ),
      throwsStateError,
    );
    expect(await repo.updateEntry(id: 'entry-own', amountCents: 500, note: 'no'), isFalse);
    expect(await repo.deleteEntry('entry-own'), isFalse);
  });

  test('member cannot create a record in an account outside the allow-list', () async {
    final repo = repository('member-a', 'principal-member-a');
    await expectLater(
      repo.createEntry(
        id: 'hidden-created', accountId: 'account-a2',
        date: '2026-12-04', amountCents: 400, note: 'no',
      ),
      throwsStateError,
    );
    expect(await db.query('entries', where: 'id = ?', whereArgs: ['hidden-created']), isEmpty);
  });

  test('workspace and creator are derived from session, not caller input', () async {
    final repo = repository('member-a', 'principal-member-a');
    await repo.createEntry(
      id: 'session-bound', accountId: 'account-a1',
      date: '2026-12-04', amountCents: 600, note: 'session values',
    );
    final row = (await db.query('entries', where: 'id = ?', whereArgs: ['session-bound'])).single;
    expect(row['workspace_id'], 'workspace-a');
    expect(row['created_by_member_id'], 'member-a');
  });

  test('revoked or unbound membership fails closed', () async {
    await db.update('workspace_members', {'revoked_at': 10},
        where: 'id = ?', whereArgs: ['member-a']);
    await expectLater(
      repository('member-a', 'principal-member-a').listEntries(),
      throwsStateError,
    );
    await db.update('workspace_members', {
      'revoked_at': null, 'principal_binding_status': 'unbound',
      'principal_digest': null,
    }, where: 'id = ?', whereArgs: ['member-a']);
    await expectLater(
      repository('member-a', 'principal-member-a').listEntries(),
      throwsStateError,
    );
  });

  test('wrong principal cannot use another member ID', () async {
    await expectLater(
      repository('member-a', 'somebody-else').listEntries(),
      throwsStateError,
    );
  });

  test('owner sees all records in own workspace but never another workspace', () async {
    final rows = await repository('owner-a', 'principal-owner-a').listEntries();
    expect(rows.map((row) => row['id']),
        containsAll(['entry-own', 'entry-other-account']));
    expect(rows.map((row) => row['id']), isNot(contains('entry-other-workspace')));
  });

  test('membership role changes are re-read and take effect immediately', () async {
    final repo = repository('member-a', 'principal-member-a');
    expect(await repo.updateEntry(id: 'entry-own', amountCents: 1200, note: 'before'), isTrue);
    await db.update('workspace_members', {'role': 'readOnly'},
        where: 'id = ?', whereArgs: ['member-a']);
    expect(await repo.updateEntry(id: 'entry-own', amountCents: 1300, note: 'after'), isFalse);
  });
}
