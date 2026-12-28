import 'dart:convert';

import 'package:finance_app/security/device_key_vault.dart';
import 'package:finance_app/workspace/device_identity_vault.dart';
import 'package:finance_app/workspace/workspace_key_rotation.dart';
import 'package:finance_app/workspace/workspace_key_vault.dart';
import 'package:flutter_test/flutter_test.dart';

class MemorySecureValueStore implements SecureValueStore {
  final Map<String, String> values = {};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  const ownerId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const memberId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  const removedId = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  const workspace = 'family-rotation-test';

  late DeviceIdentityVault ownerVault;
  late DeviceIdentityVault memberVault;
  late DeviceIdentityVault removedVault;
  late DeviceIdentity owner;
  late DeviceIdentity member;
  late DeviceIdentity removed;

  setUp(() async {
    ownerVault = DeviceIdentityVault(MemorySecureValueStore());
    memberVault = DeviceIdentityVault(MemorySecureValueStore());
    removedVault = DeviceIdentityVault(MemorySecureValueStore());
    owner = await ownerVault.getOrCreate(deviceId: ownerId);
    member = await memberVault.getOrCreate(deviceId: memberId);
    removed = await removedVault.getOrCreate(deviceId: removedId);
  });

  WorkspaceKeyRotationRecipient recipient(DeviceIdentity identity) =>
      WorkspaceKeyRotationRecipient(
        deviceId: identity.deviceId,
        encryptionPublicKey: identity.encryptionPublicKey,
        signingPublicKey: identity.signingPublicKey,
      );

  Future<WorkspaceKeyRotationManifest> manifest({
    List<WorkspaceKeyRotationRecipient>? recipients,
  }) => WorkspaceKeyRotationProtocol.createManifest(
    ownerVault: ownerVault,
    owner: owner,
    workspaceId: workspace,
    rotationId: 'rotation-2',
    previousKeyVersion: 1,
    newKeyVersion: 2,
    recipients: recipients ?? [recipient(member)],
    now: DateTime.now().toUtc(),
  );

  test('owner signs manifest and remaining member decrypts new key', () async {
    final signed = await manifest();
    final decodedManifest = WorkspaceKeyRotationManifest.decode(signed.encode());
    expect(await WorkspaceKeyRotationProtocol.verifyManifest(manifest: decodedManifest, trustedOwnerSigningPublicKey: owner.signingPublicKey), isTrue);
    final newKey = List<int>.generate(32, (i) => (i * 5 + 17) % 256);
    final wrapped = await WorkspaceKeyRotationProtocol.wrapForRecipient(
      ownerVault: ownerVault,
      owner: owner,
      manifest: decodedManifest,
      recipient: recipient(member),
      newWorkspaceKey: newKey,
    );
    final decodedEnvelope = WorkspaceRotatedKeyEnvelope.decode(wrapped.encode());
    final recovered = await WorkspaceKeyRotationProtocol.unwrap(
      recipientVault: memberVault,
      recipient: member,
      manifest: decodedManifest,
      envelope: decodedEnvelope,
      trustedOwnerSigningPublicKey: owner.signingPublicKey,
    );
    expect(recovered, newKey);
    expect(wrapped.encode(), isNot(contains(base64Encode(newKey))));
    final memberKeyVault = WorkspaceKeyVault(MemorySecureValueStore());
    final acknowledgement = await WorkspaceKeyRotationProtocol.createAcknowledgement(
      recipientVault: memberVault, recipientKeyVault: memberKeyVault, recipient: member,
      manifest: decodedManifest, envelope: decodedEnvelope,
      trustedOwnerSigningPublicKey: owner.signingPublicKey,
    );
    expect(await memberKeyVault.activeVersion(workspace), 2);
    expect(await memberKeyVault.readKey(workspaceId: workspace, version: 2), newKey);
    final decodedAcknowledgement =
        WorkspaceKeyRotationAcknowledgement.decode(acknowledgement.encode());
    expect(await WorkspaceKeyRotationProtocol.verifyAcknowledgement(
      manifest: decodedManifest, envelope: decodedEnvelope,
      acknowledgement: decodedAcknowledgement,
      trustedOwnerSigningPublicKey: owner.signingPublicKey,
    ), isTrue);
    final localKeyVault = WorkspaceKeyVault(MemorySecureValueStore());
    await localKeyVault.storeKey(
      workspaceId: workspace, version: 2, key: newKey,
    );
    await WorkspaceKeyRotationProtocol.activateAfterAcknowledgements(
      keyVault: localKeyVault,
      manifest: decodedManifest,
      envelopesByDevice: {member.deviceId: decodedEnvelope},
      acknowledgementsByDevice: {member.deviceId: decodedAcknowledgement},
      trustedOwnerSigningPublicKey: owner.signingPublicKey,
    );
    expect(await localKeyVault.activeVersion(workspace), 2);
    final tamperedAcknowledgement = WorkspaceKeyRotationAcknowledgement(
      version: acknowledgement.version,
      workspaceId: acknowledgement.workspaceId,
      rotationId: acknowledgement.rotationId,
      keyVersion: acknowledgement.keyVersion,
      manifestDigest: acknowledgement.manifestDigest,
      envelopeDigest: acknowledgement.envelopeDigest,
      deviceId: removedId,
      acknowledgedAtEpochMs: acknowledgement.acknowledgedAtEpochMs,
      signature: acknowledgement.signature,
    );
    expect(await WorkspaceKeyRotationProtocol.verifyAcknowledgement(
      manifest: decodedManifest, envelope: decodedEnvelope,
      acknowledgement: tamperedAcknowledgement,
      trustedOwnerSigningPublicKey: owner.signingPublicKey,
    ), isFalse);
  });


