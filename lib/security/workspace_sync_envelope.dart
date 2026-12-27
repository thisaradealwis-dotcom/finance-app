import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Authenticated encryption envelope for one workspace change batch.
///
/// This envelope is suitable for an untrusted transport such as a shared
/// Google Drive folder. It does not implement membership, key distribution,
/// ordering, conflict resolution, or Google Drive access control.
class WorkspaceSyncEnvelope {
  WorkspaceSyncEnvelope._({
    required this.workspaceId,
    required this.changeId,
    required this.sequence,
    required this.createdAtEpochMs,
    required this.nonce,
    required this.cipherText,
    required this.mac,
  });

  static const int version = 1;
  static const int maxPayloadBytes = 1024 * 1024;
  static const int _nonceBytes = 12;
  static const int _tagBytes = 16;
  static const int _keyBytes = 32;
  static final AesGcm _cipher = AesGcm.with256bits();

  final String workspaceId;
  final String changeId;
  final int sequence;
  final int createdAtEpochMs;
  final List<int> nonce;
  final List<int> cipherText;
  final List<int> mac;

  static Future<WorkspaceSyncEnvelope> encrypt({
    required String workspaceId,
    required String changeId,
    required int sequence,
    required int createdAtEpochMs,
    required List<int> workspaceKey,
    required List<int> payload,
  }) async {
    _validateMetadata(
      workspaceId: workspaceId,
      changeId: changeId,
      sequence: sequence,
      createdAtEpochMs: createdAtEpochMs,
    );
    _validateKey(workspaceKey);
    if (payload.isEmpty || payload.length > maxPayloadBytes) {
      throw ArgumentError('Workspace change payload must be between 1 byte and 1 MiB.');
    }
    _validateBytes(payload, 'Workspace change payload');

    final random = Random.secure();
    final nonce = List<int>.generate(_nonceBytes, (_) => random.nextInt(256));
    final aad = _associatedData(
      workspaceId: workspaceId,
      changeId: changeId,
      sequence: sequence,
      createdAtEpochMs: createdAtEpochMs,
    );
    final box = await _cipher.encrypt(
      payload,
      secretKey: SecretKey(workspaceKey),
      nonce: nonce,
      aad: aad,
    );
    return WorkspaceSyncEnvelope._(
      workspaceId: workspaceId,
      changeId: changeId,
      sequence: sequence,
      createdAtEpochMs: createdAtEpochMs,
      nonce: List<int>.unmodifiable(nonce),
      cipherText: List<int>.unmodifiable(box.cipherText),
      mac: List<int>.unmodifiable(box.mac.bytes),
    );
  }

  Future<List<int>> decrypt({
    required List<int> workspaceKey,
    String? expectedWorkspaceId,
  }) async {
    _validateKey(workspaceKey);
    _validateMetadata(
      workspaceId: workspaceId,
      changeId: changeId,
      sequence: sequence,
      createdAtEpochMs: createdAtEpochMs,
    );
    if (expectedWorkspaceId != null && expectedWorkspaceId != workspaceId) {
      throw const FormatException('Workspace change belongs to a different workspace.');
    }
    if (nonce.length != _nonceBytes || mac.length != _tagBytes ||
        cipherText.isEmpty || cipherText.length > maxPayloadBytes) {
      throw const FormatException('Workspace change envelope has invalid lengths.');
    }
    final aad = _associatedData(
      workspaceId: workspaceId,
      changeId: changeId,
      sequence: sequence,
      createdAtEpochMs: createdAtEpochMs,
    );
    return _cipher.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
      secretKey: SecretKey(workspaceKey),
      aad: aad,
    );
  }

  Map<String, Object?> toJson() => {
        'version': version,
        'workspace_id': workspaceId,
        'change_id': changeId,
        'sequence': sequence,
        'created_at_epoch_ms': createdAtEpochMs,
        'nonce': base64Encode(nonce),
        'cipher_text': base64Encode(cipherText),
        'mac': base64Encode(mac),
      };

  factory WorkspaceSyncEnvelope.fromJson(Map<String, Object?> json) {
    if (json['version'] != version) {
      throw const FormatException('Unsupported workspace change version.');
    }
    final workspaceId = json['workspace_id'];
    final changeId = json['change_id'];
    final sequence = json['sequence'];
    final createdAt = json['created_at_epoch_ms'];
    if (workspaceId is! String || changeId is! String ||
        sequence is! int || createdAt is! int) {
      throw const FormatException('Workspace change metadata is invalid.');
    }
    _validateMetadata(
      workspaceId: workspaceId,
      changeId: changeId,
      sequence: sequence,
      createdAtEpochMs: createdAt,
    );
    final nonce = _decodeBase64(json['nonce'], 'nonce', _nonceBytes);
    final cipherText = _decodeBase64(
      json['cipher_text'], 'ciphertext', maxPayloadBytes,
    );
    final mac = _decodeBase64(json['mac'], 'authentication tag', _tagBytes);
    if (nonce.length != _nonceBytes || mac.length != _tagBytes ||
        cipherText.isEmpty) {
      throw const FormatException('Workspace change envelope has invalid lengths.');
    }
    return WorkspaceSyncEnvelope._(
      workspaceId: workspaceId,
      changeId: changeId,
      sequence: sequence,
      createdAtEpochMs: createdAt,
      nonce: List<int>.unmodifiable(nonce),
      cipherText: List<int>.unmodifiable(cipherText),
      mac: List<int>.unmodifiable(mac),
    );
  }

  static List<int> _associatedData({
    required String workspaceId,
    required String changeId,
    required int sequence,
    required int createdAtEpochMs,
  }) =>
      utf8.encode(jsonEncode({
        'version': version,
        'workspace_id': workspaceId,
        'change_id': changeId,
        'sequence': sequence,
        'created_at_epoch_ms': createdAtEpochMs,
      }));

  static List<int> _decodeBase64(Object? value, String field, int maxBytes) {
    if (value is! String || value.length > ((maxBytes + 2) ~/ 3) * 4 + 4) {
      throw FormatException('Workspace change $field is invalid or too large.');
    }
    try {
      return base64Decode(value);
    } on FormatException {
      throw FormatException('Workspace change $field is not valid base64.');
    }
  }

  static void _validateMetadata({
    required String workspaceId,
    required String changeId,
    required int sequence,
    required int createdAtEpochMs,
  }) {
    final idPattern = RegExp(r'^[A-Za-z0-9._:-]{1,128}$');
    if (!idPattern.hasMatch(workspaceId) ||
        !idPattern.hasMatch(changeId) ||
        sequence < 1 ||
        createdAtEpochMs < 1) {
      throw ArgumentError('Workspace change metadata is invalid.');
    }
  }

  static void _validateKey(List<int> key) {
    if (key.length != _keyBytes) {
      throw ArgumentError('Workspace encryption key must be 256 bits.');
    }
    _validateBytes(key, 'Workspace encryption key');
  }

  static void _validateBytes(List<int> bytes, String field) {
    if (bytes.any((value) => value < 0 || value > 255)) {
      throw ArgumentError('$field contains a value outside the byte range.');
    }
  }
}
