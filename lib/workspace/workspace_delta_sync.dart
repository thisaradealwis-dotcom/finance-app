import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import 'device_identity_vault.dart';

/// Immutable, client-encrypted change record for append-only Drive transport.
class WorkspaceDeltaEnvelope {
  WorkspaceDeltaEnvelope._({
    required this.workspaceId,
    required this.deviceId,
    required this.changeId,
    required this.recordId,
    required this.lamportClock,
    required this.keyVersion,
    required this.createdAtEpochMs,
    required this.nonce,
    required this.cipherText,
    required this.mac,
    required this.senderSigningPublicKey,
    required this.signature,
  });

  static const int version = 1;
  static const int maxPayloadBytes = 1024 * 1024;
  static final AesGcm _aead = AesGcm.with256bits();

  final String workspaceId;
  final String deviceId;
  final String changeId;
  final String recordId;
  final int lamportClock;
  final int keyVersion;
  final int createdAtEpochMs;
  final List<int> nonce;
  final List<int> cipherText;
  final List<int> mac;
  final String senderSigningPublicKey;
  final String signature;

  static Future<WorkspaceDeltaEnvelope> encrypt({
    required String workspaceId,
    required String deviceId,
    required String changeId,
    required String recordId,
    required int lamportClock,
    required int keyVersion,
    required int createdAtEpochMs,
    required List<int> workspaceKey,
    required List<int> payload,
    required DeviceIdentityVault signingVault,
    required DeviceIdentity senderIdentity,
  }) async {
    _validateMetadata(workspaceId, deviceId, changeId, recordId,
        lamportClock, keyVersion, createdAtEpochMs);
    if (senderIdentity.deviceId != deviceId) {
      throw ArgumentError('Delta signing identity must match its device ID.');
    }
    _validateKey(workspaceKey);
    if (payload.isEmpty || payload.length > maxPayloadBytes ||
        payload.any((v) => v < 0 || v > 255)) {
      throw ArgumentError('Delta payload must contain 1 byte to 1 MiB.');
    }
    final nonce = List<int>.generate(12, (_) => Random.secure().nextInt(256));
    final aad = _aad(workspaceId, deviceId, changeId, recordId,
        lamportClock, keyVersion, createdAtEpochMs);
    final box = await _aead.encrypt(
      payload, secretKey: SecretKey(workspaceKey), nonce: nonce, aad: aad,
    );
    final unsigned = WorkspaceDeltaEnvelope._(
      workspaceId: workspaceId, deviceId: deviceId, changeId: changeId,
      recordId: recordId, lamportClock: lamportClock, keyVersion: keyVersion,
      createdAtEpochMs: createdAtEpochMs, nonce: List.unmodifiable(nonce),
      cipherText: List.unmodifiable(box.cipherText),
      mac: List.unmodifiable(box.mac.bytes),
      senderSigningPublicKey: senderIdentity.signingPublicKey,
      signature: '',
    );
    final signature = await signingVault.sign(
      deviceId: deviceId, message: _signatureBytes(unsigned),
    );
    return WorkspaceDeltaEnvelope._(
      workspaceId: unsigned.workspaceId, deviceId: unsigned.deviceId,
      changeId: unsigned.changeId, recordId: unsigned.recordId,
      lamportClock: unsigned.lamportClock, keyVersion: unsigned.keyVersion,
      createdAtEpochMs: unsigned.createdAtEpochMs, nonce: unsigned.nonce,
      cipherText: unsigned.cipherText, mac: unsigned.mac,
      senderSigningPublicKey: unsigned.senderSigningPublicKey,
      signature: base64Encode(signature),
    );
  }

