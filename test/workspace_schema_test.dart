import 'package:finance_app/workspace/workspace_schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database db;
  setUpAll(sqfliteFfiInit);
  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('''CREATE TABLE entries (
      id TEXT PRIMARY KEY, is_income INTEGER NOT NULL, amount_cents INTEGER NOT NULL,
      category TEXT NOT NULL, date TEXT NOT NULL, note TEXT NOT NULL,
      updated_at INTEGER NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)''');
    await db.insert('entries', {
      'id':'legacy-entry','is_income':0,'amount_cents':12500,'category':'Food',
      'date':'2026-12-27','note':'Synthetic fixture',
      'updated_at':1766800000000,'deleted':0,
    });
  });
  tearDown(() => db.close());

  test('preserves existing financial row in a private personal workspace', () async {
    await WorkspaceSchema.ensure(db);
    final spaces = await db.query('workspaces');
    expect(spaces, hasLength(1));
    expect(spaces.single['workspace_type'], 'personal');
    final row = (await db.query('entries')).single;
    expect(row['id'], 'legacy-entry');
    expect(row['category'], 'Food');
    expect(row['workspace_id'], spaces.single['workspace_id']);
    expect(row['device_id'], isNotEmpty);
    expect(row['created_by'], WorkspaceSchema.ownerMemberId);
    expect(row['lamport_clock'], 0);
    expect(row['is_deleted'], 0);
    expect(row['record_id'], matches(RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
  });

  test('creates UUID v4 metadata for future inserts', () async {
    await WorkspaceSchema.ensure(db);
    await db.insert('entries', {
      'id':'new-entry','is_income':1,'amount_cents':9000,'category':'Salary',
      'date':'2026-12-27','note':'','updated_at':1766800001000,'deleted':0,
    });
    final row = (await db.query('entries', where:'id=?', whereArgs:['new-entry'])).single;
    expect(row['record_id'], matches(RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(row['workspace_id'], isNotEmpty);
    expect(row['device_id'], isNotEmpty);
  });

  test('rejects inserting a record into a family workspace', () async {
    await WorkspaceSchema.ensure(db);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db.insert('workspaces', {
      'workspace_id': 'family-test',
      'workspace_type': 'family',
      'name': 'Synthetic family',
      'created_at': now,
      'updated_at': now,
      'key_version': 1,
      'status': 'active',
    });
    await expectLater(
      db.insert('entries', {
        'id': 'family-entry',
        'is_income': 0,
        'amount_cents': 5000,
        'category': 'Test',
        'date': '2026-12-27',
        'note': 'Synthetic cross-workspace attempt',
        'updated_at': now,
        'deleted': 0,
        'workspace_id': 'family-test',
      }),
      throwsA(anything),
    );
    expect(await db.query('entries', where: 'id=?', whereArgs: ['family-entry']), isEmpty);
  });

  test('rejects moving a personal record into another workspace', () async {
    await WorkspaceSchema.ensure(db);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db.insert('workspaces', {
      'workspace_id': 'family-test',
      'workspace_type': 'family',
      'name': 'Synthetic family',
      'created_at': now,
      'updated_at': now,
      'key_version': 1,
      'status': 'active',
    });
    await expectLater(
      db.update('entries', {'workspace_id': 'family-test'},
        where: 'id=?', whereArgs: ['legacy-entry']),
      throwsA(anything),
    );
    final row = (await db.query('entries', where: 'id=?', whereArgs: ['legacy-entry'])).single;
    final personal = (await db.query('workspaces',
      columns: ['workspace_id'], where: "workspace_type='personal' AND status='active'")).single;
    expect(row['workspace_id'], personal['workspace_id']);
  });

  test('migration is repeatable without duplicate workspace membership', () async {
    await WorkspaceSchema.ensure(db);
    await WorkspaceSchema.ensure(db);
    expect(await db.query('workspaces'), hasLength(1));
    expect(await db.query('workspace_members'), hasLength(1));
    expect(await db.query('workspace_devices'), hasLength(1));
  });
}
