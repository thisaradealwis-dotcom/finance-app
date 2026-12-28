import 'dart:convert';

import 'package:finance_app/security/device_key_vault.dart';
import 'package:finance_app/workspace/device_identity_vault.dart';
import 'package:finance_app/workspace/workspace_delta_sync.dart';
import 'package:flutter_test/flutter_test.dart';

class MemorySecureValueStore implements SecureValueStore {
  final Map<String, String> values = {};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  const localDevice = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const remoteDevice = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  final key = List<int>.generate(32, (i) => (i * 13 + 5) % 256);
  late DeviceIdentityVault localVault;
  late DeviceIdentityVault remoteVault;
  late DeviceIdentity localIdentity;
  late DeviceIdentity remoteIdentity;

  setUp(() async {
    localVault = DeviceIdentityVault(MemorySecureValueStore());
    remoteVault = DeviceIdentityVault(MemorySecureValueStore());
    localIdentity = await localVault.getOrCreate(deviceId: localDevice);
    remoteIdentity = await remoteVault.getOrCreate(deviceId: remoteDevice);
  });

  Future<WorkspaceDeltaEnvelope> envelope({
    String device = localDevice,
    String change = 'change-0001',
    String record = 'record-0001',
    int clock = 1,
    String workspace = 'family-1',
  }) {
    final isLocal = device == localDevice;
    final identity = isLocal ? localIdentity : remoteIdentity;
    final vault = isLocal ? localVault : remoteVault;
    return WorkspaceDeltaEnvelope.encrypt(
      workspaceId: workspace, deviceId: device,
      changeId: change, recordId: record,
      lamportClock: clock, keyVersion: 3, createdAtEpochMs: 1800000000000,
      workspaceKey: key, payload: [1, 2, 3, 4, 5],
      signingVault: vault, senderIdentity: identity,
    );
  }

  test('signed encrypted delta round-trips and names immutable object', () async {
    final item = await envelope();
    final decoded = WorkspaceDeltaEnvelope.decode(item.encode());
    expect(await decoded.verifySignature(localIdentity.signingPublicKey), isTrue);
    expect(await decoded.decrypt(
      workspaceKey: key, expectedWorkspaceId: 'family-1',
      expectedKeyVersion: 3,
      expectedSenderSigningPublicKey: localIdentity.signingPublicKey,
    ), [1, 2, 3, 4, 5]);
    expect(decoded.objectName(),
      'family-1/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa_1_change-0001.enc');
    expect(decoded.encode(), isNot(contains('[1,2,3,4,5]')));
  });

  test('wrong workspace, key version, key or trusted signer fail closed', () async {
    final item = await envelope();
    await expectLater(
      item.decrypt(workspaceKey: key, expectedWorkspaceId: 'family-2',
        expectedKeyVersion: 3,
        expectedSenderSigningPublicKey: localIdentity.signingPublicKey),
      throwsFormatException,
    );
    await expectLater(
      item.decrypt(workspaceKey: key, expectedWorkspaceId: 'family-1',
        expectedKeyVersion: 2,
        expectedSenderSigningPublicKey: localIdentity.signingPublicKey),
      throwsFormatException,
    );
    await expectLater(
      item.decrypt(workspaceKey: List<int>.filled(32, 99),
        expectedWorkspaceId: 'family-1', expectedKeyVersion: 3,
        expectedSenderSigningPublicKey: localIdentity.signingPublicKey),
      throwsA(anything),
    );
    expect(await item.verifySignature(remoteIdentity.signingPublicKey), isFalse);
  });

  test('tampering with authenticated metadata or ciphertext is rejected', () async {
    final item = await envelope();
    final movedMetadata = item.toJson();
    movedMetadata['lamport_clock'] = 15;
    final moved = WorkspaceDeltaEnvelope.decode(jsonEncode(movedMetadata));
    await expectLater(
      moved.decrypt(workspaceKey: key, expectedWorkspaceId: 'family-1',
        expectedKeyVersion: 3,
        expectedSenderSigningPublicKey: localIdentity.signingPublicKey),
      throwsFormatException,
    );
    final movedCipher = item.toJson();
    movedCipher['cipher_text'] = 'AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=';
    final tampered = WorkspaceDeltaEnvelope.decode(jsonEncode(movedCipher));
    await expectLater(
      tampered.decrypt(workspaceKey: key, expectedWorkspaceId: 'family-1',
        expectedKeyVersion: 3,
        expectedSenderSigningPublicKey: localIdentity.signingPublicKey),
      throwsFormatException,
    );
  });

  test('decoder rejects malformed and unsafe metadata', () async {
    expect(() => WorkspaceDeltaEnvelope.decode('{bad json'), throwsFormatException);
    await expectLater(envelope(workspace: '../escape'), throwsArgumentError);
  });

  test('Lamport LWW uses device ID tie-break and retains losing version', () {
    const local = WorkspaceDeltaVersion(
      recordId: 'r1', deviceId: 'device-a', lamportClock: 8,
      changeId: 'c1', payload: [1],
    );
    const incoming = WorkspaceDeltaVersion(
      recordId: 'r1', deviceId: 'device-b', lamportClock: 8,
      changeId: 'c2', payload: [2],
    );
    final result = WorkspaceConflictResolver.resolve(local, incoming);
    expect(result.winner, incoming);
    expect(result.losingVersion, local);
  });

  test('higher Lamport clock wins regardless of device ID', () {
    const local = WorkspaceDeltaVersion(
      recordId: 'r1', deviceId: 'z-device', lamportClock: 2,
      changeId: 'c1', payload: [1],
    );
    const incoming = WorkspaceDeltaVersion(
      recordId: 'r1', deviceId: 'a-device', lamportClock: 3,
      changeId: 'c2', payload: [2],
    );
    final result = WorkspaceConflictResolver.resolve(local, incoming);
    expect(result.winner, incoming);
    expect(result.losingVersion, local);
  });


  test('same immutable change ID cannot carry conflicting payloads', () {
    const first = WorkspaceDeltaVersion(
      recordId: 'r1', deviceId: 'device-a', lamportClock: 8,
      changeId: 'same-change', payload: [1, 2],
    );
    const duplicate = WorkspaceDeltaVersion(
      recordId: 'r1', deviceId: 'device-a', lamportClock: 8,
      changeId: 'same-change', payload: [9, 9],
    );
    expect(() => WorkspaceConflictResolver.resolve(first, duplicate), throwsStateError);
  });

  test('different record IDs cannot be merged', () {
    const a = WorkspaceDeltaVersion(
      recordId: 'r1', deviceId: 'a', lamportClock: 1, changeId: 'c1', payload: [1],
    );
    const b = WorkspaceDeltaVersion(
      recordId: 'r2', deviceId: 'b', lamportClock: 2, changeId: 'c2', payload: [2],
    );
    expect(() => WorkspaceConflictResolver.resolve(a, b), throwsArgumentError);
  });
}
