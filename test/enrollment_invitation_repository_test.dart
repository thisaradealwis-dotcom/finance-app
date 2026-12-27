import 'package:finance_app/workspace/enrollment_invitation_repository.dart';
import 'package:finance_app/workspace/workspace_schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database db;
  late String workspaceId;
  late EnrollmentInvitationRepository invitations;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await WorkspaceSchema.ensure(db);
    workspaceId = (await db.query('workspaces')).single['workspace_id'] as String;
    invitations = EnrollmentInvitationRepository(db);
  });
  tearDown(() => db.close());

  Future<void> create({
    String id = 'invite-001',
    int created = 100000,
    int expires = 700000,
  }) => invitations.createPending(
        invitationId: id,
        workspaceId: workspaceId,
        createdByDeviceId: 'device-owner',
        offerDigest: 'digest-verified-by-protocol',
        createdAtEpochMs: created,
        expiresAtEpochMs: expires,
      );

  test('invitation is consumed once and cannot be replayed', () async {
    await create();
    await db.transaction((txn) async {
      await EnrollmentInvitationRepository(txn).consume(
        invitationId: 'invite-001',
        workspaceId: workspaceId,
        createdByDeviceId: 'device-owner',
        offerDigest: 'digest-verified-by-protocol',
        acceptingDeviceId: 'device-new',
        nowEpochMs: 200000,
        ownerApprovedFingerprint: true,
      );
      await txn.insert('workspace_devices', {
        'device_id': 'device-new',
        'workspace_id': workspaceId,
        'member_id': 'member-new',
        'platform': 'android',
        'public_encryption_key': 'public-encryption',
        'public_signing_key': 'public-signing',
        'key_protection': 'not_assessed',
        'created_at': 200000,
        'last_seen_at': 200000,
      });
    });

    final saved = await invitations.find(
      invitationId: 'invite-001',
      workspaceId: workspaceId,
    );
    expect(saved!['status'], 'consumed');
    expect(saved['accepted_by_device_id'], 'device-new');
    await expectLater(
      db.transaction((txn) => EnrollmentInvitationRepository(txn).consume(
            invitationId: 'invite-001',
            workspaceId: workspaceId,
            createdByDeviceId: 'device-owner',
            offerDigest: 'digest-verified-by-protocol',
            acceptingDeviceId: 'device-third',
            nowEpochMs: 300000,
            ownerApprovedFingerprint: true,
          )),
      throwsStateError,
    );
    expect(await db.query('workspace_devices'), hasLength(2));
  });

  test('owner approval is mandatory and failed consume leaves invite pending', () async {
    await create();
    await expectLater(
      invitations.consume(
        invitationId: 'invite-001',
        workspaceId: workspaceId,
        createdByDeviceId: 'device-owner',
        offerDigest: 'digest-verified-by-protocol',
        acceptingDeviceId: 'device-new',
        nowEpochMs: 200000,
        ownerApprovedFingerprint: false,
      ),
      throwsStateError,
    );
    expect((await invitations.find(
      invitationId: 'invite-001',
      workspaceId: workspaceId,
    ))!['status'], 'pending');
  });

  test('expired invitations cannot be consumed and are marked expired', () async {
    await create();
    await expectLater(
      invitations.consume(
        invitationId: 'invite-001',
        workspaceId: workspaceId,
        createdByDeviceId: 'device-owner',
        offerDigest: 'digest-verified-by-protocol',
        acceptingDeviceId: 'device-new',
        nowEpochMs: 700000,
        ownerApprovedFingerprint: true,
      ),
      throwsStateError,
    );
    expect((await invitations.find(
      invitationId: 'invite-001',
      workspaceId: workspaceId,
    ))!['status'], 'expired');
  });

  test('wrong workspace, creator or offer digest cannot consume invite', () async {
    await create();
    for (final mismatch in [
      {'workspace': 'other-workspace', 'creator': 'device-owner', 'digest': 'digest-verified-by-protocol'},
      {'workspace': workspaceId, 'creator': 'other-device', 'digest': 'digest-verified-by-protocol'},
      {'workspace': workspaceId, 'creator': 'device-owner', 'digest': 'tampered-digest'},
    ]) {
      await expectLater(
        invitations.consume(
          invitationId: 'invite-001',
          workspaceId: mismatch['workspace']!,
          createdByDeviceId: mismatch['creator']!,
          offerDigest: mismatch['digest']!,
          acceptingDeviceId: 'device-new',
          nowEpochMs: 200000,
          ownerApprovedFingerprint: true,
        ),
        throwsStateError,
      );
    }
    expect((await invitations.find(
      invitationId: 'invite-001',
      workspaceId: workspaceId,
    ))!['status'], 'pending');
  });

  test('revoked invitation cannot be consumed', () async {
    await create();
    await invitations.revoke(invitationId: 'invite-001', workspaceId: workspaceId);
    await expectLater(
      invitations.consume(
        invitationId: 'invite-001',
        workspaceId: workspaceId,
        createdByDeviceId: 'device-owner',
        offerDigest: 'digest-verified-by-protocol',
        acceptingDeviceId: 'device-new',
        nowEpochMs: 200000,
        ownerApprovedFingerprint: true,
      ),
      throwsStateError,
    );
    expect((await invitations.find(
      invitationId: 'invite-001',
      workspaceId: workspaceId,
    ))!['status'], 'revoked');
  });

  test('duplicate invitation IDs and invalid expiry are rejected', () async {
    await create();
    await expectLater(create(), throwsA(anything));
    await expectLater(
      invitations.createPending(
        invitationId: 'too-short',
        workspaceId: workspaceId,
        createdByDeviceId: 'device-owner',
        offerDigest: 'digest',
        createdAtEpochMs: 1000,
        expiresAtEpochMs: 2000,
      ),
      throwsArgumentError,
    );
  });
}
