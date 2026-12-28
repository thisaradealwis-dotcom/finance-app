import 'package:finance_app/security/device_key_vault.dart';
import 'package:finance_app/workspace/device_identity_vault.dart';
import 'package:finance_app/workspace/workspace_delta_journal.dart';
import 'package:finance_app/workspace/workspace_delta_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class MemorySecureValueStore implements SecureValueStore {
  final Map<String, String> values = {};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  late Database db;
  late WorkspaceDeltaJournal journal;
  late DeviceIdentityVault localVault;
  late DeviceIdentityVault remoteVault;
  late DeviceIdentity localIdentity;
  late DeviceIdentity remoteIdentity;
  const workspace = 'family-1';
  const localDevice = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const remoteDevice = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  final key = List<int>.filled(32, 7);

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await WorkspaceDeltaJournal.ensureSchema(db);
    journal = WorkspaceDeltaJournal(db);
    localVault = DeviceIdentityVault(MemorySecureValueStore());
    remoteVault = DeviceIdentityVault(MemorySecureValueStore());
    localIdentity = await localVault.getOrCreate(deviceId: localDevice);
    remoteIdentity = await remoteVault.getOrCreate(deviceId: remoteDevice);
  });
  tearDown(() => db.close());

  Future<WorkspaceDeltaEnvelope> envelope({
    String device = localDevice,
    String change = 'change-1',
    String record = 'record-1',
    int clock = 1,
  }) {
    final isLocal = device == localDevice;
    final identity = isLocal ? localIdentity : remoteIdentity;
    final vault = isLocal ? localVault : remoteVault;
    return WorkspaceDeltaEnvelope.encrypt(
      workspaceId: workspace, deviceId: device, changeId: change,
      recordId: record, lamportClock: clock, keyVersion: 1,
      createdAtEpochMs: 1800000000000, workspaceKey: key, payload: [1, 2, 3],
      signingVault: vault, senderIdentity: identity,
    );
  }

  test('outbox is append-only, deduplicates identical changes and rejects ID reuse', () async {
    final item = await envelope();
    expect(await journal.enqueueOutgoing(
      envelope: item, activeWorkspaceId: workspace, localDeviceId: localDevice,
      expectedLocalSigningPublicKey: localIdentity.signingPublicKey,
    ), isTrue);
    expect(await journal.enqueueOutgoing(
      envelope: item, activeWorkspaceId: workspace, localDeviceId: localDevice,
      expectedLocalSigningPublicKey: localIdentity.signingPublicKey,
    ), isFalse);
    final conflicting = await envelope(change: 'change-1', clock: 2);
    await expectLater(
      journal.enqueueOutgoing(
        envelope: conflicting, activeWorkspaceId: workspace, localDeviceId: localDevice,
        expectedLocalSigningPublicKey: localIdentity.signingPublicKey,
      ),
      throwsStateError,
    );
    expect(await journal.pendingOutgoing(workspaceId: workspace), hasLength(1));
  });

  test('outgoing delta must belong to active workspace and local signing identity', () async {
    final wrongWorkspace = await WorkspaceDeltaEnvelope.encrypt(
      workspaceId: 'another', deviceId: localDevice, changeId: 'c2',
      recordId: 'r2', lamportClock: 2, keyVersion: 1,
      createdAtEpochMs: 1800000000000, workspaceKey: key, payload: [2],
      signingVault: localVault, senderIdentity: localIdentity,
    );
    await expectLater(
      journal.enqueueOutgoing(
        envelope: wrongWorkspace, activeWorkspaceId: workspace, localDeviceId: localDevice,
        expectedLocalSigningPublicKey: localIdentity.signingPublicKey,
      ),
      throwsStateError,
    );
    final remote = await envelope(device: remoteDevice, change: 'c3');
    await expectLater(
      journal.enqueueOutgoing(
        envelope: remote, activeWorkspaceId: workspace, localDeviceId: localDevice,
        expectedLocalSigningPublicKey: localIdentity.signingPublicKey,
      ),
      throwsStateError,
    );
  });

  test('upload receipt marks a delta once and preserves history', () async {
    final item = await envelope();
    await journal.enqueueOutgoing(
      envelope: item, activeWorkspaceId: workspace, localDeviceId: localDevice,
      expectedLocalSigningPublicKey: localIdentity.signingPublicKey,
    );
    await journal.markUploaded(
      workspaceId: workspace, changeId: item.changeId, uploadedAtEpochMs: 1800000000100,
    );
    expect(await journal.pendingOutgoing(workspaceId: workspace), isEmpty);
    await journal.markUploaded(
      workspaceId: workspace, changeId: item.changeId, uploadedAtEpochMs: 1800000000200,
    );
    expect(await db.query('workspace_delta_outbox'), hasLength(1));
  });

  test('inbox deduplicates signed changes and records applied state', () async {
    final incoming = await envelope(device: remoteDevice, change: 'remote-change');
    expect(await journal.enqueueIncoming(
      envelope: incoming, activeWorkspaceId: workspace, receivedAtEpochMs: 1800000000100,
      trustedSenderSigningPublicKey: remoteIdentity.signingPublicKey,
    ), isTrue);
    expect(await journal.enqueueIncoming(
      envelope: incoming, activeWorkspaceId: workspace, receivedAtEpochMs: 1800000000200,
      trustedSenderSigningPublicKey: remoteIdentity.signingPublicKey,
    ), isFalse);
    await journal.markIncomingApplied(
      workspaceId: workspace, changeId: incoming.changeId, appliedAtEpochMs: 1800000000300,
    );
    expect((await db.query('workspace_delta_inbox')).single['applied_at'], 1800000000300);
    await expectLater(
      journal.markIncomingApplied(
        workspaceId: workspace, changeId: incoming.changeId, appliedAtEpochMs: 1800000000400,
      ),
      throwsStateError,
    );
  });

  test('untrusted sender signature is rejected before inbox persistence', () async {
    final incoming = await envelope(device: remoteDevice, change: 'untrusted');
    await expectLater(
      journal.enqueueIncoming(
        envelope: incoming, activeWorkspaceId: workspace,
        receivedAtEpochMs: 1800000000100,
        trustedSenderSigningPublicKey: localIdentity.signingPublicKey,
      ),
      throwsStateError,
    );
    expect(await db.query('workspace_delta_inbox'), isEmpty);
  });

  test('losing encrypted versions are retained in conflict history', () async {
    final losing = await envelope(device: remoteDevice, change: 'conflict-change', clock: 5);
    await journal.retainConflict(
      losingEnvelope: losing, activeWorkspaceId: workspace,
      retainedAtEpochMs: 1800000000500, reason: 'Concurrent offline edit lost LWW comparison',
      trustedSenderSigningPublicKey: remoteIdentity.signingPublicKey,
    );
    final rows = await journal.conflicts(workspaceId: workspace, recordId: 'record-1');
    expect(rows, hasLength(1));
    expect(rows.single['encrypted_envelope'], losing.encode());
    expect(rows.single['reason'], contains('offline edit'));
  });
}
