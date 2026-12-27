import 'package:flutter_test/flutter_test.dart';

import 'package:finance_app/security/device_key_vault.dart';
import 'package:finance_app/workspace/device_identity_vault.dart';
import 'package:finance_app/workspace/device_enrollment_protocol.dart';

class MemorySecureValueStore implements SecureValueStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

void main() {
  const aliceDeviceId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const bobDeviceId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  final fixedNow = DateTime.utc(2026, 12, 27, 18, 0);

  test('signed offer and acceptance verify across two device identities', () async {
    final aliceVault = DeviceIdentityVault(MemorySecureValueStore());
    final bobVault = DeviceIdentityVault(MemorySecureValueStore());
    final alice = await aliceVault.getOrCreate(deviceId: aliceDeviceId);
    final bob = await bobVault.getOrCreate(deviceId: bobDeviceId);

    final offer = await DeviceEnrollmentProtocol.createOffer(
      vault: aliceVault,
      inviter: alice,
      workspaceId: 'workspace-family-test',
      invitationId: 'invite-once-001',
      now: fixedNow,
    );
    expect(await DeviceEnrollmentProtocol.verifyOffer(offer, now: fixedNow), isTrue);

    final decodedOffer = DeviceEnrollmentOffer.decode(offer.encode());
    final acceptance = await DeviceEnrollmentProtocol.createAcceptance(
      vault: bobVault,
      acceptingDevice: bob,
      offer: decodedOffer,
      now: fixedNow.add(const Duration(seconds: 30)),
    );
    expect(
      await DeviceEnrollmentProtocol.verifyAcceptance(
        offer: decodedOffer,
        acceptance: DeviceEnrollmentAcceptance.decode(acceptance.encode()),
        now: fixedNow.add(const Duration(seconds: 45)),
      ),
      isTrue,
    );
  });

  test('offer tampering and expired offers are rejected', () async {
    final vault = DeviceIdentityVault(MemorySecureValueStore());
    final identity = await vault.getOrCreate(deviceId: aliceDeviceId);
    final offer = await DeviceEnrollmentProtocol.createOffer(
      vault: vault,
      inviter: identity,
      workspaceId: 'workspace-family-test',
      invitationId: 'invite-once-002',
      now: fixedNow,
    );

    final tampered = DeviceEnrollmentOffer(
      version: offer.version,
      workspaceId: 'attacker-workspace',
      invitationId: offer.invitationId,
      inviterDeviceId: offer.inviterDeviceId,
      inviterEncryptionPublicKey: offer.inviterEncryptionPublicKey,
      inviterSigningPublicKey: offer.inviterSigningPublicKey,
      challenge: offer.challenge,
      createdAtEpochMs: offer.createdAtEpochMs,
      expiresAtEpochMs: offer.expiresAtEpochMs,
      signature: offer.signature,
    );
    expect(await DeviceEnrollmentProtocol.verifyOffer(tampered, now: fixedNow), isFalse);
    expect(
      await DeviceEnrollmentProtocol.verifyOffer(
        offer,
        now: fixedNow.add(const Duration(minutes: 11)),
      ),
      isFalse,
    );
    expect(
      () => DeviceEnrollmentOffer.decode('{invalid'),
      throwsFormatException,
    );
  });

  test('acceptance cannot be moved to another invitation or device', () async {
    final aliceVault = DeviceIdentityVault(MemorySecureValueStore());
    final bobVault = DeviceIdentityVault(MemorySecureValueStore());
    final alice = await aliceVault.getOrCreate(deviceId: aliceDeviceId);
    final bob = await bobVault.getOrCreate(deviceId: bobDeviceId);
    final offer = await DeviceEnrollmentProtocol.createOffer(
      vault: aliceVault,
      inviter: alice,
      workspaceId: 'workspace-family-test',
      invitationId: 'invite-once-003',
      now: fixedNow,
    );
    final acceptance = await DeviceEnrollmentProtocol.createAcceptance(
      vault: bobVault,
      acceptingDevice: bob,
      offer: offer,
      now: fixedNow.add(const Duration(seconds: 5)),
    );

    final moved = DeviceEnrollmentAcceptance(
      version: acceptance.version,
      workspaceId: acceptance.workspaceId,
      invitationId: 'different-invitation',
      offerDigest: acceptance.offerDigest,
      acceptingDeviceId: acceptance.acceptingDeviceId,
      acceptingEncryptionPublicKey: acceptance.acceptingEncryptionPublicKey,
      acceptingSigningPublicKey: acceptance.acceptingSigningPublicKey,
      acceptedAtEpochMs: acceptance.acceptedAtEpochMs,
      signature: acceptance.signature,
    );
    expect(
      await DeviceEnrollmentProtocol.verifyAcceptance(
        offer: offer,
        acceptance: moved,
        now: fixedNow.add(const Duration(seconds: 10)),
      ),
      isFalse,
    );
  });

  test('pairing fingerprint is identical regardless of device ordering', () async {
    final aliceVault = DeviceIdentityVault(MemorySecureValueStore());
    final bobVault = DeviceIdentityVault(MemorySecureValueStore());
    final alice = await aliceVault.getOrCreate(deviceId: aliceDeviceId);
    final bob = await bobVault.getOrCreate(deviceId: bobDeviceId);

    final first = await DeviceEnrollmentProtocol.pairingFingerprint(
      workspaceId: 'workspace-family-test',
      invitationId: 'invite-fingerprint',
      first: alice,
      second: bob,
    );
    final reversed = await DeviceEnrollmentProtocol.pairingFingerprint(
      workspaceId: 'workspace-family-test',
      invitationId: 'invite-fingerprint',
      first: bob,
      second: alice,
    );
    expect(first, reversed);
    expect(first, hasLength(20));
  });
}