  Future<List<int>> decrypt({
    required List<int> workspaceKey,
    required String expectedWorkspaceId,
    required int expectedKeyVersion,
    required String expectedSenderSigningPublicKey,
  }) async {
    _validateKey(workspaceKey);
    _validateMetadata(workspaceId, deviceId, changeId, recordId,
        lamportClock, keyVersion, createdAtEpochMs);
    if (workspaceId != expectedWorkspaceId || keyVersion != expectedKeyVersion) {
      throw const FormatException('Delta workspace or key version does not match.');
    }
    if (nonce.length != 12 || mac.length != 16 || cipherText.isEmpty ||
        cipherText.length > maxPayloadBytes) {
      throw const FormatException('Delta cryptographic fields are invalid.');
    }
    if (senderSigningPublicKey != expectedSenderSigningPublicKey ||
        !await verifySignature(expectedSenderSigningPublicKey)) {
      throw const FormatException('Delta sender signature is invalid or untrusted.');
    }
    return _aead.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
      secretKey: SecretKey(workspaceKey),
      aad: _aad(workspaceId, deviceId, changeId, recordId,
          lamportClock, keyVersion, createdAtEpochMs),
    );
  }

  Map<String, Object?> toJson() => {
    'version': version, 'workspace_id': workspaceId, 'device_id': deviceId,
    'change_id': changeId, 'record_id': recordId, 'lamport_clock': lamportClock,
    'key_version': keyVersion, 'created_at_epoch_ms': createdAtEpochMs,
    'nonce': base64Encode(nonce), 'cipher_text': base64Encode(cipherText),
    'mac': base64Encode(mac),
    'sender_signing_public_key': senderSigningPublicKey,
    'signature': signature,
  };

  String encode() => jsonEncode(toJson());

  factory WorkspaceDeltaEnvelope.decode(String encoded) {
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! Map) throw const FormatException();
      final map = Map<String, Object?>.from(decoded);
      if (map['version'] != version ||
          map['workspace_id'] is! String || map['device_id'] is! String ||
          map['change_id'] is! String || map['record_id'] is! String ||
          map['lamport_clock'] is! int || map['key_version'] is! int ||
          map['created_at_epoch_ms'] is! int ||
          map['sender_signing_public_key'] is! String || map['signature'] is! String) {
        throw const FormatException('Delta metadata is malformed.');
      }
      final workspaceId = map['workspace_id'] as String;
      final deviceId = map['device_id'] as String;
      final changeId = map['change_id'] as String;
      final recordId = map['record_id'] as String;
      final clock = map['lamport_clock'] as int;
      final keyVersion = map['key_version'] as int;
      final created = map['created_at_epoch_ms'] as int;
      _validateMetadata(workspaceId, deviceId, changeId, recordId,
          clock, keyVersion, created);
      final nonce = _decode(map['nonce'], 12, 'nonce');
      final cipher = _decode(map['cipher_text'], maxPayloadBytes, 'ciphertext');
      final mac = _decode(map['mac'], 16, 'authentication tag');
      final senderSigningPublicKey = map['sender_signing_public_key'] as String;
      final signature = map['signature'] as String;
      if (nonce.length != 12 || cipher.isEmpty || mac.length != 16) {
        throw const FormatException('Delta cryptographic fields are malformed.');
      }
      return WorkspaceDeltaEnvelope._(
        workspaceId: workspaceId, deviceId: deviceId, changeId: changeId,
        recordId: recordId, lamportClock: clock, keyVersion: keyVersion,
        createdAtEpochMs: created, nonce: List.unmodifiable(nonce),
        cipherText: List.unmodifiable(cipher), mac: List.unmodifiable(mac),
        senderSigningPublicKey: senderSigningPublicKey, signature: signature,
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Malformed workspace delta envelope.');
    }
  }

  Future<bool> verifySignature(String trustedSigningPublicKey) async {
    if (senderSigningPublicKey != trustedSigningPublicKey) return false;
    try {
      if (base64Decode(senderSigningPublicKey).length != 32 ||
          base64Decode(signature).length != 64) return false;
      return await DeviceIdentityVault.verifySignature(
        signingPublicKey: trustedSigningPublicKey,
        message: _signatureBytes(this),
        signatureBytes: base64Decode(signature),
      );
    } catch (_) {
      return false;
    }
  }

  static List<int> _signatureBytes(WorkspaceDeltaEnvelope envelope) =>
      utf8.encode(jsonEncode({
        'version': version,
        'workspace_id': envelope.workspaceId,
        'device_id': envelope.deviceId,
        'change_id': envelope.changeId,
        'record_id': envelope.recordId,
        'lamport_clock': envelope.lamportClock,
        'key_version': envelope.keyVersion,
        'created_at_epoch_ms': envelope.createdAtEpochMs,
        'nonce': base64Encode(envelope.nonce),
        'cipher_text': base64Encode(envelope.cipherText),
        'mac': base64Encode(envelope.mac),
        'sender_signing_public_key': envelope.senderSigningPublicKey,
      }));

  String objectName() =>
      '${workspaceId}/${deviceId}_${lamportClock}_${changeId}.enc';

  static List<int> _aad(String workspaceId, String deviceId, String changeId,
      String recordId, int clock, int keyVersion, int created) =>
      utf8.encode(jsonEncode({
        'version': version, 'workspace_id': workspaceId, 'device_id': deviceId,
        'change_id': changeId, 'record_id': recordId, 'lamport_clock': clock,
        'key_version': keyVersion, 'created_at_epoch_ms': created,
      }));

  static List<int> _decode(Object? value, int max, String label) {
    if (value is! String || value.length > ((max + 2) ~/ 3) * 4 + 4) {
      throw FormatException('Delta $label is invalid or oversized.');
    }
    try {
      return base64Decode(value);
    } on FormatException {
      throw FormatException('Delta $label is not valid base64.');
    }
  }

  static void _validateMetadata(String workspaceId, String deviceId,
      String changeId, String recordId, int clock, int keyVersion, int created) {
    final safeId = RegExp(r'^[A-Za-z0-9._:-]{1,128}$');
    if (!safeId.hasMatch(workspaceId) || !safeId.hasMatch(deviceId) ||
        !safeId.hasMatch(changeId) || !safeId.hasMatch(recordId) ||
        clock < 1 || keyVersion < 1 || created < 1) {
      throw ArgumentError('Workspace delta metadata is invalid.');
    }
  }

  static void _validateKey(List<int> key) {
    if (key.length != 32 || key.any((v) => v < 0 || v > 255)) {
      throw ArgumentError('Workspace delta key must be 256 bits.');
    }
  }
}

