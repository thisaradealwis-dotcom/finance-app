import 'package:sqflite_sqlcipher/sqflite.dart' show DatabaseExecutor;

/// A validated view of the workspace a Store instance is allowed to access.
///
/// Family workspaces remain disabled until every repository, worker, export
/// and attachment operation is workspace-scoped. This context deliberately
/// admits only the active local personal workspace.
class WorkspaceContext {
  const WorkspaceContext._({
    required this.workspaceId,
    required this.memberId,
    required this.role,
  });

  final String workspaceId;
  final String memberId;
  final String role;

  static Future<WorkspaceContext> loadPersonal(DatabaseExecutor db) async {
    final workspaces = await db.query(
      'workspaces',
      columns: ['workspace_id', 'workspace_type', 'status'],
      where: "workspace_type = 'personal' AND status = 'active'",
    );
    if (workspaces.length != 1) {
      throw StateError('Store access denied: exactly one active personal workspace is required.');
    }
    final workspace = workspaces.single;
    final workspaceId = workspace['workspace_id'];
    if (workspaceId is! String ||\n        !RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}
      throw StateError('Store access denied: invalid personal workspace identity.');
    }

    final otherWorkspaces = await db.rawQuery(
      "SELECT COUNT(*) AS count FROM workspaces WHERE workspace_type != 'personal' OR status != 'active'",
    );
    if ((otherWorkspaces.single['count'] as int) != 0) {
      throw StateError('Store access denied: non-personal workspaces are not supported yet.');
    }

    final memberships = await db.query(
      'workspace_members',
      columns: ['member_id', 'role', 'status'],
      where: 'workspace_id = ? AND member_id = ?',
      whereArgs: [workspaceId, 'local-owner'],
      limit: 1,
    );
    if (memberships.length != 1 ||
        memberships.single['role'] != 'OWNER' ||
        memberships.single['status'] != 'active') {
      throw StateError('Store access denied: active local owner membership is required.');
    }

    final tableRows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
    );
    final existingTables = tableRows.map((row) => row['name'] as String).toSet();
    for (final table in const [
      'entries', 'dues', 'sms_sources', 'sms_source_rules', 'sms_templates',
      'sms_audit', 'sms_offers', 'sms_pending', 'financial_accounts',
      'account_payments', 'recurring_bills', 'monthly_budgets',
    ]) {
      if (!existingTables.contains(table)) continue;
      final rows = await db.rawQuery(
        'SELECT COUNT(*) AS count FROM "$table" WHERE workspace_id IS NULL OR workspace_id != ?',
        [workspaceId],
      );
      if ((rows.single['count'] as int) != 0) {
        throw StateError('Store access denied: $table contains records outside the active personal workspace.');
      }
    }

    return WorkspaceContext._(
      workspaceId: workspaceId,
      memberId: 'local-owner',
      role: 'OWNER',
    );
  }
}
, caseSensitive: false).hasMatch(workspaceId)) {
      throw StateError('Store access denied: invalid personal workspace identity.');
    }

    final otherWorkspaces = await db.rawQuery(
      "SELECT COUNT(*) AS count FROM workspaces WHERE workspace_type != 'personal' OR status != 'active'",
    );
    if ((otherWorkspaces.single['count'] as int) != 0) {
      throw StateError('Store access denied: non-personal workspaces are not supported yet.');
    }

    final memberships = await db.query(
      'workspace_members',
      columns: ['member_id', 'role', 'status'],
      where: 'workspace_id = ? AND member_id = ?',
      whereArgs: [workspaceId, 'local-owner'],
      limit: 1,
    );
    if (memberships.length != 1 ||
        memberships.single['role'] != 'OWNER' ||
        memberships.single['status'] != 'active') {
      throw StateError('Store access denied: active local owner membership is required.');
    }

    final tableRows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
    );
    final existingTables = tableRows.map((row) => row['name'] as String).toSet();
    for (final table in const [
      'entries', 'dues', 'sms_sources', 'sms_source_rules', 'sms_templates',
      'sms_audit', 'sms_offers', 'sms_pending', 'financial_accounts',
      'account_payments', 'recurring_bills', 'monthly_budgets',
    ]) {
      if (!existingTables.contains(table)) continue;
      final rows = await db.rawQuery(
        'SELECT COUNT(*) AS count FROM "$table" WHERE workspace_id IS NULL OR workspace_id != ?',
        [workspaceId],
      );
      if ((rows.single['count'] as int) != 0) {
        throw StateError('Store access denied: $table contains records outside the active personal workspace.');
      }
    }

    return WorkspaceContext._(
      workspaceId: workspaceId,
      memberId: 'local-owner',
      role: 'OWNER',
    );
  }
}
