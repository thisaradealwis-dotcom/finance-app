import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../security/device_key_vault.dart';

/// Public identity for one app installation. Private key material is never
/// included in this object or its JSON representation.
class DeviceIdentity {
  const DeviceIdentity({
    required this.deviceId,
    required this.encryptionPublicKey,
    required this.signingPublicKey,
    required this.createdAtEpochMs,
    required this.keyVersion,
    required this.keyProtection,
  });

  final String deviceId;
  final String encryptionPublicKey;
  final String signingPublicKey;
  final int createdAtEpochMs;
  final int keyVersion;

  /// This deliberately does not claim hardware backing. The current adapter
  /// stores the private seeds through the platform secure-storage plugin;
  /// hardware-backed protection must be independently verified per device.
  final String keyProtection;

  Map<String, Object?> toPublicJson() => {
        'device_id': deviceId,
        'encryption_algorithm': 'X25519',
        'encryption_public_key': encryptionPublicKey,
        'signing_algorithm': 'Ed25519',
        'signing_public_key': signingPublicKey,
        'key_version': keyVersion,
        'created_at_epoch_ms': createdAtEpochMs,
        'key_protection': keyProtection,
      };
}

/// Creates and uses per-installation X25519 and Ed25519 identities.
///
/// Private seeds are stored as one value through [SecureValueStore]. This is
/// a cryptographic foundation only: it does not implement workspace-key
/// wrapping, invitations, membership, revocation, or platform attestation.
class DeviceIdentityVault {
  DeviceIdentityVault(this._storage);

  static const int keyVersion = 1;
  static const String _storageKey = 'finance.device_identity.v1';
  static const String _keyProtection = 'platform_secure_storage_unverified';

  static final X25519 _x25519 = X25519();
  static final Ed25519 _ed25519 = Ed25519();

  final SecureValueStore _storage;

  Future<DeviceIdentity> getOrCreate({required String deviceId}) async {
    _validateDeviceId(deviceId);
    final stored = await _storage.read(_storageKey);
    if (stored == null) {
      final encryptionPair = await _x25519.newKeyPair();
      final signingPair = await _ed25519.newKeyPair();
      late final List<int> encryptionPrivate;
      late final SimplePublicKey encryptionPublic;
      late final List<int> signingPrivate;
      late final SimplePublicKey signingPublic;
      try {
        // Copy private bytes before destroying the key-pair object. The
        // cryptography package may expose sensitive buffers invalidated by
        // destroy(), so the persisted copies must be independent byte lists.
        encryptionPrivate = List<int>.from(
          await encryptionPair.extractPrivateKeyBytes(),
        );
        encryptionPublic = SimplePublicKey(
          List<int>.from((await encryptionPair.extractPublicKey()).bytes),
          type: KeyPairType.x25519,
        );
        signingPrivate = List<int>.from(
          await signingPair.extractPrivateKeyBytes(),
        );
        signingPublic = SimplePublicKey(
          List<int>.from((await signingPair.extractPublicKey()).bytes),
          type: KeyPairType.ed25519,
        );
      } finally {
        encryptionPair.destroy();
        signingPair.destroy();
      }

      final record = <String, Object?>{
        'version': keyVersion,
        'device_id': deviceId,
        'created_at_epoch_ms': DateTime.now().toUtc().millisecondsSinceEpoch,
        'x25519_private_seed': base64Encode(encryptionPrivate),
        'x25519_public_key': base64Encode(encryptionPublic.bytes),
        'ed25519_private_seed': base64Encode(signingPrivate),
        'ed25519_public_key': base64Encode(signingPublic.bytes),
      };
      await _storage.write(_storageKey, jsonEncode(record));
      return _publicIdentity(record);
    }

    final record = _decodeRecord(stored);
    if (record['device_id'] != deviceId) {
      throw StateError(
        'Stored cryptographic identity belongs to a different device ID. '
        'Refusing to replace or reuse it.',
      );
    }
    final encryptionPrivate = _decodeKey(record['x25519_private_seed'], 'X25519 private seed');
    final encryptionPublic = _decodeKey(record['x25519_public_key'], 'X25519 public key');
    final signingPrivate = _decodeKey(record['ed25519_private_seed'], 'Ed25519 private seed');
    final signingPublic = _decodeKey(record['ed25519_public_key'], 'Ed25519 public key');

    final encryptionPair = await _x25519.newKeyPairFromSeed(encryptionPrivate);
    final signingPair = await _ed25519.newKeyPairFromSeed(signingPrivate);
    late final List<int> derivedEncryptionPublic;
    late final List<int> derivedSigningPublic;
    try {
      derivedEncryptionPublic = List<int>.from(
        (await encryptionPair.extractPublicKey()).bytes,
      );
      derivedSigningPublic = List<int>.from(
        (await signingPair.extractPublicKey()).bytes,
      );
    } finally {
      encryptionPair.destroy();
      signingPair.destroy();
    }
    if (!_constantTimeEquals(derivedEncryptionPublic, encryptionPublic) ||
        !_constantTimeEquals(derivedSigningPublic, signingPublic)) {
      throw StateError('Stored device identity failed its key-pair integrity check.');
    }
    return _publicIdentity(record);
  }

