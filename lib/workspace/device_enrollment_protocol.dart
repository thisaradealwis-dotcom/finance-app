import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import 'device_identity_vault.dart';

/// A short-lived, signed offer used to begin an out-of-band device pairing.
///
/// This object contains public keys only. It does not contain a workspace key,
/// grant Drive access, create membership, or persist an invitation.
class DeviceEnrollmentOffer {
  const DeviceEnrollmentOffer({
    required this.version,
    required this.workspaceId,
    required this.invitationId,
    required this.inviterDeviceId,
    required this.inviterEncryptionPublicKey,
    required this.inviterSigningPublicKey,
    required this.challenge,
    required this.createdAtEpochMs,
    required this.expiresAtEpochMs,
    required this.signature,
  });

  final int version;
  final String workspaceId;
  final String invitationId;
  final String inviterDeviceId;
  final String inviterEncryptionPublicKey;
  final String inviterSigningPublicKey;
  final String challenge;
  final int createdAtEpochMs;
  final int expiresAtEpochMs;
  final String signature;

  Map<String, Object?> toJson() => {
        'version': version,
        'workspace_id': workspaceId,
        'invitation_id': invitationId,
        'inviter_device_id': inviterDeviceId,
        'inviter_encryption_public_key': inviterEncryptionPublicKey,
        'inviter_signing_public_key': inviterSigningPublicKey,
        'challenge': challenge,
        'created_at_epoch_ms': createdAtEpochMs,
        'expires_at_epoch_ms': expiresAtEpochMs,
        'signature': signature,
      };

  String encode() => jsonEncode(toJson());

  static DeviceEnrollmentOffer decode(String encoded) {
    try {
      final value = jsonDecode(encoded);
      if (value is! Map) throw const FormatException();
      final map = Map<String, Object?>.from(value);
      final offer = DeviceEnrollmentOffer(
        version: map['version'] as int,
        workspaceId: map['workspace_id'] as String,
        invitationId: map['invitation_id'] as String,
        inviterDeviceId: map['inviter_device_id'] as String,
        inviterEncryptionPublicKey: map['inviter_encryption_public_key'] as String,
        inviterSigningPublicKey: map['inviter_signing_public_key'] as String,
        challenge: map['challenge'] as String,
        createdAtEpochMs: map['created_at_epoch_ms'] as int,
        expiresAtEpochMs: map['expires_at_epoch_ms'] as int,
        signature: map['signature'] as String,
      );
      DeviceEnrollmentProtocol._validateOfferShape(offer);
      return offer;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Malformed device enrollment offer.');
    }
  }
}

/// Signed response from the device accepting an enrollment offer.
class DeviceEnrollmentAcceptance {
  const DeviceEnrollmentAcceptance({
    required this.version,
    required this.workspaceId,
    required this.invitationId,
    required this.offerDigest,
    required this.acceptingDeviceId,
    required this.acceptingEncryptionPublicKey,
    required this.acceptingSigningPublicKey,
    required this.acceptedAtEpochMs,
    required this.signature,
  });

  final int version;
  final String workspaceId;
  final String invitationId;
  final String offerDigest;
  final String acceptingDeviceId;
  final String acceptingEncryptionPublicKey;
  final String acceptingSigningPublicKey;
  final int acceptedAtEpochMs;
  final String signature;

  Map<String, Object?> toJson() => {
        'version': version,
        'workspace_id': workspaceId,
        'invitation_id': invitationId,
        'offer_digest': offerDigest,
        'accepting_device_id': acceptingDeviceId,
        'accepting_encryption_public_key': acceptingEncryptionPublicKey,
        'accepting_signing_public_key': acceptingSigningPublicKey,
        'accepted_at_epoch_ms': acceptedAtEpochMs,
        'signature': signature,
      };

  String encode() => jsonEncode(toJson());

  static DeviceEnrollmentAcceptance decode(String encoded) {
    try {
      final value = jsonDecode(encoded);
      if (value is! Map) throw const FormatException();
      final map = Map<String, Object?>.from(value);
      return DeviceEnrollmentAcceptance(
        version: map['version'] as int,
        workspaceId: map['workspace_id'] as String,
        invitationId: map['invitation_id'] as String,
        offerDigest: map['offer_digest'] as String,
        acceptingDeviceId: map['accepting_device_id'] as String,
        acceptingEncryptionPublicKey: map['accepting_encryption_public_key'] as String,
        acceptingSigningPublicKey: map['accepting_signing_public_key'] as String,
        acceptedAtEpochMs: map['accepted_at_epoch_ms'] as int,
        signature: map['signature'] as String,
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Malformed device enrollment acceptance.');
    }
  }
}

/// Implements the signed, short-lived cryptographic handshake only.
///
/// The caller must still show and compare the pairing fingerprint out of band,
/// persist and consume invitation IDs exactly once, authorize the new member,
/// and wrap the workspace key only after explicit owner approval.
class DeviceEnrollmentProtocol {
  DeviceEnrollmentProtocol._();

