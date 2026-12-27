import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:finance_app/security/device_key_vault.dart';
import 'package:finance_app/workspace/device_identity_vault.dart';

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

  test('device identity is stable and public export contains no private seeds', () async {
    final storage = MemorySecureValueStore();
    final vault = DeviceIdentityVault(storage);

    final first = await vault.getOrCreate(deviceId: aliceDeviceId);
    final second = await vault.getOrCreate(deviceId: aliceDeviceId);

    expect(first.deviceId, aliceDeviceId);
    expect(first.encryptionPublicKey, hasLength(greaterThan(20)));
    expect(first.signingPublicKey, hasLength(greaterThan(20)));
    expect(second.encryptionPublicKey, first.encryptionPublicKey);
    expect(second.signingPublicKey, first.signingPublicKey);
    expect(first.keyVersion, 1);
    expect(first.keyProtection, 'platform_secure_storage_unverified');

    final publicJson = jsonEncode(first.toPublicJson());
    expect(publicJson, contains('X25519'));
    expect(publicJson, contains('Ed25519'));
    expect(publicJson, isNot(contains('private_seed')));
    expect(publicJson, isNot(contains('private_key')));
  });

  test('device identity refuses a different device ID and malformed stored state', () async {
    final storage = MemorySecureValueStore();
    final vault = DeviceIdentityVault(storage);
    await vault.getOrCreate(deviceId: aliceDeviceId);

    await expectLater(
      vault.getOrCreate(deviceId: bobDeviceId),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      vault.getOrCreate(deviceId: 'not-a-uuid'),
      throwsA(isA<ArgumentError>()),
    );

    storage.values['finance.device_identity.v1'] = '{broken-json';
    await expectLater(
      vault.getOrCreate(deviceId: aliceDeviceId),
      throwsA(isA<StateError>()),
    );
    expect(storage.values['finance.device_identity.v1'], '{broken-json');
  });

  test('two devices derive the same context-bound X25519 wrapping key', () async {
    final aliceStorage = MemorySecureValueStore();
    final bobStorage = MemorySecureValueStore();
    final aliceVault = DeviceIdentityVault(aliceStorage);
    final bobVault = DeviceIdentityVault(bobStorage);
    final alice = await aliceVault.getOrCreate(deviceId: aliceDeviceId);
    final bob = await bobVault.getOrCreate(deviceId: bobDeviceId);

    final aliceKey = await aliceVault.deriveWorkspaceWrappingKey(
      deviceId: aliceDeviceId,
      remoteEncryptionPublicKey: bob.encryptionPublicKey,
      workspaceId: 'workspace-test-001',
      invitationId: 'invite-test-001',
    );
    final bobKey = await bobVault.deriveWorkspaceWrappingKey(
      deviceId: bobDeviceId,
      remoteEncryptionPublicKey: alice.encryptionPublicKey,
      workspaceId: 'workspace-test-001',
      invitationId: 'invite-test-001',
    );
    expect(aliceKey, bobKey);
    expect(aliceKey, hasLength(32));

    final otherWorkspaceKey = await aliceVault.deriveWorkspaceWrappingKey(
      deviceId: aliceDeviceId,
      remoteEncryptionPublicKey: bob.encryptionPublicKey,
      workspaceId: 'workspace-test-002',
      invitationId: 'invite-test-001',
    );
    final otherInvitationKey = await aliceVault.deriveWorkspaceWrappingKey(
      deviceId: aliceDeviceId,
      remoteEncryptionPublicKey: bob.encryptionPublicKey,
      workspaceId: 'workspace-test-001',
      invitationId: 'invite-test-002',
    );
    expect(otherWorkspaceKey, isNot(aliceKey));
    expect(otherInvitationKey, isNot(aliceKey));
  });

  test('Ed25519 signatures verify and reject modified messages', () async {
    final storage = MemorySecureValueStore();
    final vault = DeviceIdentityVault(storage);
    final identity = await vault.getOrCreate(deviceId: aliceDeviceId);
    final message = utf8.encode('finance-app device challenge v1');
    final signature = await vault.sign(
      deviceId: aliceDeviceId,
      message: message,
    );

    expect(await DeviceIdentityVault.verifySignature(
      signingPublicKey: identity.signingPublicKey,
      message: message,
      signatureBytes: signature,
    ), isTrue);
    expect(await DeviceIdentityVault.verifySignature(
      signingPublicKey: identity.signingPublicKey,
      message: utf8.encode('modified challenge'),
      signatureBytes: signature,
    ), isFalse);
  });

  test('stored public-key substitution is detected and never repaired silently', () async {
    final storage = MemorySecureValueStore();
    final vault = DeviceIdentityVault(storage);
    await vault.getOrCreate(deviceId: aliceDeviceId);

    final original = storage.values['finance.device_identity.v1']!;
    final record = Map<String, Object?>.from(jsonDecode(original) as Map);
    record['x25519_public_key'] = base64Encode(List<int>.filled(32, 9));
    final tampered = jsonEncode(record);
    storage.values['finance.device_identity.v1'] = tampered;

    await expectLater(
      vault.getOrCreate(deviceId: aliceDeviceId),
      throwsA(isA<StateError>()),
    );
    expect(storage.values['finance.device_identity.v1'], tampered);
  });

  test('signing is bound to the enrolled device ID', () async {
    final storage = MemorySecureValueStore();
    final vault = DeviceIdentityVault(storage);
    await vault.getOrCreate(deviceId: aliceDeviceId);

    await expectLater(
      vault.sign(deviceId: bobDeviceId, message: utf8.encode('challenge')),
      throwsA(isA<StateError>()),
    );
  });

  test('signature verification rejects malformed public keys and signatures', () async {
    await expectLater(
      DeviceIdentityVault.verifySignature(
        signingPublicKey: base64Encode([1, 2, 3]),
        message: utf8.encode('challenge'),
        signatureBytes: List<int>.filled(64, 0),
      ),
      throwsA(isA<FormatException>()),
    );

    final storage = MemorySecureValueStore();
    final vault = DeviceIdentityVault(storage);
    final identity = await vault.getOrCreate(deviceId: aliceDeviceId);
    await expectLater(
      DeviceIdentityVault.verifySignature(
        signingPublicKey: identity.signingPublicKey,
        message: utf8.encode('challenge'),
        signatureBytes: [1, 2, 3],
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('wrapping-key derivation refuses an unregistered local device', () async {
    final vault = DeviceIdentityVault(MemorySecureValueStore());
    await expectLater(
      vault.deriveWorkspaceWrappingKey(
        deviceId: aliceDeviceId,
        remoteEncryptionPublicKey: base64Encode(List<int>.filled(32, 7)),
        workspaceId: 'workspace-test-001',
        invitationId: 'invite-test-001',
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('workspace wrapping rejects malformed remote public keys', () async {
    final storage = MemorySecureValueStore();
    final vault = DeviceIdentityVault(storage);
    await vault.getOrCreate(deviceId: aliceDeviceId);

    await expectLater(
      vault.deriveWorkspaceWrappingKey(
        deviceId: aliceDeviceId,
        remoteEncryptionPublicKey: base64Encode([1, 2, 3]),
        workspaceId: 'workspace-test-001',
        invitationId: 'invite-test-001',
      ),
      throwsA(isA<FormatException>()),
    );
  });
}