  /// Derives a context-specific 256-bit wrapping key from this device's
  /// X25519 private key and another device's public key.
  ///
  /// The result is domain-separated by workspace and invitation identifiers.
  /// Callers must still authenticate the remote public key out of band before
  /// trusting it. This method does not itself establish member identity.
  Future<List<int>> deriveWorkspaceWrappingKey({
    required String deviceId,
    required String remoteEncryptionPublicKey,
    required String workspaceId,
    required String invitationId,
  }) async {
    _validateDeviceId(deviceId);
    if (workspaceId.trim().isEmpty || workspaceId.length > 128 ||
        invitationId.trim().isEmpty || invitationId.length > 128) {
      throw ArgumentError('Workspace and invitation identifiers are required.');
    }

    final stored = await _storage.read(_storageKey);
    if (stored == null) {
      throw StateError('This device has no cryptographic identity.');
    }
    final record = _decodeRecord(stored);
    if (record['device_id'] != deviceId) {
      throw StateError('Cryptographic identity does not match this device.');
    }

    final privateSeed = _decodeKey(record['x25519_private_seed'], 'X25519 private seed');
    final remoteBytes = _decodeKey(remoteEncryptionPublicKey, 'Remote X25519 public key');
    final localPair = await _x25519.newKeyPairFromSeed(privateSeed);
    final remotePublic = SimplePublicKey(remoteBytes, type: KeyPairType.x25519);
    late final SecretKey sharedSecret;
    try {
      sharedSecret = await _x25519.sharedSecretKey(
        keyPair: localPair,
        remotePublicKey: remotePublic,
      );
    } finally {
      localPair.destroy();
    }
    final sharedBytes = await sharedSecret.extractBytes();
    if (sharedBytes.every((byte) => byte == 0)) {
      throw const FormatException('Remote public key produced an invalid shared secret.');
    }

    final derived = await Hkdf(
      hmac: Hmac.sha256(),
      outputLength: 32,
    ).deriveKey(
      secretKey: sharedSecret,
      nonce: utf8.encode(workspaceId),
      info: utf8.encode(
        'finance-app/workspace-key-wrap/v1/$invitationId/'
        '${(record['x25519_public_key'] as String).compareTo(remoteEncryptionPublicKey) <= 0 ? record['x25519_public_key'] : remoteEncryptionPublicKey}/'
        '${(record['x25519_public_key'] as String).compareTo(remoteEncryptionPublicKey) <= 0 ? remoteEncryptionPublicKey : record['x25519_public_key']}',
      ),
    );
    return derived.extractBytes();
  }

  Future<List<int>> sign({
    required String deviceId,
    required List<int> message,
  }) async {
    _validateDeviceId(deviceId);
    final record = await _loadForDevice(deviceId);
    final seed = _decodeKey(record['ed25519_private_seed'], 'Ed25519 private seed');
    final pair = await _ed25519.newKeyPairFromSeed(seed);
    try {
      final signature = await _ed25519.sign(message, keyPair: pair);
      return signature.bytes;
    } finally {
      pair.destroy();
    }
  }

  static Future<bool> verifySignature({
    required String signingPublicKey,
    required List<int> message,
    required List<int> signatureBytes,
  }) async {
    final publicBytes = _decodeKey(signingPublicKey, 'Ed25519 public key');
    if (signatureBytes.length != 64) {
      throw const FormatException('Ed25519 signature must be 64 bytes.');
    }
    return _ed25519.verify(
      message,
      signature: Signature(
        signatureBytes,
        publicKey: SimplePublicKey(publicBytes, type: KeyPairType.ed25519),
      ),
    );
  }

  Future<Map<String, Object?>> _loadForDevice(String deviceId) async {
    final stored = await _storage.read(_storageKey);
    if (stored == null) throw StateError('This device has no cryptographic identity.');
    final record = _decodeRecord(stored);
    if (record['device_id'] != deviceId) {
      throw StateError('Cryptographic identity does not match this device.');
    }
    return record;
  }

  static Map<String, Object?> _decodeRecord(String encoded) {
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! Map) throw const FormatException();
      final record = Map<String, Object?>.from(decoded);
      if (record['version'] != keyVersion ||
          record['device_id'] is! String ||
          record['created_at_epoch_ms'] is! int ||
          (record['created_at_epoch_ms'] as int) < 1) {
        throw const FormatException();
      }
      _decodeKey(record['x25519_private_seed'], 'X25519 private seed');
      _decodeKey(record['x25519_public_key'], 'X25519 public key');
      _decodeKey(record['ed25519_private_seed'], 'Ed25519 private seed');
      _decodeKey(record['ed25519_public_key'], 'Ed25519 public key');
      return record;
    } on FormatException {
      throw StateError('Stored device identity is malformed. It was not replaced.');
    } on TypeError {
      throw StateError('Stored device identity is malformed. It was not replaced.');
    }
  }

  static DeviceIdentity _publicIdentity(Map<String, Object?> record) =>
      DeviceIdentity(
        deviceId: record['device_id'] as String,
        encryptionPublicKey: record['x25519_public_key'] as String,
        signingPublicKey: record['ed25519_public_key'] as String,
        createdAtEpochMs: record['created_at_epoch_ms'] as int,
        keyVersion: keyVersion,
        keyProtection: _keyProtection,
      );

  static List<int> _decodeKey(Object? value, String label) {
    if (value is! String) throw FormatException('$label is missing.');
    try {
      final bytes = base64Decode(value);
      if (bytes.length != 32) throw const FormatException();
      return bytes;
    } on FormatException {
      throw FormatException('$label must be a valid 32-byte base64 value.');
    }
  }

  static void _validateDeviceId(String deviceId) {
    final uuidV4 = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      caseSensitive: false,
    );
    if (!uuidV4.hasMatch(deviceId)) {
      throw ArgumentError('Device ID must be a UUID v4.');
    }
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }
}
