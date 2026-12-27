import 'package:sqflite_sqlcipher/sqflite.dart'
    show DatabaseExecutor, ConflictAlgorithm;

enum WorkspaceAction {
  readRecord,
  writeRecord,
  manageMembers,
  changeRoles,
  manageWorkspace,
}

class WorkspaceAuthorization {
  const WorkspaceAuthorization._(this.allowed, this.reason);
  final bool allowed;
  final String reason;
  static const granted = WorkspaceAuthorization._(true, 'Allowed');
  static const denied = WorkspaceAuthorization._(false, 'Permission denied');
}

/// Central role and account-visibility policy. This does not automatically
/// scope arbitrary SQL or replace authorization at each repository boundary.
class WorkspaceAccessRepository {
  WorkspaceAccessRepository(this._db);
  final DatabaseExecutor _db;
  static const _roles = {'OWNER', 'ADMIN', 'MEMBER', 'READ_ONLY'};

  Future<WorkspaceAuthorization> authorize({
    required String workspaceId,
    required String memberId,
    required WorkspaceAction action,
    String? accountId,
  }) async {
    if (workspaceId.trim().isEmpty || memberId.trim().isEmpty) {
      return WorkspaceAuthorization.denied;
    }
    final rows = await _db.query('workspace_members',
      columns: ['role', 'status'],
      where: 'workspace_id = ? AND member_id = ?',
      whereArgs: [workspaceId, memberId], limit: 1);
    if (rows.isEmpty || rows.single['status'] != 'active') {
      return WorkspaceAuthorization.denied;
    }
    final role = rows.single['role'] as String;
    if (!_roles.contains(role)) return WorkspaceAuthorization.denied;

    switch (action) {
      case WorkspaceAction.manageWorkspace:
        return role == 'OWNER' ? WorkspaceAuthorization.granted : WorkspaceAuthorization.denied;
      case WorkspaceAction.manageMembers:
        return role == 'OWNER' || role == 'ADMIN' ? WorkspaceAuthorization.granted : WorkspaceAuthorization.denied;
      case WorkspaceAction.changeRoles:
        return role == 'OWNER' ? WorkspaceAuthorization.granted : WorkspaceAuthorization.denied;
      case WorkspaceAction.readRecord:
      case WorkspaceAction.writeRecord:
        if (role == 'OWNER' || role == 'ADMIN') return WorkspaceAuthorization.granted;
        if (action == WorkspaceAction.writeRecord && role == 'READ_ONLY') {
          return WorkspaceAuthorization.denied;
        }
        if (accountId == null) {
          return action == WorkspaceAction.readRecord || role == 'MEMBER'
              ? WorkspaceAuthorization.granted : WorkspaceAuthorization.denied;
        }
        final visibility = await _db.query('workspace_account_visibility',
          columns: ['can_view', 'can_edit'],
          where: 'workspace_id = ? AND account_id = ? AND member_id = ?',
          whereArgs: [workspaceId, accountId, memberId], limit: 1);
        if (visibility.isEmpty || visibility.single['can_view'] != 1) {
          return WorkspaceAuthorization.denied;
        }
        if (action == WorkspaceAction.writeRecord && visibility.single['can_edit'] != 1) {
          return WorkspaceAuthorization.denied;
        }
        return WorkspaceAuthorization.granted;
    }
  }

  Future<void> setAccountVisibility({
    required String workspaceId,
    required String actorMemberId,
    required String targetMemberId,
    required String accountId,
    required bool canView,
    required bool canEdit,
  }) async {
    if (accountId.trim().isEmpty || targetMemberId.trim().isEmpty) {
      throw ArgumentError('Account and member are required.');
    }
    if (canEdit && !canView) throw ArgumentError('Edit access requires view access.');
    final actor = await authorize(workspaceId: workspaceId,
      memberId: actorMemberId, action: WorkspaceAction.manageMembers);
    if (!actor.allowed) throw StateError('You cannot change account visibility.');
    final target = await _db.query('workspace_members', columns: ['status'],
      where: 'workspace_id = ? AND member_id = ?',
      whereArgs: [workspaceId, targetMemberId], limit: 1);
    if (target.isEmpty || target.single['status'] != 'active') {
      throw StateError('The target member is not active in this workspace.');
    }
    await _db.insert('workspace_account_visibility', {
      'workspace_id': workspaceId, 'account_id': accountId,
      'member_id': targetMemberId, 'can_view': canView ? 1 : 0,
      'can_edit': canEdit ? 1 : 0,
      'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Ownership transfer is intentionally a separate, unimplemented protocol.
  Future<void> setMemberRole({
    required String workspaceId,
    required String actorMemberId,
    required String targetMemberId,
    required String role,
  }) async {
    if (!_roles.contains(role) || role == 'OWNER') {
      throw ArgumentError('Use a separate ownership-transfer flow for OWNER.');
    }
    final actor = await authorize(workspaceId: workspaceId,
      memberId: actorMemberId, action: WorkspaceAction.changeRoles);
    if (!actor.allowed) throw StateError('Only the owner can change member roles.');
    final target = await _db.query('workspace_members',
      columns: ['role', 'status'],
      where: 'workspace_id = ? AND member_id = ?',
      whereArgs: [workspaceId, targetMemberId], limit: 1);
    if (target.isEmpty || target.single['status'] != 'active' ||
        target.single['role'] == 'OWNER') {
      throw StateError('The target member cannot be changed.');
    }
    await _db.update('workspace_members', {
      'role': role, 'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch,
    }, where: 'workspace_id = ? AND member_id = ?',
      whereArgs: [workspaceId, targetMemberId]);
  }

  /// Local membership status only. Production removal also needs Drive
  /// permission revocation and cryptographic workspace-key rotation.
  Future<void> revokeMember({
    required String workspaceId,
    required String actorMemberId,
    required String targetMemberId,
  }) async {
    final actor = await _db.query('workspace_members',
      columns: ['role', 'status'],
      where: 'workspace_id = ? AND member_id = ?',
      whereArgs: [workspaceId, actorMemberId], limit: 1);
    final target = await _db.query('workspace_members',
      columns: ['role', 'status'],
      where: 'workspace_id = ? AND member_id = ?',
      whereArgs: [workspaceId, targetMemberId], limit: 1);
    if (actor.isEmpty || actor.single['status'] != 'active' ||
        target.isEmpty || target.single['status'] != 'active') {
      throw StateError('Actor or target membership is not active.');
    }
    final actorRole = actor.single['role'];
    final targetRole = target.single['role'];
    final permitted = actorRole == 'OWNER' ||
        (actorRole == 'ADMIN' && targetRole != 'OWNER' && targetRole != 'ADMIN');
    if (!permitted || targetRole == 'OWNER' || actorMemberId == targetMemberId) {
      throw StateError('This member cannot be removed by the current actor.');
    }
    await _db.update('workspace_members', {
      'status': 'revoked', 'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch,
    }, where: 'workspace_id = ? AND member_id = ?',
      whereArgs: [workspaceId, targetMemberId]);
  }
}