  static const int version = 1;
  static const int _minimumLifetimeMs = 60 * 1000;
  static const int _maximumLifetimeMs = 30 * 60 * 1000;
  static final Sha256 _sha256 = Sha256();

  static Future<DeviceEnrollmentOffer> createOffer({
    required DeviceIdentityVault vault,
    required DeviceIdentity inviter,
    required String workspaceId,
    required String invitationId,
    DateTime? now,
    Duration lifetime = const Duration(minutes: 10),
  }) async {
    _validateIdentifier(workspaceId, 'workspace ID');
    _validateIdentifier(invitationId, 'invitation ID');
    final lifetimeMs = lifetime.inMilliseconds;
    if (lifetimeMs < _minimumLifetimeMs || lifetimeMs > _maximumLifetimeMs) {
      throw ArgumentError('Invitation lifetime must be between 1 and 30 minutes.');
    }
    final created = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final unsigned = DeviceEnrollmentOffer(
      version: version,
      workspaceId: workspaceId,
      invitationId: invitationId,
      inviterDeviceId: inviter.deviceId,
      inviterEncryptionPublicKey: inviter.encryptionPublicKey,
      inviterSigningPublicKey: inviter.signingPublicKey,
      challenge: base64Encode(List<int>.generate(32, (_) => Random.secure().nextInt(256))),
      createdAtEpochMs: created,
      expiresAtEpochMs: created + lifetimeMs,
      signature: '',
    );
    final signature = await vault.sign(
      deviceId: inviter.deviceId,
      message: _offerSigningBytes(unsigned),
    );
    return DeviceEnrollmentOffer(
      version: unsigned.version,
      workspaceId: unsigned.workspaceId,
      invitationId: unsigned.invitationId,
      inviterDeviceId: unsigned.inviterDeviceId,
      inviterEncryptionPublicKey: unsigned.inviterEncryptionPublicKey,
      inviterSigningPublicKey: unsigned.inviterSigningPublicKey,
      challenge: unsigned.challenge,
      createdAtEpochMs: unsigned.createdAtEpochMs,
      expiresAtEpochMs: unsigned.expiresAtEpochMs,
      signature: base64Encode(signature),
    );
  }

  static Future<bool> verifyOffer(
    DeviceEnrollmentOffer offer, {
    DateTime? now,
  }) async {
    _validateOfferShape(offer);
    final current = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    if (offer.createdAtEpochMs > current + 60 * 1000 ||
        offer.expiresAtEpochMs <= current) {
      return false;
    }
    try {
      return await DeviceIdentityVault.verifySignature(
        signingPublicKey: offer.inviterSigningPublicKey,
        message: _offerSigningBytes(offer),
        signatureBytes: base64Decode(offer.signature),
      );
    } catch (_) {
      return false;
    }
  }

