import 'dart:convert';
import 'package:cryptography/cryptography.dart';

import 'backup.dart';
import 'bill_attachment_cipher.dart';
import 'backup_encryption.dart';

/// Complete encrypted-backup payload, including every referenced bill photo.
///
/// This format is deliberately bounded and in-memory for the first delivery
/// slice. Large-file streaming is a separate requirement before raising limits.
class EncryptedBackupBundle {
  EncryptedBackupBundle._();

  static const int formatVersion = 1;
  static const int _maxAttachmentBytes = 5 * 1024 * 1024;
  static const int _maxBundleBytes = 12 * 1024 * 1024;
  static const String _magic = 'FINANCE_BACKUP_BUNDLE';

  static final Sha256 _sha256 = Sha256();

  /// Reads each referenced attachment through the Store's authenticated
  /// reader, then encrypts the complete validated record-and-attachment bundle.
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
    for (final name in referenced) {
      _validateFilename(name);
      List<int> bytes;
      try {
        bytes = await readAttachment(name);
      } catch (_) {
        throw const FormatException('A bill attachment is missing; backup was not created.');
      }
      if (bytes.isEmpty || bytes.length > _maxAttachmentBytes) {
        throw const FormatException('A bill attachment is outside the supported size range.');
      }
      totalAttachmentBytes += bytes.length;
      if (totalAttachmentBytes > _maxBundleBytes) {
        throw const FormatException('Backup attachments exceed the supported total size.');
      }
      final digest = await _sha256.hash(bytes);
      attachments.add({
        'name': name,
        'size': bytes.length,
        'sha256': base64Encode(digest.bytes),
        'content': base64Encode(bytes),
      });
    }

    final payload = utf8.encode(jsonEncode({
      'magic': _magic,
      'format': formatVersion,
      'records': backup.encode(),
      'attachments': attachments,
    }));
    if (payload.length > _maxBundleBytes) {
      throw const FormatException('Backup exceeds the supported size range.');
    }

    return BackupEncryption.encrypt(
      plaintext: payload,
      recoveryPassphrase: recoveryPassphrase,
    );
  }

  /// Decrypts and validates all records and attachment hashes before returning
  /// any data to the restore caller.
  static Future<DecodedEncryptedBackupBundle> open({
    required List<int> encryptedBundle,
    required String recoveryPassphrase,
  }) async {
    final clear = await BackupEncryption.decrypt(
      encryptedEnvelope: encryptedBundle,
      recoveryPassphrase: recoveryPassphrase,
    );
    if (clear.length > _maxBundleBytes) {
      throw const FormatException('Backup exceeds the supported size range.');
    }
    try {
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
      final files = <String, List<int>>{};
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
        if (bytes.isEmpty || bytes.length != size || bytes.length > _maxAttachmentBytes) {
          throw const FormatException('Backup attachment size is invalid.');
        }
        totalAttachmentBytes += bytes.length;
        if (totalAttachmentBytes > _maxBundleBytes) {
          throw const FormatException('Backup attachments exceed the supported total size.');
        }
        final actualHash = await _sha256.hash(bytes);
        if (base64Encode(actualHash.bytes) != hash) {
          throw const FormatException('Backup attachment integrity check failed.');
        }
        files[name] = bytes;
      }
      if (files.keys.toSet().length != expectedNames.length ||
          !files.keys.toSet().containsAll(expectedNames)) {
        throw const FormatException('Backup is missing one or more bill attachments.');
      }
      return DecodedEncryptedBackupBundle._(backup, files);
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Backup bundle is invalid or cannot be authenticated.');
    }
  }

  static void _validateFilename(String name) {
    if (!RegExp(r'^[A-Za-z0-9._-]{1,128}
        name == '..' ||
        name.contains('..') ||
        name.contains('/') ||
        name.contains(String.fromCharCode(92))) {
      throw const FormatException('Backup contains an unsafe attachment filename.');
    }
  }
}

class DecodedEncryptedBackupBundle {
  DecodedEncryptedBackupBundle._(this.backup, this.attachments);

  final Backup backup;
  final Map<String, List<int>> attachments;
}
).hasMatch(name) ||
        name == BillAttachmentCipher.directoryMarkerFileName ||
        name == '.' ||
        name == '..' ||
        name.contains('..') ||
        name.contains('/') ||
        name.contains(String.fromCharCode(92))) {
      throw const FormatException('Backup contains an unsafe attachment filename.');
    }
  }
}

class DecodedEncryptedBackupBundle {
  DecodedEncryptedBackupBundle._(this.backup, this.attachments);

  final Backup backup;
  final Map<String, List<int>> attachments;
}
