import 'package:finance_app/security/device_key_vault.dart';
import 'package:finance_app/workspace/device_identity_vault.dart';
import 'package:finance_app/workspace/device_enrollment_protocol.dart';
import 'package:finance_app/workspace/workspace_key_distribution.dart';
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
  const ownerDeviceId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const invitedDeviceId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  const workspaceId = 'family-workspace-test';
  const invitationId = 'invitation-key-wrap-test';

  late DeviceIdentityVault ownerVault;
  late DeviceIdentityVault invitedVault;
  late DeviceIdentity owner;
  late DeviceIdentity invited;
  late WorkspaceKeyVault invitedKeyVault;

  setUp(() async {
    ownerVault = DeviceIdentityVault(MemorySecureValueStore());
    invitedVault = DeviceIdentityVault(MemorySecureValueStore());
    owner = await ownerVault.getOrCreate(deviceId: ownerDeviceId);
    invited = await invitedVault.getOrCreate(deviceId: invitedDeviceId);
    invitedKeyVault = WorkspaceKeyVault(MemorySecureValueStore());
  });

  Future<(DeviceEnrollmentOffer, DeviceEnrollmentAcceptance, String)> enrollment() async {
    final now = DateTime.now().toUtc();
    final offer = await DeviceEnrollmentProtocol.createOffer(
      vault: ownerVault, inviter: owner, workspaceId: workspaceId,
      invitationId: invitationId, now: now,
    );
    final acceptance = await DeviceEnrollmentProtocol.createAcceptance(
      vault: invitedVault, acceptingDevice: invited, offer: offer,
      now: now.add(const Duration(seconds: 10)),
    );
    final fingerprint = await DeviceEnrollmentProtocol.pairingFingerprint(workspaceId: workspaceId, invitationId: invitationId, first: owner, second: invited);
    return (offer, acceptance, fingerprint);
  }

  test('workspace key is wrapped and recovered only by the addressed device', () async {
    final (offer, acceptance, fingerprint) = await enrollment();
    final workspaceKey = List<int>.generate(32, (i) => (i * 7 + 19) % 256);
    final envelope = await WorkspaceKeyDistribution.wrap(
      senderVault: ownerVault, sender: owner, recipient: invited,
      workspaceId: workspaceId, invitationId: invitationId,
      workspaceKeyVersion: 1, workspaceKey: workspaceKey,
      offer: offer, acceptance: acceptance, confirmedPairingFingerprint: fingerprint,
    );
    final encoded = envelope.encode();
    expect(encoded, isNot(contains(workspaceKey.toString())));
    final decoded = WorkspaceKeyEnvelope.decode(encoded);
    final recovered = await WorkspaceKeyDistribution.unwrap(
      recipientVault: invitedVault, recipientKeyVault: invitedKeyVault, recipient: invited, envelope: decoded,
      offer: offer, acceptance: acceptance, confirmedPairingFingerprint: fingerprint,
    );
    expect(recovered, workspaceKey);
    expect(await invitedKeyVault.activeVersion(workspaceId), 1);
    expect(await invitedKeyVault.readKey(workspaceId: workspaceId, version: 1), workspaceKey);
  });

  test('key wrapping refuses invalid acceptance or missing owner approval', () async {
    final (offer, acceptance, fingerprint) = await enrollment();
    final key = List<int>.filled(32, 7);
    final movedAcceptance = DeviceEnrollmentAcceptance(
      version: acceptance.version, workspaceId: acceptance.workspaceId,
      invitationId: 'wrong-invitation', offerDigest: acceptance.offerDigest,
      acceptingDeviceId: acceptance.acceptingDeviceId,
      acceptingEncryptionPublicKey: acceptance.acceptingEncryptionPublicKey,
      acceptingSigningPublicKey: acceptance.acceptingSigningPublicKey,
      acceptedAtEpochMs: acceptance.acceptedAtEpochMs,
      signature: acceptance.signature,
    );
    await expectLater(
      WorkspaceKeyDistribution.wrap(
        senderVault: ownerVault, sender: owner, recipient: invited,
        workspaceId: workspaceId, invitationId: invitationId,
        workspaceKeyVersion: 1, workspaceKey: key, offer: offer,
        acceptance: movedAcceptance, confirmedPairingFingerprint: fingerprint,
      ),
      throwsStateError,
    );
    await expectLater(
      WorkspaceKeyDistribution.wrap(
        senderVault: ownerVault, sender: owner, recipient: invited,
        workspaceId: workspaceId, invitationId: invitationId,
        workspaceKeyVersion: 1, workspaceKey: key, offer: offer,
        acceptance: acceptance, confirmedPairingFingerprint: '00000000000000000000',
      ),
      throwsStateError,
    );
  });

  test('tampered ciphertext and wrong recipient are rejected', () async {
    final (offer, acceptance, fingerprint) = await enrollment();
    final envelope = await WorkspaceKeyDistribution.wrap(
      senderVault: ownerVault, sender: owner, recipient: invited,
      workspaceId: workspaceId, invitationId: invitationId,
      workspaceKeyVersion: 2, workspaceKey: List<int>.filled(32, 42),
      offer: offer, acceptance: acceptance, confirmedPairingFingerprint: fingerprint,
    );
    final tampered = WorkspaceKeyEnvelope(
      version: envelope.version, workspaceId: envelope.workspaceId,
      invitationId: envelope.invitationId, senderDeviceId: envelope.senderDeviceId,
      recipientDeviceId: envelope.recipientDeviceId,
      senderEncryptionPublicKey: envelope.senderEncryptionPublicKey,
      senderSigningPublicKey: envelope.senderSigningPublicKey,
      recipientEncryptionPublicKey: envelope.recipientEncryptionPublicKey,
      recipientSigningPublicKey: envelope.recipientSigningPublicKey,
      workspaceKeyVersion: envelope.workspaceKeyVersion, nonce: envelope.nonce,
      ciphertext: 'AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=',
      mac: envelope.mac, signature: envelope.signature,
    );
    await expectLater(
      WorkspaceKeyDistribution.unwrap(
        recipientVault: invitedVault, recipientKeyVault: invitedKeyVault, recipient: invited, envelope: tampered,
        offer: offer, acceptance: acceptance, confirmedPairingFingerprint: fingerprint,
      ),
      throwsStateError,
    );
    await expectLater(
      WorkspaceKeyDistribution.unwrap(
        recipientVault: ownerVault, recipientKeyVault: invitedKeyVault, recipient: owner, envelope: envelope,
        offer: offer, acceptance: acceptance, confirmedPairingFingerprint: fingerprint,
      ),
      throwsStateError,
    );
  });

  test('wrong invitation context cannot derive the same wrapping key', () async {
    final (offer, acceptance, fingerprint) = await enrollment();
    final envelope = await WorkspaceKeyDistribution.wrap(
      senderVault: ownerVault, sender: owner, recipient: invited,
      workspaceId: workspaceId, invitationId: invitationId,
      workspaceKeyVersion: 1, workspaceKey: List<int>.filled(32, 9),
      offer: offer, acceptance: acceptance, confirmedPairingFingerprint: fingerprint,
    );
    final moved = WorkspaceKeyEnvelope(
      version: envelope.version, workspaceId: envelope.workspaceId,
      invitationId: 'different-invitation', senderDeviceId: envelope.senderDeviceId,
      recipientDeviceId: envelope.recipientDeviceId,
      senderEncryptionPublicKey: envelope.senderEncryptionPublicKey,
      senderSigningPublicKey: envelope.senderSigningPublicKey,
      recipientEncryptionPublicKey: envelope.recipientEncryptionPublicKey,
      recipientSigningPublicKey: envelope.recipientSigningPublicKey,
      workspaceKeyVersion: envelope.workspaceKeyVersion, nonce: envelope.nonce,
      ciphertext: envelope.ciphertext, mac: envelope.mac, signature: envelope.signature,
    );
    await expectLater(
      WorkspaceKeyDistribution.unwrap(
        recipientVault: invitedVault, recipientKeyVault: invitedKeyVault, recipient: invited, envelope: moved,
        offer: offer, acceptance: acceptance, confirmedPairingFingerprint: fingerprint,
      ),
      throwsStateError,
    );
  });

  test('malformed envelope and non-256-bit key are rejected', () async {
    final (offer, acceptance, fingerprint) = await enrollment();
    expect(() => WorkspaceKeyEnvelope.decode('{bad json'), throwsFormatException);
    await expectLater(
      WorkspaceKeyDistribution.wrap(
        senderVault: ownerVault, sender: owner, recipient: invited,
        workspaceId: workspaceId, invitationId: invitationId,
        workspaceKeyVersion: 1, workspaceKey: [1, 2, 3],
        offer: offer, acceptance: acceptance, confirmedPairingFingerprint: fingerprint,
      ),
      throwsArgumentError,
    );
  });
}
