import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'device_identity_vault.dart';
import 'device_enrollment_protocol.dart';

/// Client-side encrypted copy of a workspace key, addressed to one device.
///
/// The workspace key is never serialized in plaintext. The AES-GCM key is
/// derived from an authenticated X25519 device pair and invitation context.
class WorkspaceKeyEnvelope {
  const WorkspaceKeyEnvelope({
    required this.version,
    required this.workspaceId,
    required this.invitationId,
    required this.senderDeviceId,
    required this.recipientDeviceId,
    required this.senderEncryptionPublicKey,
    required this.senderSigningPublicKey,
    required this.recipientEncryptionPublicKey,
    required this.recipientSigningPublicKey,
    required this.workspaceKeyVersion,
    required this.nonce,
    required this.ciphertext,
    required this.mac,
    required this.signature,
  });

  final int version;
  final String workspaceId;
  final String invitationId;
  final String senderDeviceId;
  final String recipientDeviceId;
  final String senderEncryptionPublicKey;
  final String senderSigningPublicKey;
  final String recipientEncryptionPublicKey;
  final String recipientSigningPublicKey;
  final int workspaceKeyVersion;
  final String nonce;
  final String ciphertext;
  final String mac;
  final String signature;

  Map<String, Object?> toJson() => {
        'version': version,
        'workspace_id': workspaceId,
        'invitation_id': invitationId,
        'sender_device_id': senderDeviceId,
        'recipient_device_id': recipientDeviceId,
        'sender_encryption_public_key': senderEncryptionPublicKey,
        'sender_signing_public_key': senderSigningPublicKey,
        'recipient_encryption_public_key': recipientEncryptionPublicKey,
        'recipient_signing_public_key': recipientSigningPublicKey,
        'workspace_key_version': workspaceKeyVersion,
        'nonce': nonce,
        'ciphertext': ciphertext,
        'mac': mac,
        'signature': signature,
      };

  String encode() => jsonEncode(toJson());

  static WorkspaceKeyEnvelope decode(String encoded) {
    try {
      final value = jsonDecode(encoded);
      if (value is! Map) throw const FormatException();
      final map = Map<String, Object?>.from(value);
      final result = WorkspaceKeyEnvelope(
        version: map['version'] as int,
        workspaceId: map['workspace_id'] as String,
        invitationId: map['invitation_id'] as String,
        senderDeviceId: map['sender_device_id'] as String,
        recipientDeviceId: map['recipient_device_id'] as String,
        senderEncryptionPublicKey: map['sender_encryption_public_key'] as String,
        senderSigningPublicKey: map['sender_signing_public_key'] as String,
        recipientEncryptionPublicKey: map['recipient_encryption_public_key'] as String,
        recipientSigningPublicKey: map['recipient_signing_public_key'] as String,
        workspaceKeyVersion: map['workspace_key_version'] as int,
        nonce: map['nonce'] as String,
        ciphertext: map['ciphertext'] as String,
        mac: map['mac'] as String,
        signature: map['signature'] as String,
      );
      WorkspaceKeyDistribution.validateEnvelopeShape(result);
      return result;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Malformed workspace-key envelope.');
    }
  }
}

/// Encrypts and authenticates a workspace key for one invited device.
///
/// Callers MUST verify the signed invitation and acceptance, compare the
/// pairing fingerprint out of band, and obtain explicit owner approval before
/// calling [wrap]. This class does not grant membership or Drive access.
class WorkspaceKeyDistribution {
  WorkspaceKeyDistribution._();

  static const int envelopeVersion = 1;
  static final AesGcm _aead = AesGcm.with256bits();

