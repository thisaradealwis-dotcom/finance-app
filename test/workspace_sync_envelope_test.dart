import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:finance_app/security/workspace_sync_envelope.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final key = List<int>.generate(32, (index) => index + 1);
  final payload = utf8.encode(
    '{"type":"transaction_upsert","record_id":"synthetic-001","amount_cents":125000}',
  );

  test('workspace change encrypts, serialises and decrypts', () async {
    final envelope = await WorkspaceSyncEnvelope.encrypt(
      workspaceId: 'family-demo',
      changeId: 'device-a:000001',
      sequence: 1,
      createdAtEpochMs: 1800000000000,
      workspaceKey: key,
      payload: payload,
    );

    final encoded = envelope.toJson();
    expect(encoded.toString(), isNot(contains('125000')));

    final restored = WorkspaceSyncEnvelope.fromJson(encoded);
    expect(
      await restored.decrypt(
        workspaceKey: key,
        expectedWorkspaceId: 'family-demo',
      ),
      payload,
    );
  });

  test('a different workspace is rejected before decryption', () async {
    final envelope = await WorkspaceSyncEnvelope.encrypt(
      workspaceId: 'family-demo',
      changeId: 'device-a:000002',
      sequence: 2,
      createdAtEpochMs: 1800000000001,
      workspaceKey: key,
      payload: payload,
    );

    await expectLater(
      envelope.decrypt(
        workspaceKey: key,
        expectedWorkspaceId: 'private-user-b',
      ),
      throwsFormatException,
    );
  });

  test('wrong workspace key cannot decrypt a change', () async {
    final envelope = await WorkspaceSyncEnvelope.encrypt(
      workspaceId: 'family-demo',
      changeId: 'device-a:000003',
      sequence: 3,
      createdAtEpochMs: 1800000000002,
      workspaceKey: key,
      payload: payload,
    );

    await expectLater(
      envelope.decrypt(workspaceKey: List<int>.filled(32, 99)),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });

  test('tampering with authenticated sequence is rejected', () async {
    final envelope = await WorkspaceSyncEnvelope.encrypt(
      workspaceId: 'family-demo',
      changeId: 'device-a:000004',
      sequence: 4,
      createdAtEpochMs: 1800000000003,
      workspaceKey: key,
      payload: payload,
    );
    final tampered = WorkspaceSyncEnvelope.fromJson({
      ...envelope.toJson(),
      'sequence': 5,
    });

    await expectLater(
      tampered.decrypt(workspaceKey: key),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });

  test('malformed metadata and oversized payload are rejected', () async {
    await expectLater(
      WorkspaceSyncEnvelope.encrypt(
        workspaceId: 'bad id',
        changeId: 'change-1',
        sequence: 1,
        createdAtEpochMs: 1800000000000,
        workspaceKey: key,
        payload: payload,
      ),
      throwsArgumentError,
    );
    await expectLater(
      WorkspaceSyncEnvelope.encrypt(
        workspaceId: 'family-demo',
        changeId: 'change-2',
        sequence: 1,
        createdAtEpochMs: 1800000000000,
        workspaceKey: key,
        payload: List<int>.filled(
          WorkspaceSyncEnvelope.maxPayloadBytes + 1,
          1,
        ),
      ),
      throwsArgumentError,
    );
  });

  test('invalid envelope version and empty ciphertext are rejected', () {
    expect(
      () => WorkspaceSyncEnvelope.fromJson({
        'version': 99,
        'workspace_id': 'family-demo',
        'change_id': 'change-1',
        'sequence': 1,
        'created_at_epoch_ms': 1800000000000,
        'nonce': '',
        'cipher_text': '',
        'mac': '',
      }),
      throwsFormatException,
    );
    expect(
      () => WorkspaceSyncEnvelope.fromJson({
        'version': 1,
        'workspace_id': 'family-demo',
        'change_id': 'change-1',
        'sequence': 1,
        'created_at_epoch_ms': 1800000000000,
        'nonce': base64Encode(List<int>.filled(12, 0)),
        'cipher_text': '',
        'mac': base64Encode(List<int>.filled(16, 0)),
      }),
      throwsFormatException,
    );
  });
}
