/// Pure local domain rules for personal and shared finance workspaces.
///
/// This layer intentionally contains no database, network, UI or key material.
/// Persistence and encrypted synchronisation are separate, later integration
/// concerns. Identifiers here are opaque local IDs or identity digests only.
enum WorkspaceType { personal, shared }
enum WorkspaceRole { owner, admin, member, readOnly }
enum WorkspaceInvitationStatus { pending, accepted, revoked }

enum WorkspacePermission {
  viewWorkspace,
  viewFinancialRecords,
  createFinancialRecords,
  editOwnRecords,
  editAnyRecords,
  deleteOwnRecords,
  deleteAnyRecords,
  inviteMembers,
  exportWorkspace,
  manageWorkspace,
}

void _required(String value, String field) {
  if (value.trim().isEmpty) {
    throw ArgumentError.value(value, field, 'must not be empty');
  }
}

class WorkspaceMember {
  WorkspaceMember({
    required this.memberId,
    required this.principalDigest,
    required this.role,
    required this.joinedAt,
    Set<String> visibleAccountIds = const {},
    this.revokedAt,
  }) : visibleAccountIds = Set.unmodifiable(visibleAccountIds) {
    _required(memberId, 'memberId');
    _required(principalDigest, 'principalDigest');
    if (joinedAt < 0 || (revokedAt != null && revokedAt! < joinedAt)) {
      throw ArgumentError('Invalid membership timestamps');
    }
    if (this.visibleAccountIds.any((id) => id.trim().isEmpty)) {
      throw ArgumentError('Account visibility IDs must not be empty');
    }
  }

  final String memberId;
  /// Stable digest of the accepted account/device identity; never a raw token.
  final String principalDigest;
  final WorkspaceRole role;
  final int joinedAt;
  final Set<String> visibleAccountIds;
  final int? revokedAt;

  bool get isActive => revokedAt == null;
}

class FinanceWorkspace {
  FinanceWorkspace({
    required this.workspaceId,
    required this.name,
    required this.type,
    required this.ownerMemberId,
    required List<WorkspaceMember> members,
    required Set<String> accountIds,
  })  : members = List.unmodifiable(members),
        accountIds = Set.unmodifiable(accountIds) {
    _required(workspaceId, 'workspaceId');
    _required(name, 'name');
    _required(ownerMemberId, 'ownerMemberId');
    if (this.accountIds.any((id) => id.trim().isEmpty)) {
      throw ArgumentError('Workspace account IDs must not be empty');
    }
    final ids = this.members.map((m) => m.memberId).toSet();
    final activeMembers = this.members.where((m) => m.isActive).toList();
    final activePrincipals =
        activeMembers.map((m) => m.principalDigest).toSet();
    if (ids.length != this.members.length ||
        activePrincipals.length != activeMembers.length) {
      throw ArgumentError('Member IDs and active principal digests must be unique');
    }
    final owners = this.members
        .where((m) => m.role == WorkspaceRole.owner && m.isActive)
        .toList();
    if (owners.length != 1 || owners.single.memberId != ownerMemberId) {
      throw ArgumentError('Workspace must have exactly one active owner');
    }
    for (final member in this.members) {
      if (!this.accountIds.containsAll(member.visibleAccountIds)) {
        throw ArgumentError('Member visibility cannot include an unknown account');
      }
    }
    if (type == WorkspaceType.personal &&
        this.members.where((m) => m.isActive).length != 1) {
      throw ArgumentError('Personal workspaces must have only the owner active');
    }
  }

  final String workspaceId;
  final String name;
  final WorkspaceType type;
  final String ownerMemberId;
  final List<WorkspaceMember> members;
  final Set<String> accountIds;

  WorkspaceMember? member(String memberId) {
    for (final item in members) {
      if (item.memberId == memberId) return item;
    }
    return null;
  }

  WorkspaceMember? memberByPrincipalDigest(String digest) {
    for (final item in members) {
      if (item.principalDigest == digest && item.isActive) return item;
    }
    return null;
  }
}

