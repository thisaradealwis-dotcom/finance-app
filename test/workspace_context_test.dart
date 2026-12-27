import 'package:finance_app/workspace/workspace_context.dart';
import 'package:finance_app/workspace/workspace_schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database db;

  setUpAll(() => sqfliteFfiInit());

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await WorkspaceSchema.ensure(db);
  });

  tearDown(() async => db.close());

  test('loads only the active personal workspace and owner membership', () async {
    final context = await WorkspaceContext.loadPersonal(db);
    expect(context.workspaceId, isNotEmpty);
    expect(context.memberId, WorkspaceSchema.ownerMemberId);
    expect(context.role, 'OWNER');
    expect(context.deviceId, isNotEmpty);
  });

  test('refuses Store context when local owner membership is revoked', () async {
    await db.update('workspace_members', {'status': 'revoked'},
      where: 'member_id = ?', whereArgs: [WorkspaceSchema.ownerMemberId]);
    await expectLater(
      WorkspaceContext.loadPersonal(db),
      throwsA(isA<StateError>()),
    );
  });

  test('refuses Store context when a non-personal workspace exists', () async {
    await db.execute('DROP TRIGGER IF EXISTS trg_workspaces_personal_only_insert');
    await db.insert('workspaces', {
      'workspace_id': 'family-test',
      'workspace_type': 'family',
      'name': 'Test family',
      'created_at': 1,
      'updated_at': 1,
      'key_version': 1,
      'status': 'active',
    });
    await expectLater(
      WorkspaceContext.loadPersonal(db),
      throwsA(isA<StateError>()),
    );
  });
  test('rejects malformed workspace IDs before they can become storage paths', () async {
    await db.update(
      'workspaces',
      {'workspace_id': '../outside'},
      where: "workspace_type = 'personal'",
    );
    await expectLater(
      WorkspaceContext.loadPersonal(db),
      throwsA(isA<StateError>()),
    );
  });


  test('refuses ambiguous local device identity', () async {
    final workspaceId = (await db.query(
      'workspaces', columns: ['workspace_id'],
      where: "workspace_type = 'personal' AND status = 'active'",
    )).single['workspace_id'] as String;
    await db.insert('workspace_devices', {
      'device_id': 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
      'workspace_id': workspaceId,
      'member_id': WorkspaceSchema.ownerMemberId,
      'platform': 'android',
      'public_encryption_key': '',
      'public_signing_key': '',
      'key_protection': 'not_assessed',
      'created_at': 2,
      'last_seen_at': 2,
      'revoked_at': null,
    });
    await expectLater(
      WorkspaceContext.loadPersonal(db),
      throwsA(isA<StateError>()),
    );
  });


  test('rejects malformed local device IDs', () async {
    await db.update('workspace_devices', {'device_id': 'not-a-uuid'},
      where: 'member_id = ?', whereArgs: [WorkspaceSchema.ownerMemberId]);
    await expectLater(
      WorkspaceContext.loadPersonal(db),
      throwsA(isA<StateError>()),
    );
  });

}
