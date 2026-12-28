import 'dart:convert';

import 'package:finance_app/workspace/workspace_delta_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final key = List<int>.generate(32, (i) => (i * 13 + 5) % 256);

  test('encrypted delta round-trips and names immutable device-clock object', () async {
    final envelope = await WorkspaceDeltaEnvelope.encrypt(
      workspaceId: 'family-1', deviceId: 'device-a',
      changeId: 'change-0001', recordId: 'record-0001',
      lamportClock: 12, keyVersion: 3, createdAtEpochMs: 1800000000000,
      workspaceKey: key, payload: [1, 2, 3, 4, 5],
    );
    expect(await envelope.decrypt(
      workspaceKey: key, expectedWorkspaceId: 'family-1', expectedKeyVersion: 3,
    ), [1, 2, 3, 4, 5]);
    expect(envelope.objectName(), 'family-1/device-a_12_change-0001.enc');
    expect(envelope.encode(), isNot(contains('[1,2,3,4,5]')));
  });

  test('wrong workspace, key version and key fail closed', () async {
    final envelope = await WorkspaceDeltaEnvelope.encrypt(
      workspaceId: 'family-1', deviceId: 'device-a',
      changeId: 'change-0002', recordId: 'record-0001',
      lamportClock: 13, keyVersion: 2, createdAtEpochMs: 1800000000000,
      workspaceKey: key, payload: [9, 8, 7],
    );
    await expectLater(
      envelope.decrypt(workspaceKey: key, expectedWorkspaceId: 'family-2', expectedKeyVersion: 2),
      throwsFormatException,
    );
    await expectLater(
      envelope.decrypt(workspaceKey: key, expectedWorkspaceId: 'family-1', expectedKeyVersion: 3),
      throwsFormatException,
    );
    await expectLater(
      envelope.decrypt(workspaceKey: List<int>.filled(32, 99), expectedWorkspaceId: 'family-1', expectedKeyVersion: 2),
      throwsA(anything),
    );
  });

  test('tampering with authenticated metadata or ciphertext is rejected', () async {
    final envelope = await WorkspaceDeltaEnvelope.encrypt(
      workspaceId: 'family-1', deviceId: 'device-a',
      changeId: 'change-0003', recordId: 'record-0001',
      lamportClock: 14, keyVersion: 1, createdAtEpochMs: 1800000000000,
      workspaceKey: key, payload: [4, 4, 4],
    );
    final movedMetadata = envelope.toJson();
    movedMetadata['lamport_clock'] = 15;
    final moved = WorkspaceDeltaEnvelope.decode(jsonEncode(movedMetadata));
    await expectLater(
      moved.decrypt(workspaceKey: key, expectedWorkspaceId: 'family-1', expectedKeyVersion: 1),
      throwsA(anything),
    );
    final movedCipher = envelope.toJson();
    movedCipher['cipher_text'] = 'AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=';
    final tampered = WorkspaceDeltaEnvelope.decode(jsonEncode(movedCipher));
    await expectLater(
      tampered.decrypt(workspaceKey: key, expectedWorkspaceId: 'family-1', expectedKeyVersion: 1),
      throwsA(anything),
    );
  });

  test('decoder rejects malformed and oversized metadata', () {
    expect(() => WorkspaceDeltaEnvelope.decode('{bad json'), throwsFormatException);
    expect(() => WorkspaceDeltaEnvelope.encrypt(
      workspaceId: '../escape', deviceId: 'device-a', changeId: 'c',
      recordId: 'r', lamportClock: 1, keyVersion: 1,
      createdAtEpochMs: 1, workspaceKey: key, payload: [1],
    ), throwsArgumentError);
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
