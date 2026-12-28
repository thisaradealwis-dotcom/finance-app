import 'package:finance_app/workspaces/workspace_access.dart';
import 'package:flutter_test/flutter_test.dart';

WorkspaceMember owner() => WorkspaceMember(
  memberId: 'owner', principalDigest: 'p-owner',
  role: WorkspaceRole.owner, joinedAt: 1,
);
WorkspaceMember admin() => WorkspaceMember(
  memberId: 'admin', principalDigest: 'p-admin',
  role: WorkspaceRole.admin, joinedAt: 2, visibleAccountIds: {'a'},
);
WorkspaceMember member() => WorkspaceMember(
  memberId: 'member', principalDigest: 'p-member',
  role: WorkspaceRole.member, joinedAt: 3, visibleAccountIds: {'a'},
);
WorkspaceMember reader() => WorkspaceMember(
  memberId: 'reader', principalDigest: 'p-reader',
  role: WorkspaceRole.readOnly, joinedAt: 4, visibleAccountIds: {'b'},
);

FinanceWorkspace workspace({
  List<WorkspaceMember>? members,
  WorkspaceType type = WorkspaceType.shared,
}) => FinanceWorkspace(
  workspaceId: 'w1', name: 'Family', type: type, ownerMemberId: 'owner',
  members: members ?? [owner(), admin(), member(), reader()],
  accountIds: {'a', 'b'},
);

WorkspaceInvitation invitation({
  String workspaceId = 'w1',
  String recipient = 'p-new',
  WorkspaceRole role = WorkspaceRole.member,
  WorkspaceInvitationStatus status = WorkspaceInvitationStatus.pending,
}) => WorkspaceInvitation(
  invitationId: 'i1', workspaceId: workspaceId, invitedByMemberId: 'owner',
  recipientPrincipalDigest: recipient, role: role, createdAt: 100, expiresAt: 200,
  status: status,
  acceptedAt: status == WorkspaceInvitationStatus.accepted ? 150 : null,
);

