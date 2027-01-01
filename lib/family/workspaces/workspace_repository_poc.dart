import 'package:sqflite_sqlcipher/sqflite.dart';

/// Experimental repository boundary for synthetic databases only.
///
/// The principal digest must come from a verified authentication/session
/// resolver. This POC does not implement that resolver and must not be wired
/// into Store.open() or production screens. Membership is re-read from the
/// database for every operation, including inside write transactions.
class WorkspacePocSession {
  const WorkspacePocSession({
    required this.workspaceId,
    required this.memberId,
    required this.verifiedPrincipalDigest,
  });

  final String workspaceId;
  final String memberId;

  /// A verified principal identifier supplied by the future auth boundary.
  /// Never populate this from a widget, route argument or user-editable field.
  final String verifiedPrincipalDigest;
}

class WorkspaceRepositoryPoc {
  WorkspaceRepositoryPoc({
    required Database database,
    required WorkspacePocSession session,
  })  : _database = database,
        _session = session;

  final Database _database;
  final WorkspacePocSession _session;

  Future<Map<String, Object?>> _membership(DatabaseExecutor executor) async {
    final rows = await executor.query(
      'workspace_members',
      where: 'id = ? AND workspace_id = ? AND principal_digest = ? '
          'AND principal_binding_status = ? AND revoked_at IS NULL',
      whereArgs: [
        _session.memberId,
        _session.workspaceId,
        _session.verifiedPrincipalDigest,
        'verified',
      ],
      limit: 1,
    );
    if (rows.length != 1) {
      throw StateError('Workspace access is unavailable');
    }
    return rows.single;
  }

