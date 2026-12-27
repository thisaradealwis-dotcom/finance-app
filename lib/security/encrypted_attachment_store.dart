import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Authenticated attachment encryption.
///
/// Version 1 files used attachment ID only as AAD. Version 2 binds both the
/// workspace ID and attachment ID, preventing a ciphertext copied from one
/// workspace directory from being accepted in another workspace.
class EncryptedAttachmentStore {
  static const List<int> _magicV1 = <int>[70, 65, 80, 72, 79, 84, 79, 1];
  static const List<int> _magicV2 = <int>[70, 65, 80, 72, 79, 84, 79, 2];
  static const int _nonceLength = 12;
  static const int _tagLength = 16;
  static const int _minimumLength = 8 + _nonceLength + _tagLength;

  final AesGcm _cipher = AesGcm.with256bits();

  static Future<bool> isEncryptedFile(File file) async {
    if (!await file.exists() || await file.length() < _minimumLength) return false;
    final handle = await file.open();
    try {
      final bytes = await handle.read(8);
      return _matches(bytes, _magicV1) || _matches(bytes, _magicV2);
    } finally {
      await handle.close();
    }
  }

  static Future<bool> isWorkspaceBoundFile(File file) async {
    if (!await file.exists() || await file.length() < _minimumLength) return false;
    final handle = await file.open();
    try {
      return _matches(await handle.read(8), _magicV2);
    } finally {
      await handle.close();
    }
  }

  Future<void> write({
    required File destination,
    required List<int> clearBytes,
    required List<int> dataKey,
    required String attachmentId,
    required String workspaceId,
  }) async {
    _validate(dataKey, attachmentId, workspaceId);
    final nonce = List<int>.generate(_nonceLength, (_) => Random.secure().nextInt(256));
    final box = await _cipher.encrypt(
      clearBytes,
      secretKey: SecretKey(dataKey),
      nonce: nonce,
      aad: _aadV2(workspaceId, attachmentId),
    );
    final bytes = <int>[
      ..._magicV2,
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
    required String workspaceId,
  }) async {
    _validate(dataKey, attachmentId, workspaceId);
    final bytes = await source.readAsBytes();
    if (bytes.length < _minimumLength) {
      throw const FormatException('Invalid encrypted attachment format.');
    }
    final magic = bytes.sublist(0, 8);
    final isV1 = _matches(magic, _magicV1);
    final isV2 = _matches(magic, _magicV2);
    if (!isV1 && !isV2) {
      throw const FormatException('Invalid encrypted attachment format.');
    }

    final nonceStart = 8;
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
      aad: isV1
          ? <int>[..._magicV1, ...utf8.encode(attachmentId)]
          : _aadV2(workspaceId, attachmentId),
    );
  }

  static bool _matches(List<int> bytes, List<int> magic) {
    if (bytes.length < magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }

  List<int> _aadV2(String workspaceId, String id) =>
      <int>[..._magicV2, ...utf8.encode(workspaceId), 0, ...utf8.encode(id)];

  void _validate(List<int> key, String id, String workspaceId) {
    if (key.length != 32) {
      throw ArgumentError('Attachment encryption requires a 256-bit key.');
    }
    if (id.isEmpty || id.length > 256) {
      throw ArgumentError('A valid attachment ID is required.');
    }
    if (workspaceId.trim().isEmpty || workspaceId.length > 256) {
      throw ArgumentError('A valid workspace ID is required.');
    }
  }
}