class WorkspaceInvitation {
  WorkspaceInvitation({
    required this.invitationId,
    required this.workspaceId,
    required this.invitedByMemberId,
    required this.recipientPrincipalDigest,
    required this.role,
    required this.createdAt,
    required this.expiresAt,
    this.status = WorkspaceInvitationStatus.pending,
    this.acceptedAt,
  }) {
    _required(invitationId, 'invitationId');
    _required(workspaceId, 'workspaceId');
    _required(invitedByMemberId, 'invitedByMemberId');
    _required(recipientPrincipalDigest, 'recipientPrincipalDigest');
    if (role == WorkspaceRole.owner) {
      throw ArgumentError('Ownership cannot be granted through an invitation');
    }
    if (createdAt < 0 || expiresAt <= createdAt) {
      throw ArgumentError('Invitation expiry must be after creation');
    }
    if (status == WorkspaceInvitationStatus.accepted &&
        (acceptedAt == null ||
            acceptedAt! < createdAt ||
            acceptedAt! >= expiresAt)) {
      throw ArgumentError('Accepted invitation requires a valid acceptance time');
    }
    if (status != WorkspaceInvitationStatus.accepted && acceptedAt != null) {
      throw ArgumentError('Only accepted invitations may have acceptedAt');
    }
  }

  final String invitationId;
  final String workspaceId;
  final String invitedByMemberId;
  /// Digest of the intended recipient identity; no raw invite token is stored.
  final String recipientPrincipalDigest;
  final WorkspaceRole role;
  final int createdAt;
  final int expiresAt;
  final WorkspaceInvitationStatus status;
  final int? acceptedAt;

  bool canBeAccepted({
    required String workspaceId,
    required String recipientPrincipalDigest,
    required int now,
    required bool alreadyActiveMember,
  }) =>
      this.workspaceId == workspaceId &&
      this.recipientPrincipalDigest == recipientPrincipalDigest &&
      status == WorkspaceInvitationStatus.pending &&
      now >= createdAt &&
      now < expiresAt &&
      !alreadyActiveMember;
}

class WorkspaceAccessPolicy {
  const WorkspaceAccessPolicy();

  static const Map<WorkspaceRole, Set<WorkspacePermission>> _grants = {
    WorkspaceRole.owner: {
      WorkspacePermission.viewWorkspace,
      WorkspacePermission.viewFinancialRecords,
      WorkspacePermission.createFinancialRecords,
      WorkspacePermission.editOwnRecords,
      WorkspacePermission.editAnyRecords,
      WorkspacePermission.deleteOwnRecords,
      WorkspacePermission.deleteAnyRecords,
      WorkspacePermission.inviteMembers,
      WorkspacePermission.exportWorkspace,
      WorkspacePermission.manageWorkspace,
    },
    WorkspaceRole.admin: {
      WorkspacePermission.viewWorkspace,
      WorkspacePermission.viewFinancialRecords,
      WorkspacePermission.createFinancialRecords,
      WorkspacePermission.editOwnRecords,
      WorkspacePermission.editAnyRecords,
      WorkspacePermission.deleteOwnRecords,
      WorkspacePermission.deleteAnyRecords,
      WorkspacePermission.inviteMembers,
      WorkspacePermission.exportWorkspace,
    },
    WorkspaceRole.member: {
      WorkspacePermission.viewWorkspace,
      WorkspacePermission.viewFinancialRecords,
      WorkspacePermission.createFinancialRecords,
      WorkspacePermission.editOwnRecords,
      WorkspacePermission.deleteOwnRecords,
    },
    WorkspaceRole.readOnly: {
      WorkspacePermission.viewWorkspace,
      WorkspacePermission.viewFinancialRecords,
    },
  };

  WorkspaceMember? _active(FinanceWorkspace workspace, String memberId) {
    final member = workspace.member(memberId);
    return member != null && member.isActive ? member : null;
  }

  bool hasPermission(
    FinanceWorkspace workspace,
    String memberId,
    WorkspacePermission permission,
  ) {
    final member = _active(workspace, memberId);
    return member != null && _grants[member.role]!.contains(permission);
  }

  bool canViewAccount(
    FinanceWorkspace workspace,
    String memberId,
    String accountId,
  ) {
    final member = _active(workspace, memberId);
    if (member == null ||
        !workspace.accountIds.contains(accountId) ||
        !hasPermission(workspace, memberId, WorkspacePermission.viewFinancialRecords)) {
      return false;
    }
    // Owners administer the full workspace; all other roles use an allow-list.
    return member.role == WorkspaceRole.owner ||
        member.visibleAccountIds.contains(accountId);
  }

