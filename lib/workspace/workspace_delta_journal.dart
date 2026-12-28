import 'package:sqflite_sqlcipher/sqflite.dart' show DatabaseExecutor;

import 'workspace_delta_sync.dart';

/// Local durable queue for encrypted append-only workspace deltas.
///
/// This repository stores only envelope JSON (ciphertext and public metadata).
/// It does not activate family workspaces or grant transport permissions.
class WorkspaceDeltaJournal {
  WorkspaceDeltaJournal(this._db);
  final DatabaseExecutor _db;

  static Future<void> ensureSchema(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workspace_delta_outbox (
        workspace_id TEXT NOT NULL,
        change_id TEXT NOT NULL,
        record_id TEXT NOT NULL,
        device_id TEXT NOT NULL,
        lamport_clock INTEGER NOT NULL CHECK(lamport_clock > 0),
        key_version INTEGER NOT NULL CHECK(key_version > 0),
        object_name TEXT NOT NULL,
        encrypted_envelope TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        uploaded_at INTEGER,
        PRIMARY KEY(workspace_id, change_id),
        UNIQUE(object_name)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_workspace_delta_outbox_pending
      ON workspace_delta_outbox(workspace_id, uploaded_at, lamport_clock)
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workspace_delta_inbox (
        workspace_id TEXT NOT NULL,
        change_id TEXT NOT NULL,
        record_id TEXT NOT NULL,
        device_id TEXT NOT NULL,
        lamport_clock INTEGER NOT NULL CHECK(lamport_clock > 0),
        key_version INTEGER NOT NULL CHECK(key_version > 0),
        encrypted_envelope TEXT NOT NULL,
        received_at INTEGER NOT NULL,
        applied_at INTEGER,
        PRIMARY KEY(workspace_id, change_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workspace_conflict_history (
        workspace_id TEXT NOT NULL,
        record_id TEXT NOT NULL,
        change_id TEXT NOT NULL,
        device_id TEXT NOT NULL,
        lamport_clock INTEGER NOT NULL,
        key_version INTEGER NOT NULL,
        encrypted_envelope TEXT NOT NULL,
        retained_at INTEGER NOT NULL,
        reason TEXT NOT NULL,
        PRIMARY KEY(workspace_id, change_id)
      )
    ''');
  }

  Future<bool> enqueueOutgoing({
    required WorkspaceDeltaEnvelope envelope,
    required String activeWorkspaceId,
    required String localDeviceId,
    required String expectedLocalSigningPublicKey,
  }) async {
    _validateEnvelope(envelope, activeWorkspaceId);
    if (envelope.deviceId != localDeviceId ||
        !await envelope.verifySignature(expectedLocalSigningPublicKey)) {
      throw StateError('Outgoing delta must be signed by this local device identity.');
    }
    final existing = await _db.query(
      'workspace_delta_outbox',
      columns: ['encrypted_envelope'],
      where: 'workspace_id=? AND change_id=?',
      whereArgs: [envelope.workspaceId, envelope.changeId],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      if (existing.single['encrypted_envelope'] == envelope.encode()) return false;
      throw StateError('Change ID was reused with different encrypted content.');
    }
    await _db.insert('workspace_delta_outbox', {
      'workspace_id': envelope.workspaceId,
      'change_id': envelope.changeId,
      'record_id': envelope.recordId,
      'device_id': envelope.deviceId,
      'lamport_clock': envelope.lamportClock,
      'key_version': envelope.keyVersion,
      'object_name': envelope.objectName(),
      'encrypted_envelope': envelope.encode(),
      'created_at': envelope.createdAtEpochMs,
    });
    return true;
  }

  Future<List<Map<String, Object?>>> pendingOutgoing({
    required String workspaceId,
    int limit = 100,
  }) async {
    if (limit < 1 || limit > 500) throw ArgumentError.value(limit, 'limit');
    return _db.query(
      'workspace_delta_outbox',
      where: 'workspace_id=? AND uploaded_at IS NULL',
      whereArgs: [workspaceId],
      orderBy: 'lamport_clock ASC, device_id ASC',
      limit: limit,
    );
  }

  Future<void> markUploaded({
    required String workspaceId,
    required String changeId,
    required int uploadedAtEpochMs,
  }) async {
    final changed = await _db.update(
      'workspace_delta_outbox',
      {'uploaded_at': uploadedAtEpochMs},
      where: 'workspace_id=? AND change_id=? AND uploaded_at IS NULL',
      whereArgs: [workspaceId, changeId],
    );
    if (changed != 1) {
      final existing = await _db.query(
        'workspace_delta_outbox',
        columns: ['uploaded_at'],
        where: 'workspace_id=? AND change_id=?',
        whereArgs: [workspaceId, changeId],
        limit: 1,
      );
      if (existing.isEmpty || existing.single['uploaded_at'] == null) {
        throw StateError('Unknown outgoing delta; upload receipt was not recorded.');
      }
    }
  }

  Future<bool> enqueueIncoming({
    required WorkspaceDeltaEnvelope envelope,
    required String activeWorkspaceId,
    required int receivedAtEpochMs,
    required String trustedSenderSigningPublicKey,
  }) async {
    _validateEnvelope(envelope, activeWorkspaceId);
    if (!await envelope.verifySignature(trustedSenderSigningPublicKey)) {
      throw StateError('Incoming delta sender is not a trusted registered device.');
    }
    final existing = await _db.query(
      'workspace_delta_inbox',
      columns: ['encrypted_envelope'],
      where: 'workspace_id=? AND change_id=?',
      whereArgs: [envelope.workspaceId, envelope.changeId],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      if (existing.single['encrypted_envelope'] == envelope.encode()) return false;
      throw StateError('Incoming change ID collision with different content.');
    }
    await _db.insert('workspace_delta_inbox', {
      'workspace_id': envelope.workspaceId,
      'change_id': envelope.changeId,
      'record_id': envelope.recordId,
      'device_id': envelope.deviceId,
      'lamport_clock': envelope.lamportClock,
      'key_version': envelope.keyVersion,
      'encrypted_envelope': envelope.encode(),
      'received_at': receivedAtEpochMs,
    });
    return true;
  }

  Future<void> markIncomingApplied({
    required String workspaceId,
    required String changeId,
    required int appliedAtEpochMs,
  }) async {
    final changed = await _db.update(
      'workspace_delta_inbox',
      {'applied_at': appliedAtEpochMs},
      where: 'workspace_id=? AND change_id=? AND applied_at IS NULL',
      whereArgs: [workspaceId, changeId],
    );
    if (changed != 1) {
      throw StateError('Incoming delta is unknown or has already been applied.');
    }
  }

  Future<void> retainConflict({
    required WorkspaceDeltaEnvelope losingEnvelope,
    required String activeWorkspaceId,
    required int retainedAtEpochMs,
    required String reason,
    required String trustedSenderSigningPublicKey,
  }) async {
    _validateEnvelope(losingEnvelope, activeWorkspaceId);
    if (!await losingEnvelope.verifySignature(trustedSenderSigningPublicKey)) {
      throw StateError('Conflict history only accepts a trusted signed delta.');
    }
    if (reason.trim().isEmpty || reason.length > 256) {
      throw ArgumentError('A concise conflict reason is required.');
    }
    await _db.insert('workspace_conflict_history', {
      'workspace_id': losingEnvelope.workspaceId,
      'record_id': losingEnvelope.recordId,
      'change_id': losingEnvelope.changeId,
      'device_id': losingEnvelope.deviceId,
      'lamport_clock': losingEnvelope.lamportClock,
      'key_version': losingEnvelope.keyVersion,
      'encrypted_envelope': losingEnvelope.encode(),
      'retained_at': retainedAtEpochMs,
      'reason': reason,
    });
  }

  Future<List<Map<String, Object?>>> conflicts({
    required String workspaceId,
    required String recordId,
  }) =>
      _db.query(
        'workspace_conflict_history',
        where: 'workspace_id=? AND record_id=?',
        whereArgs: [workspaceId, recordId],
        orderBy: 'lamport_clock DESC, device_id DESC',
      );

  static void _validateEnvelope(
    WorkspaceDeltaEnvelope envelope,
    String activeWorkspaceId,
  ) {
    if (activeWorkspaceId.trim().isEmpty ||
        envelope.workspaceId != activeWorkspaceId) {
      throw StateError('Delta does not belong to the active workspace.');
    }
  }
}
