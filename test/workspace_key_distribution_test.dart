import 'dart:convert';

import 'package:finance_app/security/device_key_vault.dart';
import 'package:finance_app/workspace/device_identity_vault.dart';
import 'package:finance_app/workspace/workspace_key_distribution.dart';
import 'package:flutter_test/flutter_test.dart';

class MemorySecureValueStore implements SecureValueStore {
  final Map<String, String> values = {};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  const ownerDeviceId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const invitedDeviceId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  const workspaceId = 'family-workspace-test';
  const invitationId = 'invitation-key-wrap-test';

  late DeviceIdentityVault ownerVault;
  late DeviceIdentityVault invitedVault;
  late DeviceIdentity owner;
  late DeviceIdentity invited;

  setUp(() async {
    ownerVault = DeviceIdentityVault(MemorySecureValueStore());
    invitedVault = DeviceIdentityVault(MemorySecureValueStore());
    owner = await ownerVault.getOrCreate(deviceId: ownerDeviceId);
    invited = await invitedVault.getOrCreate(deviceId: invitedDeviceId);
  });

  test('workspace key is wrapped and recovered only by the addressed device', () async {
    final workspaceKey = List<int>.generate(32, (i) => (i * 7 + 19) % 256);
    final envelope = await WorkspaceKeyDistribution.wrap(
      senderVault: ownerVault,
      sender: owner,
      recipient: invited,
      workspaceId: workspaceId,
      invitationId: invitationId,
      workspaceKeyVersion: 1,
      workspaceKey: workspaceKey,
      verifiedAcceptance: true,
      ownerApprovedFingerprint: true,
    );

    final encoded = envelope.encode();
    expect(encoded, isNot(contains(base64Encode(workspaceKey))));
    expect(encoded, isNot(contains(String.fromCharCodes(workspaceKey))));
    final decoded = WorkspaceKeyEnvelope.decode(encoded);
    final recovered = await WorkspaceKeyDistribution.unwrap(
      recipientVault: invitedVault,
      recipient: invited,
      envelope: decoded,
      verifiedAcceptance: true,
      ownerApprovedFingerprint: true,
    );
    expect(recovered, workspaceKey);
  });

  test('key wrapping refuses missing acceptance or owner fingerprint approval', () async {
    final key = List<int>.filled(32, 7);
    await expectLater(
      WorkspaceKeyDistribution.wrap(
        senderVault: ownerVault,
        sender: owner,
        recipient: invited,
        workspaceId: workspaceId,
        invitationId: invitationId,
        workspaceKeyVersion: 1,
        workspaceKey: key,
        verifiedAcceptance: false,
        ownerApprovedFingerprint: true,
      ),
      throwsStateError,
    );
    await expectLater(
      WorkspaceKeyDistribution.wrap(
        senderVault: ownerVault,
        sender: owner,
        recipient: invited,
        workspaceId: workspaceId,
        invitationId: invitationId,
        workspaceKeyVersion: 1,
        workspaceKey: key,
        verifiedAcceptance: true,
        ownerApprovedFingerprint: false,
      ),
      throwsStateError,
    );
  });

  test('tampering with workspace, recipient or ciphertext is rejected', () async {
    final envelope = await WorkspaceKeyDistribution.wrap(
      senderVault: ownerVault,
      sender: owner,
      recipient: invited,
      workspaceId: workspaceId,
      invitationId: invitationId,
      workspaceKeyVersion: 2,
      workspaceKey: List<int>.filled(32, 42),
      verifiedAcceptance: true,
      ownerApprovedFingerprint: true,
    );

    final changedCipher = base64Encode(List<int>.filled(32, 1));
    final tampered = WorkspaceKeyEnvelope(
      version: envelope.version,
      workspaceId: envelope.workspaceId,
      invitationId: envelope.invitationId,
      senderDeviceId: envelope.senderDeviceId,
      recipientDeviceId: envelope.recipientDeviceId,
      senderEncryptionPublicKey: envelope.senderEncryptionPublicKey,
      senderSigningPublicKey: envelope.senderSigningPublicKey,
      recipientEncryptionPublicKey: envelope.recipientEncryptionPublicKey,
      workspaceKeyVersion: envelope.workspaceKeyVersion,
      nonce: envelope.nonce,
      ciphertext: changedCipher,
      mac: envelope.mac,
      signature: envelope.signature,
    );
    await expectLater(
      WorkspaceKeyDistribution.unwrap(
        recipientVault: invitedVault,
        recipient: invited,
        envelope: tampered,
        verifiedAcceptance: true,
        ownerApprovedFingerprint: true,
      ),
      throwsStateError,
    );

    await expectLater(
      WorkspaceKeyDistribution.unwrap(
        recipientVault: ownerVault,
        recipient: owner,
        envelope: envelope,
        verifiedAcceptance: true,
        ownerApprovedFingerprint: true,
      ),
      throwsStateError,
    );
  });

  test('wrong invitation context cannot derive the same wrapping key', () async {
    final envelope = await WorkspaceKeyDistribution.wrap(
      senderVault: ownerVault,
      sender: owner,
      recipient: invited,
      workspaceId: workspaceId,
      invitationId: invitationId,
      workspaceKeyVersion: 1,
      workspaceKey: List<int>.filled(32, 9),
      verifiedAcceptance: true,
      ownerApprovedFingerprint: true,
    );
    final moved = WorkspaceKeyEnvelope(
      version: envelope.version,
      workspaceId: envelope.workspaceId,
      invitationId: 'different-invitation',
      senderDeviceId: envelope.senderDeviceId,
      recipientDeviceId: envelope.recipientDeviceId,
      senderEncryptionPublicKey: envelope.senderEncryptionPublicKey,
      senderSigningPublicKey: envelope.senderSigningPublicKey,
      recipientEncryptionPublicKey: envelope.recipientEncryptionPublicKey,
      workspaceKeyVersion: envelope.workspaceKeyVersion,
      nonce: envelope.nonce,
      ciphertext: envelope.ciphertext,
      mac: envelope.mac,
      signature: envelope.signature,
    );
    await expectLater(
      WorkspaceKeyDistribution.unwrap(
        recipientVault: invitedVault,
        recipient: invited,
        envelope: moved,
        verifiedAcceptance: true,
        ownerApprovedFingerprint: true,
      ),
      throwsStateError,
    );
  });

  test('malformed envelope and non-256-bit key are rejected', () async {
    await expectLater(
      WorkspaceKeyEnvelope.decode('{bad json'),
      throwsFormatException,
    );
    await expectLater(
      WorkspaceKeyDistribution.wrap(
        senderVault: ownerVault,
        sender: owner,
        recipient: invited,
        workspaceId: workspaceId,
        invitationId: invitationId,
        workspaceKeyVersion: 1,
        workspaceKey: [1, 2, 3],
        verifiedAcceptance: true,
        ownerApprovedFingerprint: true,
      ),
      throwsArgumentError,
    );
  });
}
