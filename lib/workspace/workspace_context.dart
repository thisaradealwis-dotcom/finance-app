import 'package:sqflite_sqlcipher/sqflite.dart' show DatabaseExecutor;

/// Validated access to the one local personal workspace supported today.
/// Family workspaces remain disabled until every access path is isolated.
class WorkspaceContext {
  const WorkspaceContext._({
    required this.workspaceId,
    required this.memberId,
    required this.role,
    required this.deviceId,
  });

  final String workspaceId;
  final String memberId;
  final String role;
  final String deviceId;

  static Future<WorkspaceContext> loadPersonal(DatabaseExecutor db) async {
    final workspaces = await db.query(
      'workspaces',
      columns: ['workspace_id', 'workspace_type', 'status'],
      where: "workspace_type = 'personal' AND status = 'active'",
    );
    if (workspaces.length != 1) {
      throw StateError('Store access denied: exactly one active personal workspace is required.');
    }
    final workspaceId = workspaces.single['workspace_id'];
    final uuidV4 = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      caseSensitive: false,
    );
    if (workspaceId is! String || !uuidV4.hasMatch(workspaceId)) {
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

    final devices = await db.query(
      'workspace_devices',
      columns: ['device_id'],
      where: 'workspace_id = ? AND member_id = ? AND revoked_at IS NULL',
      whereArgs: [workspaceId, 'local-owner'],
    );
    if (devices.length != 1 ||
        devices.single['device_id'] is! String ||
        !uuidV4.hasMatch(devices.single['device_id'] as String)) {
      throw StateError('Store access denied: exactly one valid active local device identity is required.');
    }
    final deviceId = devices.single['device_id'] as String;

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
      deviceId: deviceId,
    );
  }
}
