import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Authenticated encryption for small app-private settings outside SQLCipher.
///
/// The key is derived from the random database key using a separate HKDF
/// context. A setting name is authenticated as associated data so ciphertext
/// cannot be swapped between settings.
class PrivateDataCipher {
  PrivateDataCipher._();

  static const _magic = <int>[
    0x46, 0x49, 0x4E, 0x50, 0x52, 0x49, 0x56, 0x31,
  ]; // FINPRIV1
  static const _nonceLength = 12;
  static const _macLength = 16;
  static final _algorithm = AesGcm.with256bits();

  static List<int> _aad(String settingName) =>
      utf8.encode('finance-private-setting-v1:$settingName');

  static bool isEncrypted(List<int> bytes) {
    if (bytes.length < _magic.length) return false;
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) return false;
    }
    return true;
  }

  static Future<SecretKey> _deriveKey(String databaseKey) async {
    final rawKey = base64Decode(databaseKey);
    if (rawKey.length != 32) {
      throw const FormatException('The database key has an invalid length.');
    }
    try {
      return await Hkdf(
        hmac: Hmac.sha256(),
        outputLength: 32,
      ).deriveKey(
        secretKey: SecretKey(rawKey),
        nonce: const [],
        info: utf8.encode('finance-private-settings-v1'),
      );
    } finally {
      // Do not leave the decoded database key copy live after HKDF completes.
      rawKey.fillRange(0, rawKey.length, 0);
    }
  }

  static Future<Uint8List> encryptBytes(
    List<int> plaintext,
    String databaseKey, {
    required String settingName,
  }) async {
    if (settingName.isEmpty || settingName.length > 64) {
      throw ArgumentError.value(settingName, 'settingName');
    }
    if (isEncrypted(plaintext)) {
      throw const FormatException('The private setting is already encrypted.');
    }
    final key = await _deriveKey(databaseKey);
    final box = await _algorithm.encrypt(
      plaintext,
      secretKey: key,
      aad: _aad(settingName),
    );
    return Uint8List.fromList([
      ..._magic,
      ...box.nonce,
      ...box.mac.bytes,
      ...box.cipherText,
    ]);
  }

  static Future<Uint8List> decryptBytes(
    List<int> encrypted,
    String databaseKey, {
    required String settingName,
  }) async {
    final headerLength = _magic.length + _nonceLength + _macLength;
    if (!isEncrypted(encrypted) || encrypted.length < headerLength) {
      throw const FormatException('The private setting is not in the encrypted format.');
    }
    final nonceStart = _magic.length;
    final macStart = nonceStart + _nonceLength;
    final cipherStart = macStart + _macLength;
    final box = SecretBox(
      encrypted.sublist(cipherStart),
      nonce: encrypted.sublist(nonceStart, macStart),
      mac: Mac(encrypted.sublist(macStart, cipherStart)),
    );
    final key = await _deriveKey(databaseKey);
    final plaintext = await _algorithm.decrypt(
      box,
      secretKey: key,
      aad: _aad(settingName),
    );
    return Uint8List.fromList(plaintext);
  }
}
