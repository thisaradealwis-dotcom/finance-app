import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Authenticated container for an encrypted finance-app recovery payload.
///
/// Layout (big-endian): magic[4], version[1], memoryKiB[4], iterations[4],
/// parallelism[1], salt[16], nonce[12], ciphertextLength[8], ciphertext,
/// authenticationTag[16]. The complete header is AES-GCM associated data.
class EncryptedBackupPackage {
  EncryptedBackupPackage._();

  static const int _version = 1;
  static const int _memoryKiB = 64 * 1024;
  static const int _iterations = 3;
  static const int _parallelism = 1;
  static const int _saltLength = 16;
  static const int _nonceLength = 12;
  static const int _tagLength = 16;
  static const int _keyLength = 32;
  static const int _fixedHeaderLength =
      4 + 1 + 4 + 4 + 1 + _saltLength + _nonceLength + 8;
  static const int maxPayloadBytes = 64 * 1024 * 1024;
  static const int _maxPackageBytes =
      _fixedHeaderLength + maxPayloadBytes + _tagLength;
  static const List<int> _magic = [70, 78, 66, 75]; // FNBK

  static final AesGcm _cipher = AesGcm.with256bits();

  /// Encrypts [payload] with a backup-only passphrase-derived key.
  static Future<List<int>> encrypt({
    required List<int> payload,
    required String passphrase,
  }) async {
    _validatePassphrase(passphrase);
    if (payload.isEmpty || payload.length > maxPayloadBytes) {
      throw ArgumentError('Backup payload must be between 1 byte and 64 MiB.');
    }
    _validateByteValues(payload, 'Backup payload');

    final random = Random.secure();
    final salt = List<int>.generate(_saltLength, (_) => random.nextInt(256));
    final nonce = List<int>.generate(_nonceLength, (_) => random.nextInt(256));
    final key = await _derive(passphrase, salt);
    final header = _header(salt: salt, nonce: nonce, payloadLength: payload.length);
    final box = await _cipher.encrypt(
      payload, secretKey: key, nonce: nonce, aad: header,
    );
    return <int>[...header, ...box.cipherText, ...box.mac.bytes];
  }

  /// Validates all public bounds before running the memory-hard KDF.
  static Future<List<int>> decrypt({
    required List<int> packageBytes,
    required String passphrase,
  }) async {
    _validatePassphrase(passphrase);
    if (packageBytes.length < _fixedHeaderLength + _tagLength) {
      throw const FormatException('Backup file is truncated.');
    }
    if (packageBytes.length > _maxPackageBytes) {
      throw const FormatException('Backup file exceeds the 64 MiB payload limit.');
    }
    _validateByteValues(packageBytes, 'Backup file');

    for (var i = 0; i < _magic.length; i++) {
      if (packageBytes[i] != _magic[i]) {
        throw const FormatException('This is not a finance-app backup.');
      }
    }

    final headerBytes = Uint8List.fromList(
      packageBytes.sublist(0, _fixedHeaderLength),
    );
    final data = ByteData.sublistView(headerBytes);
    var offset = 4;
    final version = packageBytes[offset++];
    final memoryKiB = data.getUint32(offset, Endian.big);
    offset += 4;
    final iterations = data.getUint32(offset, Endian.big);
    offset += 4;
    final parallelism = packageBytes[offset++];
    if (version != _version ||
        memoryKiB != _memoryKiB ||
        iterations != _iterations ||
        parallelism != _parallelism) {
      throw const FormatException('Unsupported backup version or KDF settings.');
    }

    final salt = packageBytes.sublist(offset, offset + _saltLength);
    offset += _saltLength;
    final nonce = packageBytes.sublist(offset, offset + _nonceLength);
    offset += _nonceLength;
    final payloadLength = data.getUint64(offset, Endian.big);
    if (payloadLength == 0 ||
        payloadLength > maxPayloadBytes ||
        packageBytes.length != _fixedHeaderLength + payloadLength + _tagLength) {
      throw const FormatException('Backup length is invalid or truncated.');
    }

    final ciphertextStart = _fixedHeaderLength;
    final tagStart = ciphertextStart + payloadLength;
    final key = await _derive(passphrase, salt);
    return _cipher.decrypt(
      SecretBox(
        packageBytes.sublist(ciphertextStart, tagStart),
        nonce: nonce,
        mac: Mac(packageBytes.sublist(tagStart)),
      ),
      secretKey: key,
      aad: headerBytes,
    );
  }

  static void _validateByteValues(List<int> bytes, String field) {
    for (final value in bytes) {
      if (value < 0 || value > 255) {
        throw ArgumentError('$field contains a value outside the byte range.');
      }
    }
  }

  static List<int> _header({
    required List<int> salt,
    required List<int> nonce,
    required int payloadLength,
  }) {
    final bytes = Uint8List(_fixedHeaderLength);
    var offset = 0;
    bytes.setRange(offset, offset + _magic.length, _magic);
    offset += _magic.length;
    bytes[offset++] = _version;
    final data = ByteData.sublistView(bytes);
    data.setUint32(offset, _memoryKiB, Endian.big);
    offset += 4;
    data.setUint32(offset, _iterations, Endian.big);
    offset += 4;
    bytes[offset++] = _parallelism;
    bytes.setRange(offset, offset + salt.length, salt);
    offset += salt.length;
    bytes.setRange(offset, offset + nonce.length, nonce);
    offset += nonce.length;
    data.setUint64(offset, payloadLength, Endian.big);
    return bytes;
  }

  static Future<SecretKey> _derive(String passphrase, List<int> salt) =>
      Argon2id(
        memory: _memoryKiB,
        iterations: _iterations,
        parallelism: _parallelism,
        hashLength: _keyLength,
      ).deriveKeyFromPassword(password: passphrase, nonce: salt);

  static void _validatePassphrase(String passphrase) {
    if (passphrase.trim().length < 12 || passphrase.length > 1024) {
      throw ArgumentError('Backup passphrase must contain 12 to 1024 characters.');
    }
  }
}