/// Deterministic conflict order. The losing version is retained as an audit
/// record; callers must persist it rather than discard it.
class WorkspaceDeltaVersion {
  const WorkspaceDeltaVersion({
    required this.recordId,
    required this.deviceId,
    required this.lamportClock,
    required this.changeId,
    required this.payload,
  });

  final String recordId;
  final String deviceId;
  final int lamportClock;
  final String changeId;
  final List<int> payload;
}

class WorkspaceConflictResolution {
  const WorkspaceConflictResolution({
    required this.winner,
    required this.losingVersion,
  });

  final WorkspaceDeltaVersion winner;
  final WorkspaceDeltaVersion losingVersion;
}

class WorkspaceConflictResolver {
  WorkspaceConflictResolver._();

  static WorkspaceConflictResolution resolve(
    WorkspaceDeltaVersion local,
    WorkspaceDeltaVersion incoming,
  ) {
    if (local.recordId != incoming.recordId) {
      throw ArgumentError('Only versions of the same record can be compared.');
    }
    if (local.lamportClock < 1 || incoming.lamportClock < 1 ||
        local.deviceId.isEmpty || incoming.deviceId.isEmpty ||
        local.changeId.isEmpty || incoming.changeId.isEmpty) {
      throw ArgumentError('Delta version metadata is invalid.');
    }
    if (local.lamportClock == incoming.lamportClock &&
        local.deviceId == incoming.deviceId &&
        local.changeId == incoming.changeId) {
      final samePayload = local.payload.length == incoming.payload.length &&
          List<int>.generate(local.payload.length, (i) => local.payload[i] ^ incoming.payload[i])
              .every((difference) => difference == 0);
      if (!samePayload) {
        throw StateError('A device reused an immutable change ID with different payload.');
      }
    }
    final clockOrder = local.lamportClock.compareTo(incoming.lamportClock);
    final deviceOrder = local.deviceId.compareTo(incoming.deviceId);
    final changeOrder = local.changeId.compareTo(incoming.changeId);
    final incomingWins = clockOrder < 0 ||
        (clockOrder == 0 && deviceOrder < 0) ||
        (clockOrder == 0 && deviceOrder == 0 && changeOrder < 0);
    return incomingWins
        ? WorkspaceConflictResolution(winner: incoming, losingVersion: local)
        : WorkspaceConflictResolution(winner: local, losingVersion: incoming);
  }
}