  static Future<WorkspaceKeyEnvelope> wrap({
    required DeviceIdentityVault senderVault,
    required DeviceIdentity sender,
    required DeviceIdentity recipient,
    required String workspaceId,
    required String invitationId,
    required int workspaceKeyVersion,
    required List<int> workspaceKey,
    required DeviceEnrollmentOffer offer,
    required DeviceEnrollmentAcceptance acceptance,
    required String confirmedPairingFingerprint,
  }) async {
    _validateContext(workspaceId, invitationId, workspaceKeyVersion, workspaceKey);
    final acceptanceValid = await DeviceEnrollmentProtocol.verifyAcceptance(
      offer: offer,
      acceptance: acceptance,
    );
    if (!acceptanceValid ||
        offer.workspaceId != workspaceId ||
        offer.invitationId != invitationId ||
        offer.inviterDeviceId != sender.deviceId ||
        offer.inviterEncryptionPublicKey != sender.encryptionPublicKey ||
        offer.inviterSigningPublicKey != sender.signingPublicKey ||
        acceptance.acceptingDeviceId != recipient.deviceId ||
        acceptance.acceptingEncryptionPublicKey != recipient.encryptionPublicKey ||
        acceptance.acceptingSigningPublicKey != recipient.signingPublicKey ||
        !await _fingerprintMatches(
          workspaceId: workspaceId,
          invitationId: invitationId,
          first: sender,
          second: recipient,
          confirmed: confirmedPairingFingerprint,
        )) {
      throw StateError(
        'Verified device acceptance and explicit owner fingerprint approval are required.',
      );
    }
    if (sender.deviceId == recipient.deviceId) {
      throw ArgumentError('Workspace key must be wrapped for a different device.');
    }
    final wrappingKey = await senderVault.deriveWorkspaceWrappingKey(
      deviceId: sender.deviceId,
      remoteEncryptionPublicKey: recipient.encryptionPublicKey,
      workspaceId: workspaceId,
      invitationId: invitationId,
    );
    final aad = _aad(
      workspaceId: workspaceId,
      invitationId: invitationId,
      senderDeviceId: sender.deviceId,
      recipientDeviceId: recipient.deviceId,
      senderEncryptionPublicKey: sender.encryptionPublicKey,
      senderSigningPublicKey: sender.signingPublicKey,
      recipientEncryptionPublicKey: recipient.encryptionPublicKey,
      recipientSigningPublicKey: recipient.signingPublicKey,
      workspaceKeyVersion: workspaceKeyVersion,
    );
    final box = await _aead.encrypt(
      workspaceKey,
      secretKey: SecretKey(wrappingKey),
      aad: aad,
    );
    final unsigned = WorkspaceKeyEnvelope(
      version: envelopeVersion,
      workspaceId: workspaceId,
      invitationId: invitationId,
      senderDeviceId: sender.deviceId,
      recipientDeviceId: recipient.deviceId,
      senderEncryptionPublicKey: sender.encryptionPublicKey,
      senderSigningPublicKey: sender.signingPublicKey,
      recipientEncryptionPublicKey: recipient.encryptionPublicKey,
      recipientSigningPublicKey: recipient.signingPublicKey,
      workspaceKeyVersion: workspaceKeyVersion,
      nonce: base64Encode(box.nonce),
      ciphertext: base64Encode(box.cipherText),
      mac: base64Encode(box.mac.bytes),
      signature: '',
    );
    final signature = await senderVault.sign(
      deviceId: sender.deviceId,
      message: _signatureBytes(unsigned),
    );
    return WorkspaceKeyEnvelope(
      version: unsigned.version,
      workspaceId: unsigned.workspaceId,
      invitationId: unsigned.invitationId,
      senderDeviceId: unsigned.senderDeviceId,
      recipientDeviceId: unsigned.recipientDeviceId,
      senderEncryptionPublicKey: unsigned.senderEncryptionPublicKey,
      senderSigningPublicKey: unsigned.senderSigningPublicKey,
      recipientEncryptionPublicKey: unsigned.recipientEncryptionPublicKey,
      recipientSigningPublicKey: unsigned.recipientSigningPublicKey,
      workspaceKeyVersion: unsigned.workspaceKeyVersion,
      nonce: unsigned.nonce,
      ciphertext: unsigned.ciphertext,
      mac: unsigned.mac,
      signature: base64Encode(signature),
    );
  }