  bool canCreateRecord(
    FinanceWorkspace workspace,
    String memberId,
    String accountId,
  ) =>
      canViewAccount(workspace, memberId, accountId) &&
      hasPermission(workspace, memberId, WorkspacePermission.createFinancialRecords);

  bool canEditRecord({
    required FinanceWorkspace workspace,
    required String memberId,
    required String accountId,
    required String recordOwnerMemberId,
  }) {
    if (!canViewAccount(workspace, memberId, accountId)) return false;
    final actor = _active(workspace, memberId)!;
    if (actor.role == WorkspaceRole.owner || actor.role == WorkspaceRole.admin) {
      return true;
    }
    return actor.role == WorkspaceRole.member &&
        recordOwnerMemberId == memberId &&
        hasPermission(workspace, memberId, WorkspacePermission.editOwnRecords);
  }

  bool canDeleteRecord({
    required FinanceWorkspace workspace,
    required String memberId,
    required String accountId,
    required String recordOwnerMemberId,
  }) {
    if (!canViewAccount(workspace, memberId, accountId)) return false;
    final actor = _active(workspace, memberId)!;
    if (actor.role == WorkspaceRole.owner || actor.role == WorkspaceRole.admin) {
      return true;
    }
    return actor.role == WorkspaceRole.member &&
        recordOwnerMemberId == memberId &&
        hasPermission(workspace, memberId, WorkspacePermission.deleteOwnRecords);
  }

  bool canInvite({
    required FinanceWorkspace workspace,
    required String memberId,
    required WorkspaceRole invitedRole,
  }) {
    if (workspace.type != WorkspaceType.shared ||
        invitedRole == WorkspaceRole.owner ||
        !hasPermission(workspace, memberId, WorkspacePermission.inviteMembers)) {
      return false;
    }
    final actor = _active(workspace, memberId);
    if (actor == null) return false;
    if (actor.role == WorkspaceRole.owner) return true;
    return actor.role == WorkspaceRole.admin &&
        (invitedRole == WorkspaceRole.member ||
            invitedRole == WorkspaceRole.readOnly);
  }

  bool canChangeRole({
    required FinanceWorkspace workspace,
    required String actorMemberId,
    required String targetMemberId,
    required WorkspaceRole newRole,
  }) {
    if (newRole == WorkspaceRole.owner) return false;
    final actor = _active(workspace, actorMemberId);
    final target = _active(workspace, targetMemberId);
    if (actor == null || target == null || target.role == WorkspaceRole.owner) {
      return false;
    }
    if (actor.role == WorkspaceRole.owner) return true;
    return actor.role == WorkspaceRole.admin &&
        target.role != WorkspaceRole.admin &&
        newRole != WorkspaceRole.admin;
  }

  bool canRevokeMember({
    required FinanceWorkspace workspace,
    required String actorMemberId,
    required String targetMemberId,
  }) {
    final actor = _active(workspace, actorMemberId);
    final target = _active(workspace, targetMemberId);
    if (actor == null || target == null || target.role == WorkspaceRole.owner) {
      return false;
    }
    if (actor.role == WorkspaceRole.owner) return true;
    return actor.role == WorkspaceRole.admin && target.role != WorkspaceRole.admin;
  }

  bool canAcceptInvitation({
    required FinanceWorkspace workspace,
    required WorkspaceInvitation invitation,
    required String recipientPrincipalDigest,
    required int now,
  }) {
    if (workspace.type != WorkspaceType.shared) return false;
    // Do not honour an invite after its issuer has lost invitation authority.
    if (!canInvite(
      workspace: workspace,
      memberId: invitation.invitedByMemberId,
      invitedRole: invitation.role,
    )) {
      return false;
    }
    final existing = workspace.memberByPrincipalDigest(recipientPrincipalDigest);
    return invitation.canBeAccepted(
      workspaceId: workspace.workspaceId,
      recipientPrincipalDigest: recipientPrincipalDigest,
      now: now,
      alreadyActiveMember: existing?.isActive ?? false,
    );
  }
}
