import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'backup.dart';
import 'bill_attachment_cipher.dart';
import 'backup_encryption.dart';

/// Complete encrypted-backup payload, including every referenced bill photo.
///
/// Format v1 is bounded and in-memory. A streaming format is required before
/// supporting larger datasets.
class EncryptedBackupBundle {
  EncryptedBackupBundle._();

  static const int formatVersion = 1;
  static const int _maxAttachmentBytes = 5 * 1024 * 1024;
  static const int _maxBundleBytes = 12 * 1024 * 1024;
  static const String _magic = 'FINANCE_BACKUP_BUNDLE';

  static final Sha256 _sha256 = Sha256();

  /// Reads referenced attachments and encrypts the complete validated bundle.
  static Future<List<int>> create({
    required Backup backup,
    required Future<List<int>> Function(String name) readAttachment,
    required String recoveryPassphrase,
  }) async {
    final referenced = backup.entries
        .map((entry) => entry.billFile)
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    final attachments = <Map<String, Object?>>[];
    var totalAttachmentBytes = 0;
    try {
      for (final name in referenced) {
        _validateFilename(name);
        final bytes = await readAttachment(name).catchError((_) {
          throw const FormatException(
            'A bill attachment is missing; backup was not created.',
          );
        });
        try {
          if (bytes.isEmpty || bytes.length > _maxAttachmentBytes) {
            throw const FormatException(
              'A bill attachment is outside the supported size range.',
            );
          }
          totalAttachmentBytes += bytes.length;
          if (totalAttachmentBytes > _maxBundleBytes) {
            throw const FormatException(
              'Backup attachments exceed the supported total size.',
            );
          }
          final digest = await _sha256.hash(bytes);
          attachments.add({
            'name': name,
            'size': bytes.length,
            'sha256': base64Encode(digest.bytes),
            'content': base64Encode(bytes),
          });
        } finally {
          if (bytes is Uint8List) bytes.fillRange(0, bytes.length, 0);
        }
      }
    } catch (_) {
      attachments.clear();
      rethrow;
    }

    final payload = Uint8List.fromList(utf8.encode(jsonEncode({
      'magic': _magic,
      'format': formatVersion,
      'records': backup.encode(),
      'attachments': attachments,
    })));
    try {
      if (payload.length > _maxBundleBytes) {
        throw const FormatException('Backup exceeds the supported size range.');
      }
      return await BackupEncryption.encrypt(
        plaintext: payload,
        recoveryPassphrase: recoveryPassphrase,
      );
    } finally {
      // Clear the temporary plaintext JSON buffer as soon as encryption ends.
      payload.fillRange(0, payload.length, 0);
      attachments.clear();
    }
  }

  /// Authenticates and validates records, attachment names, sizes and hashes.
  static Future<DecodedEncryptedBackupBundle> open({
    required List<int> encryptedBundle,
    required String recoveryPassphrase,
  }) async {
    final clear = await BackupEncryption.decrypt(
      encryptedEnvelope: encryptedBundle,
      recoveryPassphrase: recoveryPassphrase,
    );
    final files = <String, List<int>>{};
    var handedOff = false;
    try {
      if (clear.length > _maxBundleBytes) {
        throw const FormatException('Backup exceeds the supported size range.');
      }
      final decoded = jsonDecode(utf8.decode(clear));
      if (decoded is! Map<String, dynamic> ||
          decoded['magic'] != _magic ||
          decoded['format'] != formatVersion ||
          decoded['records'] is! String ||
          decoded['attachments'] is! List) {
        throw const FormatException('Backup bundle is invalid.');
      }

      final backup = Backup.decode(decoded['records'] as String);
      final expectedNames = backup.entries
          .map((entry) => entry.billFile)
          .where((name) => name.isNotEmpty)
          .toSet();
      var totalAttachmentBytes = 0;

      for (final row in decoded['attachments'] as List) {
        if (row is! Map<String, dynamic>) {
          throw const FormatException('Backup attachment manifest is invalid.');
        }
        final name = row['name'];
        final size = row['size'];
        final hash = row['sha256'];
        final content = row['content'];
        if (name is! String ||
            size is! int ||
            hash is! String ||
            content is! String) {
          throw const FormatException('Backup attachment manifest is invalid.');
        }

        _validateFilename(name);
        if (!expectedNames.contains(name) || files.containsKey(name)) {
          throw const FormatException('Backup attachment references are invalid.');
        }
        final bytes = base64Decode(content);
        if (bytes.isEmpty ||
            bytes.length != size ||
            bytes.length > _maxAttachmentBytes) {
          throw const FormatException('Backup attachment size is invalid.');
        }
        totalAttachmentBytes += bytes.length;
        if (totalAttachmentBytes > _maxBundleBytes) {
          throw const FormatException(
            'Backup attachments exceed the supported total size.',
          );
        }

        final actualHash = await _sha256.hash(bytes);
        if (base64Encode(actualHash.bytes) != hash) {
          throw const FormatException('Backup attachment integrity check failed.');
        }
        files[name] = bytes;
      }

      if (files.length != expectedNames.length ||
          !files.keys.toSet().containsAll(expectedNames)) {
        throw const FormatException(
          'Backup is missing one or more bill attachments.',
        );
      }
      final result = DecodedEncryptedBackupBundle._(backup, files);
      handedOff = true;
      return result;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException(
        'Backup bundle is invalid or cannot be authenticated.',
      );
    } finally {
      // If validation fails, do not leave decoded attachment plaintext in
      // memory while the error is surfaced to the caller.
      if (!handedOff) {
        for (final bytes in files.values) {
          bytes.fillRange(0, bytes.length, 0);
        }
      }
      // Clear decrypted payload bytes after validation and object creation.
      clear.fillRange(0, clear.length, 0);
    }
  }

  static void _validateFilename(String name) {
    if (!RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(name) ||
        name == BillAttachmentCipher.directoryMarkerFileName ||
        name == '.' ||
        name == '..' ||
        name.contains('..') ||
        name.contains('/') ||
        name.contains(String.fromCharCode(92))) {
      throw const FormatException(
        'Backup contains an unsafe attachment filename.',
      );
    }
  }
}

class DecodedEncryptedBackupBundle {
  DecodedEncryptedBackupBundle._(this.backup, this.attachments);

  final Backup backup;
  final Map<String, List<int>> attachments;
}
