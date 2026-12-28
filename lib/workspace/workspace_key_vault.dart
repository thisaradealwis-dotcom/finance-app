import 'dart:convert';

import '../security/device_key_vault.dart';

/// Stores workspace encryption keys in the platform secure-value store.
///
/// Keys are immutable by (workspace ID, version). Rotation adds a new version
/// and changes the active pointer; old versions remain available to decrypt
/// historical records until a separately designed, verified retirement flow.
class WorkspaceKeyVault {
  WorkspaceKeyVault(this._storage);

  final SecureValueStore _storage;

  static const _prefix = 'finance.workspace_key.v1';

  String _keyName(String workspaceId, int version) =>
      '$_prefix.$workspaceId.$version';
  String _activeName(String workspaceId) => '$_prefix.$workspaceId.active';

  Future<void> storeKey({
    required String workspaceId,
    required int version,
    required List<int> key,
  }) async {
    _validateWorkspace(workspaceId);
    if (version < 1 || key.length != 32) {
      throw ArgumentError('A positive key version and 256-bit key are required.');
    }
    final name = _keyName(workspaceId, version);
    if (await _storage.read(name) != null) {
      throw StateError('Workspace key version already exists; keys are immutable.');
    }
    await _storage.write(name, base64Encode(key));
  }

  Future<List<int>> readKey({
    required String workspaceId,
    required int version,
  }) async {
    _validateWorkspace(workspaceId);
    if (version < 1) throw ArgumentError.value(version, 'version');
    final encoded = await _storage.read(_keyName(workspaceId, version));
    if (encoded == null) throw StateError('Workspace key version is not installed.');
    try {
      final key = base64Decode(encoded);
      if (key.length != 32) throw const FormatException();
      return key;
    } on FormatException {
      throw StateError('Stored workspace key is malformed; refusing to use it.');
    }
  }

  Future<void> activateVersion({
    required String workspaceId,
    required int version,
    required Set<String> expectedDeviceIds,
    required Set<String> acknowledgedDeviceIds,
  }) async {
    // A key may become active only after every non-revoked member device has
    // acknowledged receipt. The caller must derive expectedDeviceIds from the
    // authoritative membership/device state inside its enrollment/rotation flow.
    if (expectedDeviceIds.any((id) => id.trim().isEmpty) ||
        acknowledgedDeviceIds.any((id) => id.trim().isEmpty) ||
        !acknowledgedDeviceIds.containsAll(expectedDeviceIds) ||
        acknowledgedDeviceIds.length != expectedDeviceIds.length) {
      throw StateError('Workspace key cannot be activated before all remaining devices acknowledge it.');
    }
    final current = await activeVersion(workspaceId);
    if (current != null && version < current) {
      throw StateError('Workspace-key activation cannot roll back to an older version.');
    }
    await readKey(workspaceId: workspaceId, version: version);
    await _storage.write(_activeName(workspaceId), version.toString());
  }

  Future<int?> activeVersion(String workspaceId) async {
    _validateWorkspace(workspaceId);
    final raw = await _storage.read(_activeName(workspaceId));
    if (raw == null) return null;
    final version = int.tryParse(raw);
    if (version == null || version < 1) {
      throw StateError('Stored active workspace-key version is invalid.');
    }
    // Do not trust an active pointer whose key is missing or corrupt.
    await readKey(workspaceId: workspaceId, version: version);
    return version;
  }

  /// Installs and activates a strictly newer key version.
  /// The caller must distribute it to all remaining members before activation
  /// in a real multi-device rotation workflow.
  Future<void> rotate({
    required String workspaceId,
    required int newVersion,
    required List<int> newKey,
    required Set<String> expectedDeviceIds,
    required Set<String> acknowledgedDeviceIds,
  }) async {
    final current = await activeVersion(workspaceId);
    if (current != null && newVersion <= current) {
      throw StateError('Workspace-key rotation must increase the key version.');
    }
    // Install first; if acknowledgement validation fails the new key remains
    // inactive and can be safely retried after missing devices acknowledge.
    final existing = await _storage.read(_keyName(workspaceId, newVersion));
    if (existing == null) {
      await storeKey(workspaceId: workspaceId, version: newVersion, key: newKey);
    } else {
      final installed = await readKey(workspaceId: workspaceId, version: newVersion);
      if (!_constantTimeEquals(installed, newKey)) {
        throw StateError('A different key is already installed for this version.');
      }
    }
    await activateVersion(
      workspaceId: workspaceId,
      version: newVersion,
      expectedDeviceIds: expectedDeviceIds,
      acknowledgedDeviceIds: acknowledgedDeviceIds,
    );
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }

  static void _validateWorkspace(String value) {
    if (value.trim().isEmpty || value.length > 128) {
      throw ArgumentError('A valid workspace ID is required.');
    }
  }
}
