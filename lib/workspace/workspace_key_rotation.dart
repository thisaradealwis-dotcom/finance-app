import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'device_identity_vault.dart';
import 'workspace_key_vault.dart';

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

  factory WorkspaceKeyRotationRecipient.fromJson(Object? value) {
    if (value is! Map) throw const FormatException('Malformed recipient.');
    final map = Map<String, Object?>.from(value);
    if (map['device_id'] is! String ||
        map['encryption_public_key'] is! String ||
        map['signing_public_key'] is! String) {
      throw const FormatException('Malformed recipient fields.');
    }
    return WorkspaceKeyRotationRecipient(
      deviceId: map['device_id'] as String,
      encryptionPublicKey: map['encryption_public_key'] as String,
      signingPublicKey: map['signing_public_key'] as String,
    );
  }
}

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

  factory WorkspaceKeyRotationManifest.decode(String encoded) {
    try {
      final value = jsonDecode(encoded);
      if (value is! Map) throw const FormatException();
      final map = Map<String, Object?>.from(value);
      final raw = map['recipients'];
      if (map['version'] is! int ||
          map['workspace_id'] is! String ||
          map['rotation_id'] is! String ||
          map['previous_key_version'] is! int ||
          map['new_key_version'] is! int ||
          map['created_at_epoch_ms'] is! int ||
          map['sender_device_id'] is! String ||
          map['sender_encryption_public_key'] is! String ||
          map['sender_signing_public_key'] is! String ||
          map['signature'] is! String ||
          raw is! List) {
        throw const FormatException();
      }
      final result = WorkspaceKeyRotationManifest(
        version: map['version'] as int,
        workspaceId: map['workspace_id'] as String,
        rotationId: map['rotation_id'] as String,
        previousKeyVersion: map['previous_key_version'] as int,
        newKeyVersion: map['new_key_version'] as int,
        createdAtEpochMs: map['created_at_epoch_ms'] as int,
        senderDeviceId: map['sender_device_id'] as String,
        senderEncryptionPublicKey: map['sender_encryption_public_key'] as String,
        senderSigningPublicKey: map['sender_signing_public_key'] as String,
        recipients: List<WorkspaceKeyRotationRecipient>.unmodifiable(
          raw.map(WorkspaceKeyRotationRecipient.fromJson),
        ),
        signature: map['signature'] as String,
      );
      WorkspaceKeyRotationProtocol.validateManifestShape(result);
      return result;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Malformed workspace-key rotation manifest.');
    }
  }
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

  factory WorkspaceRotatedKeyEnvelope.decode(String encoded) {
    try {
      final value = jsonDecode(encoded);
      if (value is! Map) throw const FormatException();
      final map = Map<String, Object?>.from(value);
      const fields = [
        'workspace_id',
        'rotation_id',
        'manifest_digest',
        'sender_device_id',
        'sender_encryption_public_key',
        'sender_signing_public_key',
        'recipient_device_id',
        'recipient_encryption_public_key',
        'recipient_signing_public_key',
        'nonce',
        'ciphertext',
        'mac',
        'signature',
      ];
      if (map['version'] is! int ||
          map['key_version'] is! int ||
          fields.any((field) => map[field] is! String)) {
        throw const FormatException();
      }
      final result = WorkspaceRotatedKeyEnvelope(
        version: map['version'] as int,
        workspaceId: map['workspace_id'] as String,
        rotationId: map['rotation_id'] as String,
        keyVersion: map['key_version'] as int,
        manifestDigest: map['manifest_digest'] as String,
        senderDeviceId: map['sender_device_id'] as String,
        senderEncryptionPublicKey: map['sender_encryption_public_key'] as String,
        senderSigningPublicKey: map['sender_signing_public_key'] as String,
        recipientDeviceId: map['recipient_device_id'] as String,
        recipientEncryptionPublicKey: map['recipient_encryption_public_key'] as String,
        recipientSigningPublicKey: map['recipient_signing_public_key'] as String,
        nonce: map['nonce'] as String,
        ciphertext: map['ciphertext'] as String,
        mac: map['mac'] as String,
        signature: map['signature'] as String,
      );
      WorkspaceKeyRotationProtocol.validateEnvelopeShape(result);
      return result;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Malformed rotated workspace-key envelope.');
    }
  }
}

