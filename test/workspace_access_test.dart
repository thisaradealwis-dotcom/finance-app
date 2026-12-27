import 'package:finance_app/workspace/workspace_access.dart';
import 'package:finance_app/workspace/workspace_schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database db;
  late WorkspaceAccessRepository access;
  late String workspaceId;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await WorkspaceSchema.ensure(db);
    workspaceId = (await db.query('workspaces')).single['workspace_id'] as String;
    await db.insert('workspace_members', {
      'membership_id':'member-admin','workspace_id':workspaceId,'member_id':'admin',
      'role':'ADMIN','status':'active','created_at':1,'updated_at':1,
    });
    await db.insert('workspace_members', {
      'membership_id':'member-user','workspace_id':workspaceId,'member_id':'member',
      'role':'MEMBER','status':'active','created_at':1,'updated_at':1,
    });
    await db.insert('workspace_members', {
      'membership_id':'member-viewer','workspace_id':workspaceId,'member_id':'viewer',
      'role':'READ_ONLY','status':'active','created_at':1,'updated_at':1,
    });
    access = WorkspaceAccessRepository(db);
  });
  tearDown(() => db.close());

  test('owner and admin can manage members; only owner changes roles', () async {
    expect((await access.authorize(workspaceId:workspaceId,memberId:'local-owner',
      action:WorkspaceAction.manageMembers)).allowed, isTrue);
    expect((await access.authorize(workspaceId:workspaceId,memberId:'admin',
      action:WorkspaceAction.manageMembers)).allowed, isTrue);
    expect((await access.authorize(workspaceId:workspaceId,memberId:'admin',
      action:WorkspaceAction.changeRoles)).allowed, isFalse);
    expect((await access.authorize(workspaceId:workspaceId,memberId:'member',
      action:WorkspaceAction.manageMembers)).allowed, isFalse);
  });

  test('member account access is denied by default and follows explicit ACL', () async {
    expect((await access.authorize(workspaceId:workspaceId,memberId:'member',
      action:WorkspaceAction.readRecord,accountId:'account-1')).allowed, isFalse);
    await access.setAccountVisibility(workspaceId:workspaceId,
      actorMemberId:'local-owner',targetMemberId:'member',
      accountId:'account-1',canView:true,canEdit:false);
    expect((await access.authorize(workspaceId:workspaceId,memberId:'member',
      action:WorkspaceAction.readRecord,accountId:'account-1')).allowed, isTrue);
    expect((await access.authorize(workspaceId:workspaceId,memberId:'member',
      action:WorkspaceAction.writeRecord,accountId:'account-1')).allowed, isFalse);
    await access.setAccountVisibility(workspaceId:workspaceId,
      actorMemberId:'local-owner',targetMemberId:'member',
      accountId:'account-1',canView:true,canEdit:true);
    expect((await access.authorize(workspaceId:workspaceId,memberId:'member',
      action:WorkspaceAction.writeRecord,accountId:'account-1')).allowed, isTrue);
  });

  test('read-only members cannot write and revoked members lose all access', () async {
    expect((await access.authorize(workspaceId:workspaceId,memberId:'viewer',
      action:WorkspaceAction.readRecord)).allowed, isTrue);
    expect((await access.authorize(workspaceId:workspaceId,memberId:'viewer',
      action:WorkspaceAction.writeRecord)).allowed, isFalse);
    await access.revokeMember(workspaceId:workspaceId,
      actorMemberId:'local-owner',targetMemberId:'member');
    expect((await access.authorize(workspaceId:workspaceId,memberId:'member',
      action:WorkspaceAction.readRecord)).allowed, isFalse);
  });

  test('admin cannot remove another admin or owner', () async {
    await db.insert('workspace_members', {
      'membership_id':'admin-2','workspace_id':workspaceId,'member_id':'admin-2',
      'role':'ADMIN','status':'active','created_at':1,'updated_at':1,
    });
    expect(() => access.revokeMember(workspaceId:workspaceId,
      actorMemberId:'admin',targetMemberId:'admin-2'), throwsStateError);
    expect(() => access.revokeMember(workspaceId:workspaceId,
      actorMemberId:'admin',targetMemberId:'local-owner'), throwsStateError);
  });

  test('edit visibility cannot be granted without view visibility', () async {
    expect(() => access.setAccountVisibility(workspaceId:workspaceId,
      actorMemberId:'local-owner',targetMemberId:'member',
      accountId:'account-1',canView:false,canEdit:true), throwsArgumentError);
  });

  test('non-owner cannot promote a member to owner', () async {
    expect(() => access.setMemberRole(workspaceId:workspaceId,
      actorMemberId:'admin',targetMemberId:'member',role:'OWNER'), throwsArgumentError);
    expect(() => access.setMemberRole(workspaceId:workspaceId,
      actorMemberId:'admin',targetMemberId:'member',role:'ADMIN'), throwsStateError);
  });
}
