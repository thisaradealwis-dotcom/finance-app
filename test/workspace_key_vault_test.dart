import 'package:finance_app/security/device_key_vault.dart';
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
  late MemorySecureValueStore storage;
  late WorkspaceKeyVault vault;

  setUp(() {
    storage = MemorySecureValueStore();
    vault = WorkspaceKeyVault(storage);
  });

  test('stores and reads a 256-bit key without exposing it in metadata', () async {
    final key = List<int>.generate(32, (i) => (i * 11 + 3) % 256);
    await vault.storeKey(workspaceId: 'family-1', version: 1, key: key);
    expect(await vault.readKey(workspaceId: 'family-1', version: 1), key);
    expect(await vault.activeVersion('family-1'), isNull);
    expect(storage.values.keys, contains('finance.workspace_key.v1.family-1.1'));
  });

  test('key versions are immutable and cannot be overwritten', () async {
    await vault.storeKey(
      workspaceId: 'family-1', version: 1, key: List<int>.filled(32, 1));
    await expectLater(
      vault.storeKey(
        workspaceId: 'family-1', version: 1, key: List<int>.filled(32, 2)),
      throwsStateError,
    );
    expect(await vault.readKey(workspaceId: 'family-1', version: 1),
        List<int>.filled(32, 1));
  });

  test('rotation installs a newer key and activates it', () async {
    await vault.rotate(
      workspaceId: 'family-1', newVersion: 1, newKey: List<int>.filled(32, 1), expectedDeviceIds: {'owner', 'member'}, acknowledgedDeviceIds: {'owner', 'member'});
    await vault.rotate(
      workspaceId: 'family-1', newVersion: 2, newKey: List<int>.filled(32, 2), expectedDeviceIds: {'owner', 'member'}, acknowledgedDeviceIds: {'owner', 'member'});
    expect(await vault.activeVersion('family-1'), 2);
    expect(await vault.readKey(workspaceId: 'family-1', version: 1),
        List<int>.filled(32, 1));
    expect(await vault.readKey(workspaceId: 'family-1', version: 2),
        List<int>.filled(32, 2));
  });

  test('rejects rollback, missing keys and invalid key sizes', () async {
    await vault.rotate(
      workspaceId: 'family-1', newVersion: 2, newKey: List<int>.filled(32, 2), expectedDeviceIds: {'owner'}, acknowledgedDeviceIds: {'owner'});
    await expectLater(
      vault.rotate(
        workspaceId: 'family-1', newVersion: 1, newKey: List<int>.filled(32, 1), expectedDeviceIds: {'owner'}, acknowledgedDeviceIds: {'owner'}),
      throwsStateError,
    );
    await expectLater(
      vault.readKey(workspaceId: 'family-1', version: 99),
      throwsStateError,
    );
    await expectLater(
      vault.storeKey(workspaceId: 'family-1', version: 3, key: [1, 2]),
      throwsArgumentError,
    );
  });


  test('does not activate a rotated key until every remaining device acknowledges', () async {
    await vault.rotate(
      workspaceId: 'family-1', newVersion: 1, newKey: List<int>.filled(32, 1),
      expectedDeviceIds: {'owner'}, acknowledgedDeviceIds: {'owner'},
    );
    await expectLater(
      vault.rotate(
        workspaceId: 'family-1', newVersion: 2, newKey: List<int>.filled(32, 2),
        expectedDeviceIds: {'owner', 'member'}, acknowledgedDeviceIds: {'owner'},
      ),
      throwsStateError,
    );
    expect(await vault.activeVersion('family-1'), 1);
    expect(await vault.readKey(workspaceId: 'family-1', version: 2), List<int>.filled(32, 2));
    await vault.rotate(
      workspaceId: 'family-1', newVersion: 2, newKey: List<int>.filled(32, 2),
      expectedDeviceIds: {'owner', 'member'}, acknowledgedDeviceIds: {'owner', 'member'},
    );
    expect(await vault.activeVersion('family-1'), 2);
  });


  test('direct activation cannot roll back to an older installed key', () async {
    await vault.rotate(
      workspaceId: 'family-1', newVersion: 1, newKey: List<int>.filled(32, 1),
      expectedDeviceIds: {'owner'}, acknowledgedDeviceIds: {'owner'},
    );
    await vault.storeKey(
      workspaceId: 'family-1', version: 2, key: List<int>.filled(32, 2),
    );
    await vault.activateVersion(
      workspaceId: 'family-1', version: 2,
      expectedDeviceIds: {'owner'}, acknowledgedDeviceIds: {'owner'},
    );
    await expectLater(
      vault.activateVersion(
        workspaceId: 'family-1', version: 1,
        expectedDeviceIds: {'owner'}, acknowledgedDeviceIds: {'owner'},
      ),
      throwsStateError,
    );
    expect(await vault.activeVersion('family-1'), 2);
  });

  test('detects malformed stored key and active version pointer', () async {
    storage.values['finance.workspace_key.v1.family-1.1'] = 'not-base64!';
    await expectLater(
      vault.readKey(workspaceId: 'family-1', version: 1),
      throwsStateError,
    );
    storage.values['finance.workspace_key.v1.family-1.active'] = '0';
    await expectLater(vault.activeVersion('family-1'), throwsStateError);
  });
}