  Future<bool> _canSeeAccount(
    DatabaseExecutor executor,
    Map<String, Object?> member,
    String? accountId,
  ) async {
    if (accountId == null || accountId.isEmpty) {
      return member['role'] == 'owner';
    }
    // A grant is not sufficient by itself: the account must also belong to
    // this workspace. This prevents malformed cross-workspace grants/rows.
    final accounts = await executor.query(
      'financial_accounts',
      columns: ['id'],
      where: 'id = ? AND workspace_id = ?',
      whereArgs: [accountId, _session.workspaceId],
      limit: 1,
    );
    if (accounts.isEmpty) return false;
    if (member['role'] == 'owner') return true;
    final rows = await executor.query(
      'workspace_member_accounts',
      columns: ['account_id'],
      where: 'workspace_id = ? AND member_id = ? AND account_id = ?',
      whereArgs: [_session.workspaceId, _session.memberId, accountId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<List<Map<String, Object?>>> listEntries() async {
    // Keep membership, grants and data reads in one transaction so a
    // concurrent revocation cannot split the authorisation check from the read.
    return _database.transaction((txn) async {
      final member = await _membership(txn);
      if (member['role'] == 'owner') {
        return txn.query(
          'entries',
          where: 'workspace_id = ? AND deleted = 0 AND '
              '(account_id IS NULL OR EXISTS ('
              'SELECT 1 FROM financial_accounts fa '
              'WHERE fa.id = entries.account_id AND fa.workspace_id = entries.workspace_id))',
          whereArgs: [_session.workspaceId],
          orderBy: 'date DESC, id',
        );
      }

      final grants = await txn.query(
        'workspace_member_accounts',
        columns: ['account_id'],
        where: 'workspace_id = ? AND member_id = ?',
        whereArgs: [_session.workspaceId, _session.memberId],
      );
      final accountIds = grants.map((row) => row['account_id'] as String).toList();
      if (accountIds.isEmpty) return [];

      final placeholders = List.filled(accountIds.length, '?').join(', ');
      return txn.rawQuery(
        'SELECT * FROM entries WHERE workspace_id = ? AND deleted = 0 '
        'AND account_id IN ($placeholders) AND EXISTS ('
        'SELECT 1 FROM financial_accounts fa '
        'WHERE fa.id = entries.account_id AND fa.workspace_id = entries.workspace_id) '
        'ORDER BY date DESC, id',
        [_session.workspaceId, ...accountIds],
      );
    });
  }

  Future<Map<String, Object?>?> entryById(String id) async {
    if (id.trim().isEmpty) return null;
    return _database.transaction((txn) async {
      final member = await _membership(txn);
      final rows = await txn.query(
        'entries',
        where: 'id = ? AND workspace_id = ? AND deleted = 0',
        whereArgs: [id, _session.workspaceId],
        limit: 1,
      );
      if (rows.isEmpty ||
          !await _canSeeAccount(txn, member, rows.single['account_id'] as String?)) {
        return null;
      }
      return rows.single;
    });
  }

  /// Workspace and creator are derived from the verified session, never input.
  Future<void> createEntry({
    required String id,
    required String accountId,
    required String date,
    required int amountCents,
    required String note,
  }) async {
    if (id.trim().isEmpty || accountId.trim().isEmpty ||
        date.trim().isEmpty || amountCents <= 0) {
      throw ArgumentError('Invalid entry data');
    }
    await _database.transaction((txn) async {
      final member = await _membership(txn);
      if (member['role'] == 'readOnly') {
        throw StateError('Workspace access is unavailable');
      }
      if (!await _canSeeAccount(txn, member, accountId)) {
        throw StateError('Workspace access is unavailable');
      }
      final account = await txn.query(
        'financial_accounts',
        columns: ['id'],
        where: 'id = ? AND workspace_id = ?',
        whereArgs: [accountId, _session.workspaceId],
        limit: 1,
      );
      if (account.isEmpty) throw StateError('Workspace access is unavailable');

      await txn.insert('entries', {
        'id': id,
        'workspace_id': _session.workspaceId,
        'created_by_member_id': _session.memberId,
        'account_id': accountId,
        'date': date,
        'amount_cents': amountCents,
        'note': note,
        'deleted': 0,
      });
    });
  }

  /// Members can edit their own records; admins and owners can edit any
  /// record in their workspace, subject to account visibility.
  Future<bool> updateEntry({
    required String id,
    required int amountCents,
    required String note,
  }) async {
    if (amountCents <= 0) throw ArgumentError.value(amountCents, 'amountCents');
    return _database.transaction((txn) async {
      final member = await _membership(txn);
      final rows = await txn.query(
        'entries',
        where: 'id = ? AND workspace_id = ? AND deleted = 0',
        whereArgs: [id, _session.workspaceId],
        limit: 1,
      );
      if (rows.isEmpty) return false;
      final entry = rows.single;
      if (!await _canSeeAccount(txn, member, entry['account_id'] as String?)) {
        return false;
      }
      final role = member['role'];
      if (role == 'readOnly' ||
          (role == 'member' && entry['created_by_member_id'] != _session.memberId)) {
        return false;
      }
      final changed = await txn.update(
        'entries',
        {'amount_cents': amountCents, 'note': note},
        where: 'id = ? AND workspace_id = ? AND deleted = 0',
        whereArgs: [id, _session.workspaceId],
      );
      return changed == 1;
    });
  }

  Future<bool> deleteEntry(String id) async {
    return _database.transaction((txn) async {
      final member = await _membership(txn);
      final rows = await txn.query(
        'entries',
        where: 'id = ? AND workspace_id = ? AND deleted = 0',
        whereArgs: [id, _session.workspaceId],
        limit: 1,
      );
      if (rows.isEmpty) return false;
      final entry = rows.single;
      if (!await _canSeeAccount(txn, member, entry['account_id'] as String?)) {
        return false;
      }
      final role = member['role'];
      if (role == 'readOnly' ||
          (role == 'member' && entry['created_by_member_id'] != _session.memberId)) {
        return false;
      }
      final changed = await txn.update(
        'entries',
        {'deleted': 1},
        where: 'id = ? AND workspace_id = ? AND deleted = 0',
        whereArgs: [id, _session.workspaceId],
      );
      return changed == 1;
    });
  }
}
