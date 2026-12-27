import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Authenticated, versioned encryption for local bill-photo attachments.
///
/// Format: 8-byte magic/version, 12-byte GCM nonce, 16-byte tag, ciphertext.
/// The attachment ID is authenticated as associated data to prevent swapping
/// encrypted files between records.
class EncryptedAttachmentStore {
  static const List<int> _magic = <int>[70, 65, 80, 72, 79, 84, 79, 1];
  static const int _nonceLength = 12;
  static const int _tagLength = 16;
  static const int _minimumLength = 8 + _nonceLength + _tagLength;

  final AesGcm _cipher = AesGcm.with256bits();

  static Future<bool> isEncryptedFile(File file) async {
    if (!await file.exists() || await file.length() < _minimumLength) return false;
    final handle = await file.open();
    try {
      final bytes = await handle.read(_magic.length);
      for (var i = 0; i < _magic.length; i++) {
        if (bytes[i] != _magic[i]) return false;
      }
      return true;
    } finally {
      await handle.close();
    }
  }

  Future<void> write({
    required File destination,
    required List<int> clearBytes,
    required List<int> dataKey,
    required String attachmentId,
  }) async {
    _validate(dataKey, attachmentId);
    final nonce = List<int>.generate(
      _nonceLength,
      (_) => Random.secure().nextInt(256),
    );
    final box = await _cipher.encrypt(
      clearBytes,
      secretKey: SecretKey(dataKey),
      nonce: nonce,
      aad: _aad(attachmentId),
    );
    final bytes = <int>[
      ..._magic,
      ...box.nonce,
      ...box.mac.bytes,
      ...box.cipherText,
    ];

    await destination.parent.create(recursive: true);
    final temporary = File('${destination.path}.tmp');
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      if (await destination.exists()) {
        throw FileSystemException(
          'Refusing to overwrite an existing encrypted attachment',
          destination.path,
        );
      }
      await temporary.rename(destination.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<List<int>> read({
    required File source,
    required List<int> dataKey,
    required String attachmentId,
  }) async {
    _validate(dataKey, attachmentId);
    final bytes = await source.readAsBytes();
    if (bytes.length < _minimumLength ||
        !_hasMagic(bytes)) {
      throw const FormatException('Invalid encrypted attachment format.');
    }
    final nonceStart = _magic.length;
    final tagStart = nonceStart + _nonceLength;
    final cipherStart = tagStart + _tagLength;
    final box = SecretBox(
      bytes.sublist(cipherStart),
      nonce: bytes.sublist(nonceStart, tagStart),
      mac: Mac(bytes.sublist(tagStart, cipherStart)),
    );
    return _cipher.decrypt(
      box,
      secretKey: SecretKey(dataKey),
      aad: _aad(attachmentId),
    );
  }

  bool _hasMagic(List<int> bytes) {
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) return false;
    }
    return true;
  }

  List<int> _aad(String id) =>
      <int>[..._magic, ...utf8.encode(id)];

  void _validate(List<int> key, String id) {
    if (key.length != 32) {
      throw ArgumentError('Attachment encryption requires a 256-bit key.');
    }
    if (id.isEmpty || id.length > 256) {
      throw ArgumentError('A valid attachment ID is required.');
    }
  }
}