  static Future<List<int>> unwrap({
    required DeviceIdentityVault recipientVault,
    required DeviceIdentity recipient,
    required WorkspaceKeyEnvelope envelope,
    required DeviceEnrollmentOffer offer,
    required DeviceEnrollmentAcceptance acceptance,
    required String confirmedPairingFingerprint,
  }) async {
    final acceptanceValid = await DeviceEnrollmentProtocol.verifyAcceptance(
      offer: offer,
      acceptance: acceptance,
    );
    if (!acceptanceValid ||
        offer.workspaceId != envelope.workspaceId ||
        offer.invitationId != envelope.invitationId ||
        offer.inviterDeviceId != envelope.senderDeviceId ||
        offer.inviterEncryptionPublicKey != envelope.senderEncryptionPublicKey ||
        offer.inviterSigningPublicKey != envelope.senderSigningPublicKey ||
        acceptance.acceptingDeviceId != envelope.recipientDeviceId ||
        acceptance.acceptingEncryptionPublicKey != envelope.recipientEncryptionPublicKey ||
        acceptance.acceptingSigningPublicKey != envelope.recipientSigningPublicKey ||
        !await _fingerprintMatches(
          workspaceId: envelope.workspaceId,
          invitationId: envelope.invitationId,
          first: DeviceIdentity(
            deviceId: envelope.senderDeviceId,
            encryptionPublicKey: envelope.senderEncryptionPublicKey,
            signingPublicKey: envelope.senderSigningPublicKey,
            createdAtEpochMs: 1,
            keyVersion: DeviceIdentityVault.keyVersion,
            keyProtection: 'unverified',
          ),
          second: recipient,
          confirmed: confirmedPairingFingerprint,
        )) {
      throw StateError('Verified enrollment approval is required before key import.');
    }
    _validateEnvelope(envelope);
    if (envelope.recipientDeviceId != recipient.deviceId ||
        envelope.recipientEncryptionPublicKey != recipient.encryptionPublicKey ||
        envelope.recipientSigningPublicKey != recipient.signingPublicKey) {
      throw StateError('Workspace-key envelope is addressed to another device.');
    }
    final signatureValid = await DeviceIdentityVault.verifySignature(
      signingPublicKey: envelope.senderSigningPublicKey,
      message: _signatureBytes(envelope),
      signatureBytes: base64Decode(envelope.signature),
    );
    if (!signatureValid) {
      throw StateError('Workspace-key envelope sender signature is invalid.');
    }
    final wrappingKey = await recipientVault.deriveWorkspaceWrappingKey(
      deviceId: recipient.deviceId,
      remoteEncryptionPublicKey: envelope.senderEncryptionPublicKey,
      workspaceId: envelope.workspaceId,
      invitationId: envelope.invitationId,
    );
    final aad = _aad(
      workspaceId: envelope.workspaceId,
      invitationId: envelope.invitationId,
      senderDeviceId: envelope.senderDeviceId,
      recipientDeviceId: envelope.recipientDeviceId,
      senderEncryptionPublicKey: envelope.senderEncryptionPublicKey,
      senderSigningPublicKey: envelope.senderSigningPublicKey,
      recipientEncryptionPublicKey: envelope.recipientEncryptionPublicKey,
      recipientSigningPublicKey: envelope.recipientSigningPublicKey,
      workspaceKeyVersion: envelope.workspaceKeyVersion,
    );
    try {
      final clear = await _aead.decrypt(
        SecretBox(
          base64Decode(envelope.ciphertext),
          nonce: base64Decode(envelope.nonce),
          mac: Mac(base64Decode(envelope.mac)),
        ),
        secretKey: SecretKey(wrappingKey),
        aad: aad,
      );
      if (clear.length != 32) {
        throw const FormatException('Workspace key must be exactly 256 bits.');
      }
      return clear;
    } on SecretBoxAuthenticationError {
      throw StateError('Workspace-key envelope authentication failed.');
    }
  }

