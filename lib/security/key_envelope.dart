import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Versioned envelope that protects a random 256-bit data-encryption key.
///
/// The passphrase is never retained by this class. Store only [toJson] output;
/// never log the passphrase, unwrapped key, or a decrypted payload.
class KeyEnvelope {
  KeyEnvelope._({
    required this.version,
    required this.kdf,
    required this.memoryKiB,
    required this.iterations,
    required this.parallelism,
    required this.salt,
    required this.nonce,
    required this.cipherText,
    required this.mac,
  });

  static const int currentVersion = 1;
  static const int _keyLength = 32;
  static const int _saltLength = 16;
  static const int _nonceLength = 12;
  static const int _tagLength = 16;
  static const int _memoryKiB = 64 * 1024;
  static const int _iterations = 3;
  static const int _parallelism = 1;
  static const String _kdfName = 'argon2id';
  static const List<int> _aad = <int>[
    102, 105, 110, 97, 110, 99, 101, 45, 97, 112, 112, 45, 100, 101, 107, 58, 118, 49,
  ];

  final int version;
  final String kdf;
  final int memoryKiB;
  final int iterations;
  final int parallelism;
  final String salt;
  final String nonce;
  final String cipherText;
  final String mac;

  /// Creates a random data key and wraps it with a passphrase-derived key.
  static Future<(KeyEnvelope, List<int>)> create(String passphrase) async {
    _validatePassphrase(passphrase);

    final random = Random.secure();
    final saltBytes = List<int>.generate(_saltLength, (_) => random.nextInt(256));
    final dataKey = List<int>.generate(_keyLength, (_) => random.nextInt(256));
    final nonceBytes = List<int>.generate(_nonceLength, (_) => random.nextInt(256));

    final wrappingKey = await _derive(passphrase, saltBytes);
    final box = await AesGcm.with256bits().encrypt(
      dataKey,
      secretKey: wrappingKey,
      nonce: nonceBytes,
      aad: _aad,
    );

    final envelope = KeyEnvelope._(
      version: currentVersion,
      kdf: _kdfName,
      memoryKiB: _memoryKiB,
      iterations: _iterations,
      parallelism: _parallelism,
      salt: base64Encode(saltBytes),
      nonce: base64Encode(box.nonce),
      cipherText: base64Encode(box.cipherText),
      mac: base64Encode(box.mac.bytes),
    );
    return (envelope, dataKey);
  }

  /// Opens the wrapped data key. Wrong passphrases and modified envelopes fail
  /// authentication; callers must not fall back to a new key or empty database.
  Future<List<int>> unwrap(String passphrase) async {
    _validatePassphrase(passphrase);
    _validateEnvelope();

    final wrappingKey = await _derive(passphrase, base64Decode(salt));
    final box = SecretBox(
      base64Decode(cipherText),
      nonce: base64Decode(nonce),
      mac: Mac(base64Decode(mac)),
    );
    final dataKey = await AesGcm.with256bits().decrypt(
      box,
      secretKey: wrappingKey,
      aad: _aad,
    );
    if (dataKey.length != _keyLength) {
      throw const FormatException('Invalid data-key length.');
    }
    return dataKey;
  }

  Map<String, Object> toJson() => {
        'version': version,
        'kdf': kdf,
        'memory_kib': memoryKiB,
        'iterations': iterations,
        'parallelism': parallelism,
        'salt': salt,
        'nonce': nonce,
        'cipher_text': cipherText,
        'mac': mac,
      };

  factory KeyEnvelope.fromJson(Map<String, Object?> json) {
    try {
      final envelope = KeyEnvelope._(
        version: json['version'] as int,
        kdf: json['kdf'] as String,
        memoryKiB: json['memory_kib'] as int,
        iterations: json['iterations'] as int,
        parallelism: json['parallelism'] as int,
        salt: json['salt'] as String,
        nonce: json['nonce'] as String,
        cipherText: json['cipher_text'] as String,
        mac: json['mac'] as String,
      );
      envelope._validateEnvelope();
      return envelope;
    } on TypeError {
      throw const FormatException('Invalid key envelope fields.');
    }
  }

  static Future<SecretKey> _derive(String passphrase, List<int> saltBytes) =>
      Argon2id(
        memory: _memoryKiB,
        iterations: _iterations,
        parallelism: _parallelism,
        hashLength: _keyLength,
      ).deriveKeyFromPassword(password: passphrase, nonce: saltBytes);

  static void _validatePassphrase(String passphrase) {
    if (passphrase.trim().length < 12 || passphrase.length > 1024) {
      throw ArgumentError('Recovery passphrase must contain between 12 and 1024 characters.');
    }
  }

  void _validateEnvelope() {
    if (version != currentVersion ||
        kdf != _kdfName ||
        memoryKiB != _memoryKiB ||
        iterations != _iterations ||
        parallelism != _parallelism) {
      throw const FormatException('Unsupported key-envelope version or parameters.');
    }
    try {
      if (base64Decode(salt).length != _saltLength ||
          base64Decode(nonce).length != _nonceLength ||
          base64Decode(cipherText).length != _keyLength ||
          base64Decode(mac).length != _tagLength) {
        throw const FormatException('Invalid key-envelope component length.');
      }
    } on FormatException {
      rethrow;
    }
  }
}
