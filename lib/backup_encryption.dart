import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Authenticated encryption envelope for user-owned finance backup payloads.
///
/// This primitive does not read the database, choose a storage provider, or
/// include bill attachments. Callers must assemble and validate the complete
/// backup payload before encryption and must not write plaintext to disk.
class BackupEncryption {
  BackupEncryption._();

  static const int formatVersion = 1;
  static const int _memoryKiB = 19 * 1024;
  static const int _iterations = 2;
  static const int _parallelism = 1;
  static const int _keyLength = 32;
  static const int _saltLength = 16;
  static const int _maximumPlaintextBytes = 128 * 1024 * 1024;
  static const String _magic = 'MAGLINE_FINANCE_BACKUP';
  static const String _kdfName = 'argon2id';
  static const String _cipherName = 'aes-256-gcm';

  static final Argon2id _kdf = Argon2id(
    memory: _memoryKiB,
    iterations: _iterations,
    parallelism: _parallelism,
    hashLength: _keyLength,
  );
  static final AesGcm _cipher = AesGcm.with256bits();

  /// Encrypts bytes using a passphrase-derived key and AES-256-GCM.
  ///
  /// Passphrases are used exactly as entered; they are never trimmed or
  /// normalised. The UI should explain that losing the passphrase means losing
  /// access to this backup.
  static Future<List<int>> encrypt({
    required List<int> plaintext,
    required String recoveryPassphrase,
  }) async {
    _validatePassphrase(recoveryPassphrase);
    if (plaintext.isEmpty || plaintext.length > _maximumPlaintextBytes) {
      throw ArgumentError('Backup payload size is outside the supported range.');
    }

    final salt = _randomBytes(_saltLength);
    final key = await _deriveKey(recoveryPassphrase, salt);
    final aad = _associatedData();
    final box = await _cipher.encrypt(
      plaintext,
      secretKey: key,
      aad: aad,
    );

    final envelope = <String, Object>{
      'magic': _magic,
      'format': formatVersion,
      'kdf': _kdfName,
      'memory_kib': _memoryKiB,
      'iterations': _iterations,
      'parallelism': _parallelism,
      'cipher': _cipherName,
      'salt': base64Encode(salt),
      'nonce': base64Encode(box.nonce),
      'ciphertext': base64Encode(box.cipherText),
      'tag': base64Encode(box.mac.bytes),
    };
    return utf8.encode(jsonEncode(envelope));
  }

  /// Authenticates and decrypts an envelope. No plaintext is returned unless
  /// AES-GCM authentication succeeds.
  static Future<List<int>> decrypt({
    required List<int> encryptedEnvelope,
    required String recoveryPassphrase,
  }) async {
    _validatePassphrase(recoveryPassphrase);
    if (encryptedEnvelope.isEmpty ||
        encryptedEnvelope.length > _maximumPlaintextBytes * 2) {
      throw const FormatException('Backup is invalid or cannot be authenticated.');
    }

    try {
      final decoded = jsonDecode(utf8.decode(encryptedEnvelope));
      if (decoded is! Map<String, dynamic> ||
          decoded['magic'] != _magic ||
          decoded['format'] != formatVersion ||
          decoded['kdf'] != _kdfName ||
          decoded['memory_kib'] != _memoryKiB ||
          decoded['iterations'] != _iterations ||
          decoded['parallelism'] != _parallelism ||
          decoded['cipher'] != _cipherName) {
        throw const FormatException('Unsupported backup format.');
      }

      final salt = _decodeField(decoded, 'salt', expectedLength: _saltLength);
      final nonce = _decodeField(decoded, 'nonce', expectedLength: 12);
      final ciphertext = _decodeField(decoded, 'ciphertext');
      final tag = _decodeField(decoded, 'tag', expectedLength: 16);
      if (ciphertext.isEmpty || ciphertext.length > _maximumPlaintextBytes) {
        throw const FormatException('Backup payload size is invalid.');
      }

      final key = await _deriveKey(recoveryPassphrase, salt);
      final box = SecretBox(
        ciphertext,
        nonce: nonce,
        mac: Mac(tag),
      );
      final clear = await _cipher.decrypt(
        box,
        secretKey: key,
        aad: _associatedData(),
      );
      if (clear.isEmpty || clear.length > _maximumPlaintextBytes) {
        throw const FormatException('Backup payload size is invalid.');
      }
      return clear;
    } on FormatException {
      rethrow;
    } catch (_) {
      // Do not distinguish wrong passphrase from tampering to callers.
      throw const FormatException('Backup is invalid or cannot be authenticated.');
    }
  }

  static Future<SecretKey> _deriveKey(String passphrase, List<int> salt) =>
      _kdf.deriveKeyFromPassword(password: passphrase, nonce: salt);

  static List<int> _associatedData() => utf8.encode(
        '$_magic|$formatVersion|$_kdfName|$_memoryKiB|'
        '$_iterations|$_parallelism|$_cipherName',
      );

  static List<int> _decodeField(
    Map<String, dynamic> envelope,
    String name, {
    int? expectedLength,
  }) {
    final value = envelope[name];
    if (value is! String || value.isEmpty) {
      throw const FormatException('Backup is invalid or cannot be authenticated.');
    }
    final bytes = base64Decode(value);
    if (expectedLength != null && bytes.length != expectedLength) {
      throw const FormatException('Backup is invalid or cannot be authenticated.');
    }
    return bytes;
  }

  static List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256), growable: false);
  }

  static void _validatePassphrase(String passphrase) {
    if (passphrase.trim().length < 12 || passphrase.length > 1024) {
      throw ArgumentError('Recovery passphrase must contain at least 12 characters.');
    }
  }
}
