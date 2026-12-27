import 'package:sqflite_sqlcipher/sqflite.dart' show DatabaseExecutor;

/// Durable replay-prevention ledger for signed device-enrollment offers.
///
/// Every mutation must run inside the caller's SQLite transaction. In
/// particular, consume() must share a transaction with membership/device
/// registration so an invitation cannot be consumed without the corresponding
/// enrollment being committed.
class EnrollmentInvitationRepository {
  EnrollmentInvitationRepository(this._db);

  final DatabaseExecutor _db;

  static const int minimumLifetimeMs = 60 * 1000;
  static const int maximumLifetimeMs = 30 * 60 * 1000;

  Future<void> createPending({
    required String invitationId,
    required String workspaceId,
    required String createdByDeviceId,
    required String offerDigest,
    required int createdAtEpochMs,
    required int expiresAtEpochMs,
  }) async {
    _validateText(invitationId, 'invitation ID');
    _validateText(workspaceId, 'workspace ID');
    _validateText(createdByDeviceId, 'creator device ID');
    _validateText(offerDigest, 'offer digest');
    final lifetime = expiresAtEpochMs - createdAtEpochMs;
    if (createdAtEpochMs < 1 ||
        lifetime < minimumLifetimeMs ||
        lifetime > maximumLifetimeMs) {
      throw ArgumentError('Invitation expiry must be 1–30 minutes after creation.');
    }
    await _db.insert('workspace_enrollment_invitations', {
      'invitation_id': invitationId,
      'workspace_id': workspaceId,
      'created_by_device_id': createdByDeviceId,
      'offer_digest': offerDigest,
      'created_at': createdAtEpochMs,
      'expires_at': expiresAtEpochMs,
      'status': 'pending',
    });
  }

  /// Atomically consumes an invitation after the caller has verified the
  /// signed acceptance and the owner has approved the out-of-band fingerprint.
  ///
  /// Pass a sqflite Transaction, not the top-level Database, and perform
  /// workspace_members/workspace_devices inserts in the same transaction.
  Future<void> consume({
    required String invitationId,
    required String workspaceId,
    required String createdByDeviceId,
    required String offerDigest,
    required String acceptingDeviceId,
    required int nowEpochMs,
    required bool ownerApprovedFingerprint,
  }) async {
    _validateText(invitationId, 'invitation ID');
    _validateText(workspaceId, 'workspace ID');
    _validateText(createdByDeviceId, 'creator device ID');
    _validateText(offerDigest, 'offer digest');
    _validateText(acceptingDeviceId, 'accepting device ID');
    if (!ownerApprovedFingerprint) {
      throw StateError('Owner approval of the pairing fingerprint is required.');
    }
    if (acceptingDeviceId == createdByDeviceId) {
      throw StateError('The inviter device cannot accept its own invitation.');
    }

    await _db.update(
      'workspace_enrollment_invitations',
      {'status': 'expired'},
      where: "invitation_id=? AND workspace_id=? AND status='pending' AND expires_at<=?",
      whereArgs: [invitationId, workspaceId, nowEpochMs],
    );
    final changed = await _db.update(
      'workspace_enrollment_invitations',
      {
        'status': 'consumed',
        'accepted_by_device_id': acceptingDeviceId,
        'consumed_at': nowEpochMs,
      },
      where: "invitation_id=? AND workspace_id=? AND created_by_device_id=? "
          "AND offer_digest=? AND status='pending' AND expires_at>? "
          "AND accepted_by_device_id IS NULL",
      whereArgs: [
        invitationId,
        workspaceId,
        createdByDeviceId,
        offerDigest,
        nowEpochMs,
      ],
    );
    if (changed != 1) {
      throw StateError(
        'Invitation is unknown, expired, revoked, mismatched, or already consumed.',
      );
    }
  }

  Future<void> revoke({
    required String invitationId,
    required String workspaceId,
  }) async {
    final changed = await _db.update(
      'workspace_enrollment_invitations',
      {'status': 'revoked'},
      where: "invitation_id=? AND workspace_id=? AND status='pending'",
      whereArgs: [invitationId, workspaceId],
    );
    if (changed != 1) {
      throw StateError('Only a pending invitation can be revoked.');
    }
  }

  Future<Map<String, Object?>?> find({
    required String invitationId,
    required String workspaceId,
  }) async {
    final rows = await _db.query(
      'workspace_enrollment_invitations',
      where: 'invitation_id=? AND workspace_id=?',
      whereArgs: [invitationId, workspaceId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single;
  }

  static void _validateText(String value, String label) {
    if (value.trim().isEmpty || value.length > 256) {
      throw ArgumentError('A valid $label is required.');
    }
  }
}