class WorkspaceKeyRotationAcknowledgement {
  const WorkspaceKeyRotationAcknowledgement({
    required this.version,
    required this.workspaceId,
    required this.rotationId,
    required this.keyVersion,
    required this.manifestDigest,
    required this.envelopeDigest,
    required this.deviceId,
    required this.acknowledgedAtEpochMs,
    required this.signature,
  });

  final int version;
  final String workspaceId;
  final String rotationId;
  final int keyVersion;
  final String manifestDigest;
  final String envelopeDigest;
  final String deviceId;
  final int acknowledgedAtEpochMs;
  final String signature;

  Map<String, Object?> unsignedJson() => {
        'version': version,
        'workspace_id': workspaceId,
        'rotation_id': rotationId,
        'key_version': keyVersion,
        'manifest_digest': manifestDigest,
        'envelope_digest': envelopeDigest,
        'device_id': deviceId,
        'acknowledged_at_epoch_ms': acknowledgedAtEpochMs,
      };

  Map<String, Object?> toJson() => {...unsignedJson(), 'signature': signature};
  String encode() => jsonEncode(toJson());

  factory WorkspaceKeyRotationAcknowledgement.decode(String encoded) {
    try {
      final value = jsonDecode(encoded);
      if (value is! Map) throw const FormatException();
      final map = Map<String, Object?>.from(value);
      if (map['version'] is! int ||
          map['workspace_id'] is! String ||
          map['rotation_id'] is! String ||
          map['key_version'] is! int ||
          map['manifest_digest'] is! String ||
          map['envelope_digest'] is! String ||
          map['device_id'] is! String ||
          map['acknowledged_at_epoch_ms'] is! int ||
          map['signature'] is! String) {
        throw const FormatException();
      }
      return WorkspaceKeyRotationAcknowledgement(
        version: map['version'] as int,
        workspaceId: map['workspace_id'] as String,
        rotationId: map['rotation_id'] as String,
        keyVersion: map['key_version'] as int,
        manifestDigest: map['manifest_digest'] as String,
        envelopeDigest: map['envelope_digest'] as String,
        deviceId: map['device_id'] as String,
        acknowledgedAtEpochMs: map['acknowledged_at_epoch_ms'] as int,
        signature: map['signature'] as String,
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Malformed key-rotation acknowledgement.');
    }
  }
}

/// Signed key rotation for the exact set of non-revoked member devices.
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
    _validateManifestFields(
      workspaceId, rotationId, previousKeyVersion, newKeyVersion, recipients,
    );
    if (recipients.any((r) => r.deviceId == owner.deviceId)) {
      throw ArgumentError('Owner device must not be listed as a remote recipient.');
    }
    final sorted = [...recipients]..sort((a, b) => a.deviceId.compareTo(b.deviceId));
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

