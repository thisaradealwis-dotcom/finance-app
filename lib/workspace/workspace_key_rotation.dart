import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'device_identity_vault.dart';

class WorkspaceKeyRotationRecipient {
  const WorkspaceKeyRotationRecipient({
    required this.deviceId,
    required this.encryptionPublicKey,
    required this.signingPublicKey,
  });

  final String deviceId;
  final String encryptionPublicKey;
  final String signingPublicKey;

  Map<String, Object?> toJson() => {
    'device_id': deviceId,
    'encryption_public_key': encryptionPublicKey,
    'signing_public_key': signingPublicKey,
  };
}

/// Owner-signed statement of the new key version and the exact recipient set.
class WorkspaceKeyRotationManifest {
  const WorkspaceKeyRotationManifest({
    required this.version,
    required this.workspaceId,
    required this.rotationId,
    required this.previousKeyVersion,
    required this.newKeyVersion,
    required this.createdAtEpochMs,
    required this.senderDeviceId,
    required this.senderEncryptionPublicKey,
    required this.senderSigningPublicKey,
    required this.recipients,
    required this.signature,
  });

  final int version;
  final String workspaceId;
  final String rotationId;
  final int previousKeyVersion;
  final int newKeyVersion;
  final int createdAtEpochMs;
  final String senderDeviceId;
  final String senderEncryptionPublicKey;
  final String senderSigningPublicKey;
  final List<WorkspaceKeyRotationRecipient> recipients;
  final String signature;

  Map<String, Object?> unsignedJson() => {
    'version': version,
    'workspace_id': workspaceId,
    'rotation_id': rotationId,
    'previous_key_version': previousKeyVersion,
    'new_key_version': newKeyVersion,
    'created_at_epoch_ms': createdAtEpochMs,
    'sender_device_id': senderDeviceId,
    'sender_encryption_public_key': senderEncryptionPublicKey,
    'sender_signing_public_key': senderSigningPublicKey,
    'recipients': recipients.map((r) => r.toJson()).toList(),
  };

  Map<String, Object?> toJson() => {...unsignedJson(), 'signature': signature};
  String encode() => jsonEncode(toJson());
}

class WorkspaceRotatedKeyEnvelope {
  const WorkspaceRotatedKeyEnvelope({
    required this.version,
    required this.workspaceId,
    required this.rotationId,
    required this.keyVersion,
    required this.manifestDigest,
    required this.senderDeviceId,
    required this.senderEncryptionPublicKey,
    required this.senderSigningPublicKey,
    required this.recipientDeviceId,
    required this.recipientEncryptionPublicKey,
    required this.recipientSigningPublicKey,
    required this.nonce,
    required this.ciphertext,
    required this.mac,
    required this.signature,
  });

  final int version;
  final String workspaceId;
  final String rotationId;
  final int keyVersion;
  final String manifestDigest;
  final String senderDeviceId;
  final String senderEncryptionPublicKey;
  final String senderSigningPublicKey;
  final String recipientDeviceId;
  final String recipientEncryptionPublicKey;
  final String recipientSigningPublicKey;
  final String nonce;
  final String ciphertext;
  final String mac;
  final String signature;

  Map<String, Object?> unsignedJson() => {
    'version': version,
    'workspace_id': workspaceId,
    'rotation_id': rotationId,
    'key_version': keyVersion,
    'manifest_digest': manifestDigest,
    'sender_device_id': senderDeviceId,
    'sender_encryption_public_key': senderEncryptionPublicKey,
    'sender_signing_public_key': senderSigningPublicKey,
    'recipient_device_id': recipientDeviceId,
    'recipient_encryption_public_key': recipientEncryptionPublicKey,
    'recipient_signing_public_key': recipientSigningPublicKey,
    'nonce': nonce,
    'ciphertext': ciphertext,
    'mac': mac,
  };

  Map<String, Object?> toJson() => {...unsignedJson(), 'signature': signature};
  String encode() => jsonEncode(toJson());
}