  static Future<DeviceEnrollmentAcceptance> createAcceptance({
    required DeviceIdentityVault vault,
    required DeviceIdentity acceptingDevice,
    required DeviceEnrollmentOffer offer,
    DateTime? now,
  }) async {
    if (!await verifyOffer(offer, now: now)) {
      throw StateError('Enrollment offer is invalid, expired, or not authentic.');
    }
    final unsigned = DeviceEnrollmentAcceptance(
      version: version,
      workspaceId: offer.workspaceId,
      invitationId: offer.invitationId,
      offerDigest: await _offerDigest(offer),
      acceptingDeviceId: acceptingDevice.deviceId,
      acceptingEncryptionPublicKey: acceptingDevice.encryptionPublicKey,
      acceptingSigningPublicKey: acceptingDevice.signingPublicKey,
      acceptedAtEpochMs: (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch,
      signature: '',
    );
    final signature = await vault.sign(
      deviceId: acceptingDevice.deviceId,
      message: _acceptanceSigningBytes(unsigned),
    );
    return DeviceEnrollmentAcceptance(
      version: unsigned.version,
      workspaceId: unsigned.workspaceId,
      invitationId: unsigned.invitationId,
      offerDigest: unsigned.offerDigest,
      acceptingDeviceId: unsigned.acceptingDeviceId,
      acceptingEncryptionPublicKey: unsigned.acceptingEncryptionPublicKey,
      acceptingSigningPublicKey: unsigned.acceptingSigningPublicKey,
      acceptedAtEpochMs: unsigned.acceptedAtEpochMs,
      signature: base64Encode(signature),
    );
  }

  static Future<bool> verifyAcceptance({
    required DeviceEnrollmentOffer offer,
    required DeviceEnrollmentAcceptance acceptance,
    DateTime? now,
  }) async {
    if (!await verifyOffer(offer, now: now)) return false;
    if (acceptance.version != version ||
        acceptance.workspaceId != offer.workspaceId ||
        acceptance.invitationId != offer.invitationId ||
        acceptance.acceptedAtEpochMs < offer.createdAtEpochMs ||
        acceptance.acceptedAtEpochMs > offer.expiresAtEpochMs ||
        acceptance.acceptingDeviceId == offer.inviterDeviceId) {
      return false;
    }
    try {
      final digest = await _offerDigest(offer);
      if (digest != acceptance.offerDigest) return false;
      return await DeviceIdentityVault.verifySignature(
        signingPublicKey: acceptance.acceptingSigningPublicKey,
        message: _acceptanceSigningBytes(acceptance),
        signatureBytes: base64Decode(acceptance.signature),
      );
    } catch (_) {
      return false;
    }
  }

  /// Both devices calculate this same 20-hex-character value and compare it
  /// over a separate trusted channel (in person, phone call, etc.).
  static Future<String> pairingFingerprint({
    required String workspaceId,
    required String invitationId,
    required DeviceIdentity first,
    required DeviceIdentity second,
  }) async {
    _validateIdentifier(workspaceId, 'workspace ID');
    _validateIdentifier(invitationId, 'invitation ID');
    final devices = [
      _identityFingerprintMaterial(first),
      _identityFingerprintMaterial(second),
    ]..sort();
    final bytes = await _sha256.hash(utf8.encode(
      'finance-app/device-pairing/v1|$workspaceId|$invitationId|'
      '${devices[0]}|${devices[1]}',
    ));
    return bytes.bytes.take(10).map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
  }

  static String _identityFingerprintMaterial(DeviceIdentity identity) =>
      '${identity.deviceId}:${identity.encryptionPublicKey}:${identity.signingPublicKey}';

  static List<int> _offerSigningBytes(DeviceEnrollmentOffer offer) => utf8.encode(
        jsonEncode({
          'version': offer.version,
          'workspace_id': offer.workspaceId,
          'invitation_id': offer.invitationId,
          'inviter_device_id': offer.inviterDeviceId,
          'inviter_encryption_public_key': offer.inviterEncryptionPublicKey,
          'inviter_signing_public_key': offer.inviterSigningPublicKey,
          'challenge': offer.challenge,
          'created_at_epoch_ms': offer.createdAtEpochMs,
          'expires_at_epoch_ms': offer.expiresAtEpochMs,
        }),
      );

  static List<int> _acceptanceSigningBytes(DeviceEnrollmentAcceptance value) =>
      utf8.encode(jsonEncode({
        'version': value.version,
        'workspace_id': value.workspaceId,
        'invitation_id': value.invitationId,
        'offer_digest': value.offerDigest,
        'accepting_device_id': value.acceptingDeviceId,
        'accepting_encryption_public_key': value.acceptingEncryptionPublicKey,
        'accepting_signing_public_key': value.acceptingSigningPublicKey,
        'accepted_at_epoch_ms': value.acceptedAtEpochMs,
      }));

  static Future<String> _offerDigest(DeviceEnrollmentOffer offer) async {
    final digest = await _sha256.hash(utf8.encode(offer.encode()));
    return base64Encode(digest.bytes);
  }

  static void _validateOfferShape(DeviceEnrollmentOffer offer) {
    if (offer.version != version ||
        offer.workspaceId.trim().isEmpty ||
        offer.workspaceId.length > 128 ||
        offer.invitationId.trim().isEmpty ||
        offer.invitationId.length > 128 ||
        offer.inviterDeviceId.trim().isEmpty ||
        offer.challenge.trim().isEmpty ||
        offer.createdAtEpochMs < 1 ||
        offer.expiresAtEpochMs <= offer.createdAtEpochMs ||
        offer.expiresAtEpochMs - offer.createdAtEpochMs > _maximumLifetimeMs) {
      throw const FormatException('Invalid device enrollment offer fields.');
    }
    _decode32(offer.inviterEncryptionPublicKey, 'X25519 public key');
    _decode32(offer.inviterSigningPublicKey, 'Ed25519 public key');
    if (base64Decode(offer.challenge).length != 32 ||
        base64Decode(offer.signature).length != 64) {
      throw const FormatException('Invalid challenge or signature length.');
    }
  }

  static List<int> _decode32(String encoded, String label) {
    try {
      final bytes = base64Decode(encoded);
      if (bytes.length != 32) throw const FormatException();
      return bytes;
    } catch (_) {
      throw FormatException('$label must be 32 bytes.');
    }
  }

  static void _validateIdentifier(String value, String label) {
    if (value.trim().isEmpty || value.length > 128) {
      throw ArgumentError('A valid $label is required.');
    }
  }
}