  static Future<bool> verifyManifest({
    required WorkspaceKeyRotationManifest manifest,
    required String trustedOwnerSigningPublicKey,
  }) async {
    try {
      validateManifestShape(manifest);
      if (manifest.senderSigningPublicKey != trustedOwnerSigningPublicKey) return false;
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
    if (!await verifyManifest(
          manifest: manifest,
          trustedOwnerSigningPublicKey: owner.signingPublicKey,
        ) ||
        manifest.senderDeviceId != owner.deviceId ||
        manifest.senderEncryptionPublicKey != owner.encryptionPublicKey ||
        manifest.senderSigningPublicKey != owner.signingPublicKey ||
        newWorkspaceKey.length != 32 ||
        newWorkspaceKey.any((v) => v < 0 || v > 255) ||
        !_manifestContains(manifest, recipient)) {
      throw StateError('Rotation manifest, key or recipient is invalid.');
    }
    final digest = await _manifestDigest(manifest);
    final wrappingKey = await ownerVault.deriveWorkspaceWrappingKey(
      deviceId: owner.deviceId,
      remoteEncryptionPublicKey: recipient.encryptionPublicKey,
      workspaceId: manifest.workspaceId,
      invitationId: manifest.rotationId,
    );
    final box = await _aead.encrypt(
      newWorkspaceKey,
      secretKey: SecretKey(wrappingKey),
      aad: _aad(manifest, digest, recipient),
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
      version: unsigned.version,
      workspaceId: unsigned.workspaceId,
      rotationId: unsigned.rotationId,
      keyVersion: unsigned.keyVersion,
      manifestDigest: unsigned.manifestDigest,
      senderDeviceId: unsigned.senderDeviceId,
      senderEncryptionPublicKey: unsigned.senderEncryptionPublicKey,
      senderSigningPublicKey: unsigned.senderSigningPublicKey,
      recipientDeviceId: unsigned.recipientDeviceId,
      recipientEncryptionPublicKey: unsigned.recipientEncryptionPublicKey,
      recipientSigningPublicKey: unsigned.recipientSigningPublicKey,
      nonce: unsigned.nonce,
      ciphertext: unsigned.ciphertext,
      mac: unsigned.mac,
      signature: base64Encode(signature),
    );
  }

  static Future<List<int>> unwrap({
    required DeviceIdentityVault recipientVault,
    required DeviceIdentity recipient,
    required WorkspaceKeyRotationManifest manifest,
    required WorkspaceRotatedKeyEnvelope envelope,
    required String trustedOwnerSigningPublicKey,
  }) async {
    validateEnvelopeShape(envelope);
    if (!await verifyManifest(
          manifest: manifest,
          trustedOwnerSigningPublicKey: trustedOwnerSigningPublicKey,
        ) ||
        envelope.version != protocolVersion ||
        envelope.workspaceId != manifest.workspaceId ||
        envelope.rotationId != manifest.rotationId ||
        envelope.keyVersion != manifest.newKeyVersion ||
        envelope.senderDeviceId != manifest.senderDeviceId ||
        envelope.senderEncryptionPublicKey != manifest.senderEncryptionPublicKey ||
        envelope.senderSigningPublicKey != manifest.senderSigningPublicKey ||
        envelope.recipientDeviceId != recipient.deviceId ||
        envelope.recipientEncryptionPublicKey != recipient.encryptionPublicKey ||
        envelope.recipientSigningPublicKey != recipient.signingPublicKey ||
        !_manifestContains(manifest, WorkspaceKeyRotationRecipient(
          deviceId: recipient.deviceId,
          encryptionPublicKey: recipient.encryptionPublicKey,
          signingPublicKey: recipient.signingPublicKey,
        ))) {
      throw StateError('Rotated workspace key is not addressed to this approved device.');
    }
    final digest = await _manifestDigest(manifest);
    if (digest != envelope.manifestDigest) {
      throw StateError('Rotation envelope is not bound to this manifest.');
    }
    final signatureValid = await DeviceIdentityVault.verifySignature(
      signingPublicKey: manifest.senderSigningPublicKey,
      message: utf8.encode(jsonEncode(envelope.unsignedJson())),
      signatureBytes: base64Decode(envelope.signature),
    );
    if (!signatureValid) throw StateError('Rotated workspace-key signature is invalid.');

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

  static Future<WorkspaceKeyRotationAcknowledgement> createAcknowledgement({
    required DeviceIdentityVault recipientVault,
    required WorkspaceKeyVault recipientKeyVault,
    required DeviceIdentity recipient,
    required WorkspaceKeyRotationManifest manifest,
    required WorkspaceRotatedKeyEnvelope envelope,
    required String trustedOwnerSigningPublicKey,
  }) async {
    final newWorkspaceKey = await unwrap(
      recipientVault: recipientVault,
      recipient: recipient,
      manifest: manifest,
      envelope: envelope,
      trustedOwnerSigningPublicKey: trustedOwnerSigningPublicKey,
    );
    // A device must durably install and activate the new key locally before
    // it signs an acknowledgement claiming successful receipt.
    final currentVersion = await recipientKeyVault.activeVersion(manifest.workspaceId);
    if (currentVersion == manifest.newKeyVersion) {
      final installed = await recipientKeyVault.readKey(
        workspaceId: manifest.workspaceId,
        version: manifest.newKeyVersion,
      );
      if (!_sameKey(installed, newWorkspaceKey)) {
        throw StateError('A different rotated key is already installed for this version.');
      }
    } else {
      if (currentVersion != null && currentVersion > manifest.newKeyVersion) {
        throw StateError('Rotated key import cannot roll back the active version.');
      }
      await recipientKeyVault.rotate(
        workspaceId: manifest.workspaceId,
        newVersion: manifest.newKeyVersion,
        newKey: newWorkspaceKey,
        expectedDeviceIds: const {},
        acknowledgedDeviceIds: const {},
      );
    }
    final manifestDigest = await _manifestDigest(manifest);
    final envelopeDigest = base64Encode((await _sha256.hash(
      utf8.encode(envelope.encode()),
    )).bytes);
    final unsigned = WorkspaceKeyRotationAcknowledgement(
      version: protocolVersion,
      workspaceId: manifest.workspaceId,
      rotationId: manifest.rotationId,
      keyVersion: manifest.newKeyVersion,
      manifestDigest: manifestDigest,
      envelopeDigest: envelopeDigest,
      deviceId: recipient.deviceId,
      acknowledgedAtEpochMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      signature: '',
    );
    final signature = await recipientVault.sign(
      deviceId: recipient.deviceId,
      message: utf8.encode(jsonEncode(unsigned.unsignedJson())),
    );
    return WorkspaceKeyRotationAcknowledgement(
      version: unsigned.version,
      workspaceId: unsigned.workspaceId,
      rotationId: unsigned.rotationId,
      keyVersion: unsigned.keyVersion,
      manifestDigest: unsigned.manifestDigest,
      envelopeDigest: unsigned.envelopeDigest,
      deviceId: unsigned.deviceId,
      acknowledgedAtEpochMs: unsigned.acknowledgedAtEpochMs,
      signature: base64Encode(signature),
    );
  }

  static Future<bool> verifyAcknowledgement({
    required WorkspaceKeyRotationManifest manifest,
    required WorkspaceRotatedKeyEnvelope envelope,
    required WorkspaceKeyRotationAcknowledgement acknowledgement,
    required String trustedOwnerSigningPublicKey,
  }) async {
    try {
      validateEnvelopeShape(envelope);
      if (!await verifyManifest(
            manifest: manifest,
            trustedOwnerSigningPublicKey: trustedOwnerSigningPublicKey,
          ) ||
          envelope.workspaceId != manifest.workspaceId ||
          envelope.rotationId != manifest.rotationId ||
          envelope.keyVersion != manifest.newKeyVersion ||
          envelope.senderDeviceId != manifest.senderDeviceId ||
          envelope.senderEncryptionPublicKey != manifest.senderEncryptionPublicKey ||
          envelope.senderSigningPublicKey != manifest.senderSigningPublicKey ||
          acknowledgement.version != protocolVersion ||
          acknowledgement.workspaceId != manifest.workspaceId ||
          acknowledgement.rotationId != manifest.rotationId ||
          acknowledgement.keyVersion != manifest.newKeyVersion ||
          acknowledgement.deviceId != envelope.recipientDeviceId ||
          acknowledgement.acknowledgedAtEpochMs < manifest.createdAtEpochMs) {
        return false;
      }
      final recipient = manifest.recipients.where((r) =>
        r.deviceId == acknowledgement.deviceId &&
        r.deviceId == envelope.recipientDeviceId &&
        r.encryptionPublicKey == envelope.recipientEncryptionPublicKey &&
        r.signingPublicKey == envelope.recipientSigningPublicKey);
      if (recipient.length != 1) return false;
      final senderSignatureValid = await DeviceIdentityVault.verifySignature(
        signingPublicKey: manifest.senderSigningPublicKey,
        message: utf8.encode(jsonEncode(envelope.unsignedJson())),
        signatureBytes: base64Decode(envelope.signature),
      );
      if (!senderSignatureValid) return false;
      final manifestDigest = await _manifestDigest(manifest);
      final envelopeDigest = base64Encode((await _sha256.hash(
        utf8.encode(envelope.encode()),
      )).bytes);
      if (acknowledgement.manifestDigest != manifestDigest ||
          acknowledgement.envelopeDigest != envelopeDigest) {
        return false;
      }
      return await DeviceIdentityVault.verifySignature(
        signingPublicKey: recipient.single.signingPublicKey,
        message: utf8.encode(jsonEncode(acknowledgement.unsignedJson())),
        signatureBytes: base64Decode(acknowledgement.signature),
      );
    } catch (_) {
      return false;
    }
  }

  static Future<void> activateAfterAcknowledgements({
    required WorkspaceKeyVault keyVault,
    required WorkspaceKeyRotationManifest manifest,
    required Map<String, WorkspaceRotatedKeyEnvelope> envelopesByDevice,
    required Map<String, WorkspaceKeyRotationAcknowledgement> acknowledgementsByDevice,
    required String trustedOwnerSigningPublicKey,
  }) async {
    if (!await verifyManifest(
      manifest: manifest,
      trustedOwnerSigningPublicKey: trustedOwnerSigningPublicKey,
    )) {
      throw StateError('Cannot activate a key from an invalid rotation manifest.');
    }
    final expected = manifest.recipients.map((r) => r.deviceId).toSet();
    if (envelopesByDevice.keys.toSet().length != expected.length ||
        acknowledgementsByDevice.keys.toSet().length != expected.length ||
        !envelopesByDevice.keys.toSet().containsAll(expected) ||
        !acknowledgementsByDevice.keys.toSet().containsAll(expected)) {
      throw StateError('Every remaining device must have one envelope and one acknowledgement.');
    }
    for (final deviceId in expected) {
      final envelope = envelopesByDevice[deviceId]!;
      final acknowledgement = acknowledgementsByDevice[deviceId]!;
      if (envelope.recipientDeviceId != deviceId ||
          acknowledgement.deviceId != deviceId ||
          !await verifyAcknowledgement(
            manifest: manifest,
            envelope: envelope,
            acknowledgement: acknowledgement,
            trustedOwnerSigningPublicKey: trustedOwnerSigningPublicKey,
          )) {
        throw StateError('A remaining device has not validly acknowledged the new key.');
      }
    }
    await keyVault.activateVersion(
      workspaceId: manifest.workspaceId,
      version: manifest.newKeyVersion,
      expectedDeviceIds: expected,
      acknowledgedDeviceIds: acknowledgementsByDevice.keys.toSet(),
    );
  }

  static void validateManifestShape(WorkspaceKeyRotationManifest manifest) {
    _validateManifestFields(
      manifest.workspaceId,
      manifest.rotationId,
      manifest.previousKeyVersion,
      manifest.newKeyVersion,
      manifest.recipients,
    );
    if (manifest.version != protocolVersion ||
        manifest.createdAtEpochMs < 1 ||
        !_safeId.hasMatch(manifest.senderDeviceId) ||
        !_validPublicKey(manifest.senderEncryptionPublicKey) ||
        !_validPublicKey(manifest.senderSigningPublicKey)) {
      throw const FormatException('Rotation manifest metadata is invalid.');
    }
    final sorted = [...manifest.recipients]
      ..sort((a, b) => a.deviceId.compareTo(b.deviceId));
    if (manifest.recipients.any((r) => r.deviceId == manifest.senderDeviceId) ||
        jsonEncode(sorted.map((r) => r.toJson()).toList()) !=
            jsonEncode(manifest.recipients.map((r) => r.toJson()).toList())) {
      throw const FormatException('Rotation recipient list is invalid.');
    }
    _decodeLength(manifest.signature, 64, 'manifest signature');
  }

  static void validateEnvelopeShape(WorkspaceRotatedKeyEnvelope envelope) {
    if (envelope.version != protocolVersion ||
        envelope.keyVersion < 2 ||
        !_safeId.hasMatch(envelope.workspaceId) ||
        !_safeId.hasMatch(envelope.rotationId) ||
        !_safeId.hasMatch(envelope.senderDeviceId) ||
        !_safeId.hasMatch(envelope.recipientDeviceId) ||
        !_validPublicKey(envelope.senderEncryptionPublicKey) ||
        !_validPublicKey(envelope.senderSigningPublicKey) ||
        !_validPublicKey(envelope.recipientEncryptionPublicKey) ||
        !_validPublicKey(envelope.recipientSigningPublicKey)) {
      throw const FormatException('Rotated key envelope metadata is invalid.');
    }
    _decodeLength(envelope.manifestDigest, 32, 'manifest digest');
    _decodeLength(envelope.nonce, 12, 'AES-GCM nonce');
    _decodeLength(envelope.mac, 16, 'AES-GCM tag');
    _decodeLength(envelope.signature, 64, 'envelope signature');
    _decodeLength(envelope.ciphertext, 32, 'workspace-key ciphertext');
  }

  static bool _sameKey(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }

  static bool _manifestContains(
    WorkspaceKeyRotationManifest manifest,
    WorkspaceKeyRotationRecipient recipient,
  ) =>
      manifest.recipients.where((r) =>
        r.deviceId == recipient.deviceId &&
        r.encryptionPublicKey == recipient.encryptionPublicKey &&
        r.signingPublicKey == recipient.signingPublicKey).length == 1;

  static Future<String> _manifestDigest(
    WorkspaceKeyRotationManifest manifest,
  ) async =>
      base64Encode((await _sha256.hash(
        utf8.encode(jsonEncode(manifest.toJson())),
      )).bytes);

  static List<int> _aad(
    WorkspaceKeyRotationManifest manifest,
    String digest,
    WorkspaceKeyRotationRecipient recipient,
  ) =>
      utf8.encode(jsonEncode({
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
    if (!_safeId.hasMatch(workspaceId) ||
        !_safeId.hasMatch(rotationId) ||
        previousVersion < 1 ||
        newVersion != previousVersion + 1 ||
        recipients.length > 100 ||
        recipients.map((r) => r.deviceId).toSet().length != recipients.length ||
        recipients.any((r) =>
            !_safeId.hasMatch(r.deviceId) ||
            !_validPublicKey(r.encryptionPublicKey) ||
            !_validPublicKey(r.signingPublicKey))) {
      throw ArgumentError('Workspace-key rotation manifest fields are invalid.');
    }
  }

  static void _decodeLength(String value, int expected, String label) {
    try {
      if (base64Decode(value).length != expected) throw const FormatException();
    } catch (_) {
      throw FormatException('$label is malformed.');
    }
  }

  static bool _validPublicKey(String value) {
    try {
      return base64Decode(value).length == 32;
    } catch (_) {
      return false;
    }
  }

  static final RegExp _safeId = RegExp(r'^[A-Za-z0-9._:-]{1,128}$');
}