  test('new key remains inactive until all signed device acknowledgements arrive', () async {
    final signed = await manifest();
    final localKeyVault = WorkspaceKeyVault(MemorySecureValueStore());
    await localKeyVault.storeKey(
      workspaceId: workspace, version: 2, key: List<int>.filled(32, 6),
    );
    await expectLater(
      WorkspaceKeyRotationProtocol.activateAfterAcknowledgements(
        keyVault: localKeyVault,
        manifest: signed,
        envelopesByDevice: {},
        acknowledgementsByDevice: {},
        trustedOwnerSigningPublicKey: owner.signingPublicKey,
      ),
      throwsStateError,
    );
    expect(await localKeyVault.activeVersion(workspace), isNull);
  });

  test('removed device excluded from signed recipient list cannot decrypt', () async {
    final signed = await manifest();
    final wrapped = await WorkspaceKeyRotationProtocol.wrapForRecipient(
      ownerVault: ownerVault, owner: owner, manifest: signed,
      recipient: recipient(member), newWorkspaceKey: List<int>.filled(32, 4),
    );
    await expectLater(
      WorkspaceKeyRotationProtocol.unwrap(
        recipientVault: removedVault, recipient: removed,
        manifest: signed, envelope: wrapped,
        trustedOwnerSigningPublicKey: owner.signingPublicKey,
      ),
      throwsStateError,
    );
  });

  test('tampered recipient list invalidates owner signature', () async {
    final signed = await manifest();
    final tampered = WorkspaceKeyRotationManifest(
      version: signed.version, workspaceId: signed.workspaceId,
      rotationId: signed.rotationId,
      previousKeyVersion: signed.previousKeyVersion,
      newKeyVersion: signed.newKeyVersion,
      createdAtEpochMs: signed.createdAtEpochMs,
      senderDeviceId: signed.senderDeviceId,
      senderEncryptionPublicKey: signed.senderEncryptionPublicKey,
      senderSigningPublicKey: signed.senderSigningPublicKey,
      recipients: [recipient(member), recipient(removed)],
      signature: signed.signature,
    );
    expect(await WorkspaceKeyRotationProtocol.verifyManifest(manifest: tampered, trustedOwnerSigningPublicKey: owner.signingPublicKey), isFalse);
  });


  test('malformed rotation serialization is rejected', () {
    expect(() => WorkspaceKeyRotationManifest.decode('{bad'), throwsFormatException);
    expect(() => WorkspaceRotatedKeyEnvelope.decode('{bad'), throwsFormatException);
    expect(() => WorkspaceKeyRotationAcknowledgement.decode('{bad'), throwsFormatException);
  });

  test('duplicate recipients, non-incrementing version and invalid keys are rejected', () async {
    await expectLater(
      WorkspaceKeyRotationProtocol.createManifest(
        ownerVault: ownerVault, owner: owner, workspaceId: workspace,
        rotationId: 'bad-rotation', previousKeyVersion: 1, newKeyVersion: 3,
        recipients: [recipient(member)],
      ),
      throwsArgumentError,
    );
    await expectLater(
      WorkspaceKeyRotationProtocol.createManifest(
        ownerVault: ownerVault, owner: owner, workspaceId: workspace,
        rotationId: 'duplicate-rotation', previousKeyVersion: 1, newKeyVersion: 2,
        recipients: [recipient(member), recipient(member)],
      ),
      throwsArgumentError,
    );
    await expectLater(
      WorkspaceKeyRotationProtocol.createManifest(
        ownerVault: ownerVault, owner: owner, workspaceId: workspace,
        rotationId: 'invalid-key', previousKeyVersion: 1, newKeyVersion: 2,
        recipients: [const WorkspaceKeyRotationRecipient(
          deviceId: 'bad-device', encryptionPublicKey: 'bad', signingPublicKey: 'bad',
        )],
      ),
      throwsArgumentError,
    );
  });

  test('recipient cannot use envelope with a different key version', () async {
    final signed = await manifest();
    final wrapped = await WorkspaceKeyRotationProtocol.wrapForRecipient(
      ownerVault: ownerVault, owner: owner, manifest: signed,
      recipient: recipient(member), newWorkspaceKey: List<int>.filled(32, 8),
    );
    final changed = WorkspaceRotatedKeyEnvelope(
      version: wrapped.version, workspaceId: wrapped.workspaceId,
      rotationId: wrapped.rotationId, keyVersion: 3,
      manifestDigest: wrapped.manifestDigest,
      senderDeviceId: wrapped.senderDeviceId,
      senderEncryptionPublicKey: wrapped.senderEncryptionPublicKey,
      senderSigningPublicKey: wrapped.senderSigningPublicKey,
      recipientDeviceId: wrapped.recipientDeviceId,
      recipientEncryptionPublicKey: wrapped.recipientEncryptionPublicKey,
      recipientSigningPublicKey: wrapped.recipientSigningPublicKey,
      nonce: wrapped.nonce, ciphertext: wrapped.ciphertext,
      mac: wrapped.mac, signature: wrapped.signature,
    );
    await expectLater(
      WorkspaceKeyRotationProtocol.unwrap(
        recipientVault: memberVault, recipient: member,
        manifest: signed, envelope: changed,
        trustedOwnerSigningPublicKey: owner.signingPublicKey,
      ),
      throwsStateError,
    );
  });
}