void main() {
  const policy = WorkspaceAccessPolicy();

  test('workspace requires one active owner and unique members', () {
    expect(() => FinanceWorkspace(
      workspaceId: 'w', name: 'Broken', type: WorkspaceType.shared,
      ownerMemberId: 'owner', members: [member()], accountIds: {'a'},
    ), throwsArgumentError);
    expect(() => workspace(type: WorkspaceType.personal), throwsArgumentError);
  });

  test('member account visibility is an allow-list; owner sees all workspace accounts', () {
    final w = workspace();
    expect(policy.canViewAccount(w, 'owner', 'a'), isTrue);
    expect(policy.canViewAccount(w, 'owner', 'b'), isTrue);
    expect(policy.canViewAccount(w, 'member', 'a'), isTrue);
    expect(policy.canViewAccount(w, 'member', 'b'), isFalse);
    expect(policy.canViewAccount(w, 'reader', 'b'), isTrue);
    expect(policy.canViewAccount(w, 'reader', 'a'), isFalse);
    expect(policy.canViewAccount(w, 'owner', 'not-in-workspace'), isFalse);
  });

  test('member can create and change own records, not another member records', () {
    final w = workspace();
    expect(policy.canCreateRecord(w, 'member', 'a'), isTrue);
    expect(policy.canEditRecord(
      workspace: w, memberId: 'member', accountId: 'a',
      recordOwnerMemberId: 'member',
    ), isTrue);
    expect(policy.canEditRecord(
      workspace: w, memberId: 'member', accountId: 'a',
      recordOwnerMemberId: 'admin',
    ), isFalse);
    expect(policy.canDeleteRecord(
      workspace: w, memberId: 'member', accountId: 'a',
      recordOwnerMemberId: 'admin',
    ), isFalse);
  });

  test('admin can manage visible records but cannot cross account visibility', () {
    final w = workspace();
    expect(policy.canEditRecord(
      workspace: w, memberId: 'admin', accountId: 'a',
      recordOwnerMemberId: 'member',
    ), isTrue);
    expect(policy.canEditRecord(
      workspace: w, memberId: 'admin', accountId: 'b',
      recordOwnerMemberId: 'member',
    ), isFalse);
  });

  test('read-only and revoked members cannot write or access hidden accounts', () {
    final w = workspace(members: [
      owner(), reader(),
      WorkspaceMember(
        memberId: 'revoked', principalDigest: 'p-revoked',
        role: WorkspaceRole.member, joinedAt: 5, revokedAt: 10,
        visibleAccountIds: {'a'},
      ),
    ]);
    expect(policy.canCreateRecord(w, 'reader', 'b'), isFalse);
    expect(policy.canEditRecord(
      workspace: w, memberId: 'reader', accountId: 'b',
      recordOwnerMemberId: 'reader',
    ), isFalse);
    expect(policy.canViewAccount(w, 'revoked', 'a'), isFalse);
  });

  test('owner can invite admin/member/read-only; admin only member/read-only', () {
    final w = workspace();
    for (final role in [WorkspaceRole.admin, WorkspaceRole.member, WorkspaceRole.readOnly]) {
      expect(policy.canInvite(workspace: w, memberId: 'owner', invitedRole: role), isTrue);
    }
    expect(policy.canInvite(
      workspace: w, memberId: 'owner', invitedRole: WorkspaceRole.owner,
    ), isFalse);
    expect(policy.canInvite(
      workspace: w, memberId: 'admin', invitedRole: WorkspaceRole.member,
    ), isTrue);
    expect(policy.canInvite(
      workspace: w, memberId: 'admin', invitedRole: WorkspaceRole.admin,
    ), isFalse);
  });

  test('admin cannot change or revoke owner/admin; ownership cannot be assigned', () {
    final w = workspace();
    expect(policy.canChangeRole(
      workspace: w, actorMemberId: 'admin', targetMemberId: 'owner',
      newRole: WorkspaceRole.member,
    ), isFalse);
    expect(policy.canChangeRole(
      workspace: w, actorMemberId: 'admin', targetMemberId: 'admin',
      newRole: WorkspaceRole.member,
    ), isFalse);
    expect(policy.canRevokeMember(
      workspace: w, actorMemberId: 'admin', targetMemberId: 'owner',
    ), isFalse);
    expect(policy.canChangeRole(
      workspace: w, actorMemberId: 'owner', targetMemberId: 'member',
      newRole: WorkspaceRole.owner,
    ), isFalse);
  });

  test('invitation requires matching recipient, workspace and valid time window', () {
    final w = workspace();
    final invite = invitation();
    expect(policy.canAcceptInvitation(
      workspace: w, invitation: invite,
      recipientPrincipalDigest: 'p-new', now: 150,
    ), isTrue);
    expect(policy.canAcceptInvitation(
      workspace: w, invitation: invite,
      recipientPrincipalDigest: 'other', now: 150,
    ), isFalse);
    expect(policy.canAcceptInvitation(
      workspace: w, invitation: invite,
      recipientPrincipalDigest: 'p-new', now: 200,
    ), isFalse);
    expect(policy.canAcceptInvitation(
      workspace: w, invitation: invitation(workspaceId: 'w2'),
      recipientPrincipalDigest: 'p-new', now: 150,
    ), isFalse);
    expect(policy.canAcceptInvitation(
      workspace: w, invitation: invitation(status: WorkspaceInvitationStatus.revoked),
      recipientPrincipalDigest: 'p-new', now: 150,
    ), isFalse);
  });

  test('revoked members can rejoin only through a fresh invitation', () {
    final priorMembership = WorkspaceMember(
      memberId: 'old-member', principalDigest: 'p-new',
      role: WorkspaceRole.member, joinedAt: 90, revokedAt: 120,
      visibleAccountIds: {'a'},
    );
    final w = workspace(members: [owner(), priorMembership]);
    expect(policy.canAcceptInvitation(
      workspace: w, invitation: invitation(),
      recipientPrincipalDigest: 'p-new', now: 150,
    ), isTrue);
  });

  test('invitation cannot be accepted after inviter loses authority', () {
    final revokedInviter = WorkspaceMember(
      memberId: 'admin', principalDigest: 'p-admin',
      role: WorkspaceRole.admin, joinedAt: 2, revokedAt: 120,
      visibleAccountIds: {'a'},
    );
    final w = workspace(members: [owner(), revokedInviter]);
    final invite = WorkspaceInvitation(
      invitationId: 'admin-invite', workspaceId: 'w1',
      invitedByMemberId: 'admin', recipientPrincipalDigest: 'p-new',
      role: WorkspaceRole.member, createdAt: 100, expiresAt: 200,
    );
    expect(policy.canAcceptInvitation(
      workspace: w, invitation: invite,
      recipientPrincipalDigest: 'p-new', now: 150,
    ), isFalse);
  });

  test('admin cannot issue an admin invitation even if invite is presented', () {
    final invite = WorkspaceInvitation(
      invitationId: 'admin-invite', workspaceId: 'w1',
      invitedByMemberId: 'admin', recipientPrincipalDigest: 'p-new',
      role: WorkspaceRole.admin, createdAt: 100, expiresAt: 200,
    );
    expect(policy.canAcceptInvitation(
      workspace: workspace(), invitation: invite,
      recipientPrincipalDigest: 'p-new', now: 150,
    ), isFalse);
  });

  test('invitation cannot be replayed by an existing member or used in personal workspace', () {
    final existing = workspace(members: [
      owner(),
      WorkspaceMember(
        memberId: 'new-member', principalDigest: 'p-new',
        role: WorkspaceRole.member, joinedAt: 110, visibleAccountIds: {'a'},
      ),
    ]);
    expect(policy.canAcceptInvitation(
      workspace: existing, invitation: invitation(),
      recipientPrincipalDigest: 'p-new', now: 150,
    ), isFalse);

    final personal = workspace(type: WorkspaceType.personal, members: [owner()]);
    expect(policy.canAcceptInvitation(
      workspace: personal, invitation: invitation(),
      recipientPrincipalDigest: 'p-new', now: 150,
    ), isFalse);
  });

  test('workspace and invitation reject invalid ownership or timestamps', () {
    expect(() => WorkspaceInvitation(
      invitationId: 'i', workspaceId: 'w', invitedByMemberId: 'owner',
      recipientPrincipalDigest: 'p', role: WorkspaceRole.owner,
      createdAt: 1, expiresAt: 2,
    ), throwsArgumentError);
    expect(() => WorkspaceInvitation(
      invitationId: 'i', workspaceId: 'w', invitedByMemberId: 'owner',
      recipientPrincipalDigest: 'p', role: WorkspaceRole.member,
      createdAt: 2, expiresAt: 2,
    ), throwsArgumentError);
  });

  test('empty account allow-list grants non-owner no account access', () {
    final w = workspace(members: [
      owner(),
      WorkspaceMember(
        memberId: 'restricted', principalDigest: 'p-restricted',
        role: WorkspaceRole.member, joinedAt: 5,
      ),
    ]);
    expect(policy.canViewAccount(w, 'restricted', 'a'), isFalse);
    expect(policy.canCreateRecord(w, 'restricted', 'a'), isFalse);
  });

  test('revoked actors cannot invite, change roles or revoke members', () {
    final revokedOwner = WorkspaceMember(
      memberId: 'former-owner', principalDigest: 'p-former-owner',
      role: WorkspaceRole.owner, joinedAt: 1, revokedAt: 10,
    );
    // The active owner remains the only authority; a revoked member ID is inert.
    final w = workspace(members: [
      owner(),
      revokedOwner,
      admin(),
      member(),
    ]);
    expect(policy.canInvite(
      workspace: w, memberId: 'former-owner', invitedRole: WorkspaceRole.member,
    ), isFalse);
    expect(policy.canChangeRole(
      workspace: w, actorMemberId: 'former-owner', targetMemberId: 'member',
      newRole: WorkspaceRole.readOnly,
    ), isFalse);
    expect(policy.canRevokeMember(
      workspace: w, actorMemberId: 'former-owner', targetMemberId: 'member',
    ), isFalse);
  });

  test('members and readers cannot administer membership or workspace settings', () {
    final w = workspace();
    expect(policy.canInvite(
      workspace: w, memberId: 'member', invitedRole: WorkspaceRole.readOnly,
    ), isFalse);
    expect(policy.canInvite(
      workspace: w, memberId: 'reader', invitedRole: WorkspaceRole.member,
    ), isFalse);
    expect(policy.hasPermission(
      w, 'admin', WorkspacePermission.manageWorkspace,
    ), isFalse);
    expect(policy.hasPermission(
      w, 'member', WorkspacePermission.exportWorkspace,
    ), isFalse);
  });

  test('workspace rejects duplicate active principals and unknown account grants', () {
    expect(() => workspace(members: [
      owner(),
      WorkspaceMember(
        memberId: 'duplicate', principalDigest: 'p-admin',
        role: WorkspaceRole.member, joinedAt: 5, visibleAccountIds: {'a'},
      ),
      admin(),
    ]), throwsArgumentError);

    expect(() => workspace(members: [
      owner(),
      WorkspaceMember(
        memberId: 'unknown-account', principalDigest: 'p-unknown',
        role: WorkspaceRole.member, joinedAt: 5,
        visibleAccountIds: {'account-not-in-workspace'},
      ),
    ]), throwsArgumentError);
  });

  test('workspace collections are immutable snapshots', () {
    final accounts = <String>{'a', 'b'};
    final members = <WorkspaceMember>[owner()];
    final w = FinanceWorkspace(
      workspaceId: 'immutable', name: 'Immutable', type: WorkspaceType.shared,
      ownerMemberId: 'owner', members: members, accountIds: accounts,
    );
    accounts.add('c');
    members.clear();
    expect(w.accountIds, {'a', 'b'});
    expect(w.members, hasLength(1));
    expect(() => w.accountIds.add('c'), throwsUnsupportedError);
    expect(() => w.members.add(admin()), throwsUnsupportedError);
  });
}