  static Future<bool> _fingerprintMatches({
    required String workspaceId,
    required String invitationId,
    required DeviceIdentity first,
    required DeviceIdentity second,
    required String confirmed,
  }) async {
    if (!RegExp(r'^[0-9A-F]{20}
        jsonEncode({
          'version': envelope.version,
          'workspace_id': envelope.workspaceId,
          'invitation_id': envelope.invitationId,
          'sender_device_id': envelope.senderDeviceId,
          'recipient_device_id': envelope.recipientDeviceId,
          'sender_encryption_public_key': envelope.senderEncryptionPublicKey,
          'sender_signing_public_key': envelope.senderSigningPublicKey,
          'recipient_encryption_public_key': envelope.recipientEncryptionPublicKey,
          'recipient_signing_public_key': envelope.recipientSigningPublicKey,
          'workspace_key_version': envelope.workspaceKeyVersion,
          'nonce': envelope.nonce,
          'ciphertext': envelope.ciphertext,
          'mac': envelope.mac,
        }),
      );

  static List<int> _aad({
    required String workspaceId,
    required String invitationId,
    required String senderDeviceId,
    required String recipientDeviceId,
    required String senderEncryptionPublicKey,
    required String senderSigningPublicKey,
    required String recipientEncryptionPublicKey,
    required String recipientSigningPublicKey,
    required int workspaceKeyVersion,
  }) =>
      utf8.encode(jsonEncode({
        'protocol': 'finance-app/workspace-key-wrap/v1',
        'workspace_id': workspaceId,
        'invitation_id': invitationId,
        'sender_device_id': senderDeviceId,
        'recipient_device_id': recipientDeviceId,
        'sender_encryption_public_key': senderEncryptionPublicKey,
        'sender_signing_public_key': senderSigningPublicKey,
        'recipient_encryption_public_key': recipientEncryptionPublicKey,
        'recipient_signing_public_key': recipientSigningPublicKey,
        'workspace_key_version': workspaceKeyVersion,
      }));

  static void _validateContext(
    String workspaceId,
    String invitationId,
    int keyVersion,
    List<int> key,
  ) {
    if (workspaceId.trim().isEmpty || workspaceId.length > 128 ||
        invitationId.trim().isEmpty || invitationId.length > 128 ||
        keyVersion < 1 || key.length != 32) {
      throw ArgumentError('Invalid workspace-key distribution context.');
    }
  }

  static void validateEnvelopeShape(WorkspaceKeyEnvelope envelope) {
    if (envelope.version != envelopeVersion ||
        envelope.workspaceId.trim().isEmpty ||
        envelope.workspaceId.length > 128 ||
        envelope.invitationId.trim().isEmpty ||
        envelope.invitationId.length > 128 ||
        envelope.senderDeviceId.trim().isEmpty ||
        envelope.senderDeviceId.length > 128 ||
        envelope.recipientDeviceId.trim().isEmpty ||
        envelope.recipientDeviceId.length > 128 ||
        envelope.workspaceKeyVersion < 1) {
      throw const FormatException('Invalid workspace-key envelope metadata.');
    }
    _decodeLength(envelope.senderEncryptionPublicKey, 32, 'Sender X25519 key');
    _decodeLength(envelope.senderSigningPublicKey, 32, 'Sender Ed25519 key');
    _decodeLength(envelope.recipientEncryptionPublicKey, 32, 'Recipient X25519 key');
    _decodeLength(envelope.recipientSigningPublicKey, 32, 'Recipient Ed25519 key');
    _decodeLength(envelope.nonce, 12, 'AES-GCM nonce');
    _decodeLength(envelope.mac, 16, 'AES-GCM tag');
    _decodeLength(envelope.signature, 64, 'Ed25519 signature');
    _decodeLength(envelope.ciphertext, 32, 'Workspace-key ciphertext');
  }

  static void _validateEnvelope(WorkspaceKeyEnvelope envelope) {
    if (envelope.version != envelopeVersion ||
        envelope.workspaceId.trim().isEmpty ||
        envelope.invitationId.trim().isEmpty ||
        envelope.senderDeviceId.trim().isEmpty ||
        envelope.recipientDeviceId.trim().isEmpty ||
        envelope.workspaceKeyVersion < 1) {
      throw const FormatException('Invalid workspace-key envelope metadata.');
    }
    _decodeLength(envelope.senderEncryptionPublicKey, 32, 'Sender X25519 key');
    _decodeLength(envelope.senderSigningPublicKey, 32, 'Sender Ed25519 key');
    _decodeLength(envelope.recipientEncryptionPublicKey, 32, 'Recipient X25519 key');
    _decodeLength(envelope.recipientSigningPublicKey, 32, 'Recipient Ed25519 key');
    _decodeLength(envelope.nonce, 12, 'AES-GCM nonce');
    _decodeLength(envelope.mac, 16, 'AES-GCM tag');
    _decodeLength(envelope.signature, 64, 'Ed25519 signature');
    final ciphertext = base64Decode(envelope.ciphertext);
    if (ciphertext.length != 32) {
      throw const FormatException('Workspace-key ciphertext must be 32 bytes.');
    }
  }

  static void _decodeLength(String value, int expected, String label) {
    try {
      if (base64Decode(value).length != expected) throw const FormatException();
    } catch (_) {
      throw FormatException('$label has an invalid length.');
    }
  }
}
).hasMatch(confirmed)) return false;
    final expected = await DeviceEnrollmentProtocol.pairingFingerprint(
      workspaceId: workspaceId,
      invitationId: invitationId,
      first: first,
      second: second,
    );
    return expected == confirmed;
  }

  static List<int> _signatureBytes(WorkspaceKeyEnvelope envelope) => utf8.encode(
        jsonEncode({
          'version': envelope.version,
          'workspace_id': envelope.workspaceId,
          'invitation_id': envelope.invitationId,
          'sender_device_id': envelope.senderDeviceId,
          'recipient_device_id': envelope.recipientDeviceId,
          'sender_encryption_public_key': envelope.senderEncryptionPublicKey,
          'sender_signing_public_key': envelope.senderSigningPublicKey,
          'recipient_encryption_public_key': envelope.recipientEncryptionPublicKey,
          'recipient_signing_public_key': envelope.recipientSigningPublicKey,
          'workspace_key_version': envelope.workspaceKeyVersion,
          'nonce': envelope.nonce,
          'ciphertext': envelope.ciphertext,
          'mac': envelope.mac,
        }),
      );

  static List<int> _aad({
    required String workspaceId,
    required String invitationId,
    required String senderDeviceId,
    required String recipientDeviceId,
    required String senderEncryptionPublicKey,
    required String senderSigningPublicKey,
    required String recipientEncryptionPublicKey,
    required String recipientSigningPublicKey,
    required int workspaceKeyVersion,
  }) =>
      utf8.encode(jsonEncode({
        'protocol': 'finance-app/workspace-key-wrap/v1',
        'workspace_id': workspaceId,
        'invitation_id': invitationId,
        'sender_device_id': senderDeviceId,
        'recipient_device_id': recipientDeviceId,
        'sender_encryption_public_key': senderEncryptionPublicKey,
        'sender_signing_public_key': senderSigningPublicKey,
        'recipient_encryption_public_key': recipientEncryptionPublicKey,
        'recipient_signing_public_key': recipientSigningPublicKey,
        'workspace_key_version': workspaceKeyVersion,
      }));

  static void _validateContext(
    String workspaceId,
    String invitationId,
    int keyVersion,
    List<int> key,
  ) {
    if (workspaceId.trim().isEmpty || workspaceId.length > 128 ||
        invitationId.trim().isEmpty || invitationId.length > 128 ||
        keyVersion < 1 || key.length != 32) {
      throw ArgumentError('Invalid workspace-key distribution context.');
    }
  }

  static void validateEnvelopeShape(WorkspaceKeyEnvelope envelope) {
    if (envelope.version != envelopeVersion ||
        envelope.workspaceId.trim().isEmpty ||
        envelope.workspaceId.length > 128 ||
        envelope.invitationId.trim().isEmpty ||
        envelope.invitationId.length > 128 ||
        envelope.senderDeviceId.trim().isEmpty ||
        envelope.senderDeviceId.length > 128 ||
        envelope.recipientDeviceId.trim().isEmpty ||
        envelope.recipientDeviceId.length > 128 ||
        envelope.workspaceKeyVersion < 1) {
      throw const FormatException('Invalid workspace-key envelope metadata.');
    }
    _decodeLength(envelope.senderEncryptionPublicKey, 32, 'Sender X25519 key');
    _decodeLength(envelope.senderSigningPublicKey, 32, 'Sender Ed25519 key');
    _decodeLength(envelope.recipientEncryptionPublicKey, 32, 'Recipient X25519 key');
    _decodeLength(envelope.recipientSigningPublicKey, 32, 'Recipient Ed25519 key');
    _decodeLength(envelope.nonce, 12, 'AES-GCM nonce');
    _decodeLength(envelope.mac, 16, 'AES-GCM tag');
    _decodeLength(envelope.signature, 64, 'Ed25519 signature');
    _decodeLength(envelope.ciphertext, 32, 'Workspace-key ciphertext');
  }

  static void _validateEnvelope(WorkspaceKeyEnvelope envelope) {
    if (envelope.version != envelopeVersion ||
        envelope.workspaceId.trim().isEmpty ||
        envelope.invitationId.trim().isEmpty ||
        envelope.senderDeviceId.trim().isEmpty ||
        envelope.recipientDeviceId.trim().isEmpty ||
        envelope.workspaceKeyVersion < 1) {
      throw const FormatException('Invalid workspace-key envelope metadata.');
    }
    _decodeLength(envelope.senderEncryptionPublicKey, 32, 'Sender X25519 key');
    _decodeLength(envelope.senderSigningPublicKey, 32, 'Sender Ed25519 key');
    _decodeLength(envelope.recipientEncryptionPublicKey, 32, 'Recipient X25519 key');
    _decodeLength(envelope.recipientSigningPublicKey, 32, 'Recipient Ed25519 key');
    _decodeLength(envelope.nonce, 12, 'AES-GCM nonce');
    _decodeLength(envelope.mac, 16, 'AES-GCM tag');
    _decodeLength(envelope.signature, 64, 'Ed25519 signature');
    final ciphertext = base64Decode(envelope.ciphertext);
    if (ciphertext.length != 32) {
      throw const FormatException('Workspace-key ciphertext must be 32 bytes.');
    }
  }

  static void _decodeLength(String value, int expected, String label) {
    try {
      if (base64Decode(value).length != expected) throw const FormatException();
    } catch (_) {
      throw FormatException('$label has an invalid length.');
    }
  }
}