/// Re-wraps a new workspace key for the non-revoked recipient set.
///
/// The manifest is signed by the current owner device. Removed devices must be
/// excluded from recipients and must not receive envelopes for the new key.
class WorkspaceKeyRotationProtocol {
  WorkspaceKeyRotationProtocol._();

  static const int protocolVersion = 1;
  static final AesGcm _aead = AesGcm.with256bits();
  static final Sha256 _sha256 = Sha256();

  static Future<WorkspaceKeyRotationManifest> createManifest({
    required DeviceIdentityVault ownerVault,
    required DeviceIdentity owner,
    required String workspaceId,
    required String rotationId,
    required int previousKeyVersion,
    required int newKeyVersion,
    required List<WorkspaceKeyRotationRecipient> recipients,
    DateTime? now,
  }) async {
    _validateManifestFields(workspaceId, rotationId, previousKeyVersion,
        newKeyVersion, recipients);
    final sorted = [...recipients]
      ..sort((a, b) => a.deviceId.compareTo(b.deviceId));
    if (sorted.any((r) => r.deviceId == owner.deviceId)) {
      throw ArgumentError('Owner device is not a remote rotation recipient.');
    }
    final unsigned = WorkspaceKeyRotationManifest(
      version: protocolVersion,
      workspaceId: workspaceId,
      rotationId: rotationId,
      previousKeyVersion: previousKeyVersion,
      newKeyVersion: newKeyVersion,
      createdAtEpochMs: (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch,
      senderDeviceId: owner.deviceId,
      senderEncryptionPublicKey: owner.encryptionPublicKey,
      senderSigningPublicKey: owner.signingPublicKey,
      recipients: List.unmodifiable(sorted),
      signature: '',
    );
    final signature = await ownerVault.sign(
      deviceId: owner.deviceId,
      message: utf8.encode(jsonEncode(unsigned.unsignedJson())),
    );
    return WorkspaceKeyRotationManifest(
      version: unsigned.version,
      workspaceId: unsigned.workspaceId,
      rotationId: unsigned.rotationId,
      previousKeyVersion: unsigned.previousKeyVersion,
      newKeyVersion: unsigned.newKeyVersion,
      createdAtEpochMs: unsigned.createdAtEpochMs,
      senderDeviceId: unsigned.senderDeviceId,
      senderEncryptionPublicKey: unsigned.senderEncryptionPublicKey,
      senderSigningPublicKey: unsigned.senderSigningPublicKey,
      recipients: unsigned.recipients,
      signature: base64Encode(signature),
    );
  }

  static Future<bool> verifyManifest(WorkspaceKeyRotationManifest manifest) async {
    try {
      _validateManifestFields(manifest.workspaceId, manifest.rotationId,
          manifest.previousKeyVersion, manifest.newKeyVersion, manifest.recipients);
      if (manifest.version != protocolVersion || manifest.createdAtEpochMs < 1 ||
          manifest.recipients.any((r) => r.deviceId == manifest.senderDeviceId)) {
        return false;
      }
      final sorted = [...manifest.recipients]
        ..sort((a, b) => a.deviceId.compareTo(b.deviceId));
      if (jsonEncode(sorted.map((r) => r.toJson()).toList()) !=
          jsonEncode(manifest.recipients.map((r) => r.toJson()).toList())) {
        return false;
      }
      return await DeviceIdentityVault.verifySignature(
        signingPublicKey: manifest.senderSigningPublicKey,
        message: utf8.encode(jsonEncode(manifest.unsignedJson())),
        signatureBytes: base64Decode(manifest.signature),
      );
    } catch (_) {
      return false;
    }
  }

  static Future<WorkspaceRotatedKeyEnvelope> wrapForRecipient({
    required DeviceIdentityVault ownerVault,
    required DeviceIdentity owner,
    required WorkspaceKeyRotationManifest manifest,
    required WorkspaceKeyRotationRecipient recipient,
    required List<int> newWorkspaceKey,
  }) async {
    if (!await verifyManifest(manifest) ||
        manifest.senderDeviceId != owner.deviceId ||
        manifest.senderEncryptionPublicKey != owner.encryptionPublicKey ||
        manifest.senderSigningPublicKey != owner.signingPublicKey ||
        newWorkspaceKey.length != 32 ||
        !_manifestContains(manifest, recipient)) {
      throw StateError('Rotation manifest or recipient is invalid.');
    }
    final digest = await _manifestDigest(manifest);
    final wrappingKey = await ownerVault.deriveWorkspaceWrappingKey(
      deviceId: owner.deviceId,
      remoteEncryptionPublicKey: recipient.encryptionPublicKey,
      workspaceId: manifest.workspaceId,
      invitationId: manifest.rotationId,
    );
    final aad = _aad(manifest, digest, recipient);
    final box = await _aead.encrypt(
      newWorkspaceKey, secretKey: SecretKey(wrappingKey), aad: aad,
    );
    final unsigned = WorkspaceRotatedKeyEnvelope(
      version: protocolVersion,
      workspaceId: manifest.workspaceId,
      rotationId: manifest.rotationId,
      keyVersion: manifest.newKeyVersion,
      manifestDigest: digest,
      senderDeviceId: owner.deviceId,
      senderEncryptionPublicKey: owner.encryptionPublicKey,
      senderSigningPublicKey: owner.signingPublicKey,
      recipientDeviceId: recipient.deviceId,
      recipientEncryptionPublicKey: recipient.encryptionPublicKey,
      recipientSigningPublicKey: recipient.signingPublicKey,
      nonce: base64Encode(box.nonce),
      ciphertext: base64Encode(box.cipherText),
      mac: base64Encode(box.mac.bytes),
      signature: '',
    );
    final signature = await ownerVault.sign(
      deviceId: owner.deviceId,
      message: utf8.encode(jsonEncode(unsigned.unsignedJson())),
    );
    return WorkspaceRotatedKeyEnvelope(
      version: unsigned.version, workspaceId: unsigned.workspaceId,
      rotationId: unsigned.rotationId, keyVersion: unsigned.keyVersion,
      manifestDigest: unsigned.manifestDigest, senderDeviceId: unsigned.senderDeviceId,
      senderEncryptionPublicKey: unsigned.senderEncryptionPublicKey,
      senderSigningPublicKey: unsigned.senderSigningPublicKey,
      recipientDeviceId: unsigned.recipientDeviceId,
      recipientEncryptionPublicKey: unsigned.recipientEncryptionPublicKey,
      recipientSigningPublicKey: unsigned.recipientSigningPublicKey,
      nonce: unsigned.nonce, ciphertext: unsigned.ciphertext, mac: unsigned.mac,
      signature: base64Encode(signature),
    );
  }

  static Future<List<int>> unwrap({
    required DeviceIdentityVault recipientVault,
    required DeviceIdentity recipient,
    required WorkspaceKeyRotationManifest manifest,
    required WorkspaceRotatedKeyEnvelope envelope,
  }) async {
    if (!await verifyManifest(manifest) ||
        envelope.version != protocolVersion ||
        envelope.workspaceId != manifest.workspaceId ||
        envelope.rotationId != manifest.rotationId ||
        envelope.keyVersion != manifest.newKeyVersion ||
        envelope.senderDeviceId != manifest.senderDeviceId ||
        envelope.senderEncryptionPublicKey != manifest.senderEncryptionPublicKey ||
        envelope.senderSigningPublicKey != manifest.senderSigningPublicKey ||
        envelope.recipientDeviceId != recipient.deviceId ||
        envelope.recipientEncryptionPublicKey != recipient.encryptionPublicKey ||
        envelope.recipientSigningPublicKey != recipient.signingPublicKey) {
      throw StateError('Rotated workspace key is not addressed to this approved device.');
    }
    final recipientEntry = manifest.recipients.where((r) =>
      r.deviceId == recipient.deviceId &&
      r.encryptionPublicKey == recipient.encryptionPublicKey &&
      r.signingPublicKey == recipient.signingPublicKey);
    if (recipientEntry.length != 1) {
      throw StateError('This device is not in the signed rotation recipient list.');
    }
    final digest = await _manifestDigest(manifest);
    if (digest != envelope.manifestDigest) {
      throw StateError('Rotation envelope is not bound to this manifest.');
    }
    if (!await DeviceIdentityVault.verifySignature(
      signingPublicKey: envelope.senderSigningPublicKey,
      message: utf8.encode(jsonEncode(envelope.unsignedJson())),
      signatureBytes: base64Decode(envelope.signature),
    )) {
      throw StateError('Rotated workspace-key signature is invalid.');
    }
    final wrappingKey = await recipientVault.deriveWorkspaceWrappingKey(
      deviceId: recipient.deviceId,
      remoteEncryptionPublicKey: envelope.senderEncryptionPublicKey,
      workspaceId: manifest.workspaceId,
      invitationId: manifest.rotationId,
    );
    try {
      final clear = await _aead.decrypt(
        SecretBox(
          base64Decode(envelope.ciphertext),
          nonce: base64Decode(envelope.nonce),
          mac: Mac(base64Decode(envelope.mac)),
        ),
        secretKey: SecretKey(wrappingKey),
        aad: _aad(manifest, digest, WorkspaceKeyRotationRecipient(
          deviceId: recipient.deviceId,
          encryptionPublicKey: recipient.encryptionPublicKey,
          signingPublicKey: recipient.signingPublicKey,
        )),
      );
      if (clear.length != 32) throw const FormatException('Workspace key must be 256 bits.');
      return clear;
    } on SecretBoxAuthenticationError {
      throw StateError('Rotated workspace-key authentication failed.');
    }
  }

  static bool _manifestContains(
    WorkspaceKeyRotationManifest manifest,
    WorkspaceKeyRotationRecipient recipient,
  ) => manifest.recipients.where((r) =>
    r.deviceId == recipient.deviceId &&
    r.encryptionPublicKey == recipient.encryptionPublicKey &&
    r.signingPublicKey == recipient.signingPublicKey).length == 1;

  static Future<String> _manifestDigest(WorkspaceKeyRotationManifest manifest) async =>
      base64Encode((await _sha256.hash(
        utf8.encode(jsonEncode(manifest.toJson())),
      )).bytes);

  static List<int> _aad(
    WorkspaceKeyRotationManifest manifest,
    String digest,
    WorkspaceKeyRotationRecipient recipient,
  ) => utf8.encode(jsonEncode({
    'protocol': 'finance-app/workspace-key-rotation/v1',
    'workspace_id': manifest.workspaceId,
    'rotation_id': manifest.rotationId,
    'key_version': manifest.newKeyVersion,
    'manifest_digest': digest,
    'sender_device_id': manifest.senderDeviceId,
    'sender_encryption_public_key': manifest.senderEncryptionPublicKey,
    'sender_signing_public_key': manifest.senderSigningPublicKey,
    'recipient_device_id': recipient.deviceId,
    'recipient_encryption_public_key': recipient.encryptionPublicKey,
    'recipient_signing_public_key': recipient.signingPublicKey,
  }));

  static void _validateManifestFields(
    String workspaceId,
    String rotationId,
    int previousVersion,
    int newVersion,
    List<WorkspaceKeyRotationRecipient> recipients,
  ) {
    final safe = RegExp(r'^[A-Za-z0-9._:-]{1,128}$');
    if (!safe.hasMatch(workspaceId) || !safe.hasMatch(rotationId) ||
        previousVersion < 1 || newVersion != previousVersion + 1 ||
        recipients.length > 100 ||
        recipients.map((r) => r.deviceId).toSet().length != recipients.length ||
        recipients.any((r) => !safe.hasMatch(r.deviceId) ||
          !_validPublicKey(r.encryptionPublicKey) || !_validPublicKey(r.signingPublicKey))) {
      throw ArgumentError('Workspace-key rotation manifest fields are invalid.');
    }
  }

  static bool _validPublicKey(String value) {
    try { return base64Decode(value).length == 32; } catch (_) { return false; }
  }
}
