import 'package:finance_app/workspaces/workspace_schema_migration_poc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database database;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await database.execute('CREATE TABLE entries (id TEXT PRIMARY KEY, note TEXT)');
    await database.execute('CREATE TABLE dues (id TEXT PRIMARY KEY, title TEXT)');
    await database.execute('CREATE TABLE financial_accounts (id TEXT PRIMARY KEY, name TEXT)');
    await database.execute('CREATE TABLE links (id TEXT PRIMARY KEY, account TEXT)');
    await database.execute('CREATE TABLE bill_items (id TEXT PRIMARY KEY, entry_id TEXT)');
    await database.insert('entries', {'id': 'entry-1', 'note': 'legacy'});
    await database.insert('dues', {'id': 'due-1', 'title': 'legacy due'});
    await database.insert('financial_accounts', {'id': 'account-1', 'name': 'legacy account'});
    await database.insert('links', {'id': 'link-1', 'account': 'legacy account'});
    await database.insert('bill_items', {'id': 'item-1', 'entry_id': 'entry-1'});
  });

  tearDown(() async {
    await database.close();
  });

  test('backfills every legacy financial table into one personal workspace', () async {
    await WorkspaceSchemaMigrationPoc.migrateLegacyData(
      database: database,
      personalWorkspaceId: 'personal-test',
      ownerMemberId: 'owner-test',
      createdAt: 100,
    );

    for (final table in [
      'entries', 'dues', 'financial_accounts', 'links', 'bill_items',
    ]) {
      final rows = await database.query(table);
      expect(rows, hasLength(1), reason: table);
      expect(rows.single['workspace_id'], 'personal-test', reason: table);
      expect(rows.single['created_by_member_id'], 'owner-test', reason: table);
    }

    final workspaces = await database.query('workspaces');
    expect(workspaces, hasLength(1));
    expect(workspaces.single['type'], 'personal');

    final members = await database.query('workspace_members');
    expect(members, hasLength(1));
    expect(members.single['role'], 'owner');
    expect(members.single['principal_binding_status'], 'unbound');
    expect(members.single['principal_digest'], isNull);
  });

  test('migration is idempotent when retried with the same identifiers', () async {
    final args = {
      'database': database,
      'personalWorkspaceId': 'personal-test',
      'ownerMemberId': 'owner-test',
      'createdAt': 100,
    };
    await WorkspaceSchemaMigrationPoc.migrateLegacyData(
      database: args['database'] as Database,
      personalWorkspaceId: args['personalWorkspaceId'] as String,
      ownerMemberId: args['ownerMemberId'] as String,
      createdAt: args['createdAt'] as int,
    );
    await WorkspaceSchemaMigrationPoc.migrateLegacyData(
      database: args['database'] as Database,
      personalWorkspaceId: args['personalWorkspaceId'] as String,
      ownerMemberId: args['ownerMemberId'] as String,
      createdAt: args['createdAt'] as int,
    );

    expect(await database.query('workspaces'), hasLength(1));
    expect(await database.query('workspace_members'), hasLength(1));
    expect(await database.query('entries'), hasLength(1));
  });

  test('a different workspace ID cannot silently reassign migrated data', () async {
    await WorkspaceSchemaMigrationPoc.migrateLegacyData(
      database: database,
      personalWorkspaceId: 'personal-test',
      ownerMemberId: 'owner-test',
      createdAt: 100,
    );

    await expectLater(
      WorkspaceSchemaMigrationPoc.migrateLegacyData(
        database: database,
        personalWorkspaceId: 'another-workspace',
        ownerMemberId: 'another-owner',
        createdAt: 200,
      ),
      throwsStateError,
    );

    expect((await database.query('entries')).single['workspace_id'], 'personal-test');
    expect(await database.query('workspaces'), hasLength(1));
  });

  test('missing legacy table rolls back the entire migration', () async {
    await database.execute('DROP TABLE links');

    await expectLater(
      WorkspaceSchemaMigrationPoc.migrateLegacyData(
        database: database,
        personalWorkspaceId: 'personal-test',
        ownerMemberId: 'owner-test',
        createdAt: 100,
      ),
      throwsStateError,
    );

    final tables = await database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    expect(tables.map((row) => row['name']), isNot(contains('workspaces')));
    final columns = await database.rawQuery('PRAGMA table_info(entries)');
    expect(columns.map((row) => row['name']), isNot(contains('workspace_id')));
    expect((await database.query('entries')).single['note'], 'legacy');
  });

  test('bill items inherit workspace ownership from their parent entry', () async {
    await WorkspaceSchemaMigrationPoc.migrateLegacyData(
      database: database,
      personalWorkspaceId: 'personal-test',
      ownerMemberId: 'owner-test',
      createdAt: 100,
    );

    final item = (await database.query('bill_items')).single;
    final parent = (await database.query('entries')).single;
    expect(item['workspace_id'], parent['workspace_id']);
    expect(item['created_by_member_id'], parent['created_by_member_id']);
  });
  test('orphaned bill item rejects and rolls back the migration', () async {
    await database.insert('bill_items', {
      'id': 'orphan-item',
      'entry_id': 'missing-parent',
    });

    await expectLater(
      WorkspaceSchemaMigrationPoc.migrateLegacyData(
        database: database,
        personalWorkspaceId: 'personal-test',
        ownerMemberId: 'owner-test',
        createdAt: 100,
      ),
      throwsStateError,
    );

    final tables = await database.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    expect(tables.map((row) => row['name']), isNot(contains('workspaces')));
    final columns = await database.rawQuery('PRAGMA table_info(entries)');
    expect(columns.map((row) => row['name']), isNot(contains('workspace_id')));
  });

}
