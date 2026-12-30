import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

/// Authenticated encryption for locally stored bill photographs.
///
/// The attachment key is derived from the random database DEK using HKDF so
/// the SQLCipher key is not reused directly as an AES-GCM key.
class BillAttachmentCipher {
  BillAttachmentCipher._();

  static const _magic = <int>[0x46, 0x49, 0x4E, 0x42, 0x49, 0x4C, 0x4C, 0x31]; // FINBILL1
  static final _algorithm = AesGcm.with256bits();
  static const directoryMarkerFileName = '.finance-attachment-encryption-v1';
  static List<int> _aad(String fileName) =>
      utf8.encode('finance-bill-photo-v1:$fileName');

  static bool isEncrypted(List<int> bytes) {
    if (bytes.length < _magic.length) return false;
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) return false;
    }
    return true;
  }

  static Future<SecretKey> _deriveKey(
    String databaseKey, {
    String info = 'finance-bill-attachments-v1',
  }) async {
    final rawKey = base64Decode(databaseKey);
    if (rawKey.length != 32) {
      rawKey.fillRange(0, rawKey.length, 0);
      throw const FormatException('The database key has an invalid length.');
    }
    try {
      return await Hkdf(
        hmac: Hmac.sha256(),
        outputLength: 32,
      ).deriveKey(
        secretKey: SecretKey(rawKey),
        nonce: const [],
        info: utf8.encode(info),
      );
    } finally {
      // Do not retain a decoded copy of the SQLCipher key after derivation.
      rawKey.fillRange(0, rawKey.length, 0);
    }
  }

  static Future<Uint8List> encryptBytes(
    List<int> plaintext,
    String databaseKey, {
    required String fileName,
  }) async {
    if (isEncrypted(plaintext)) {
      throw const FormatException('The attachment is already encrypted.');
    }
    final key = await _deriveKey(databaseKey);
    final box = await _algorithm.encrypt(
      plaintext,
      secretKey: key,
      aad: _aad(fileName),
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
    required String fileName,
  }) async {
    const nonceLength = 12;
    const macLength = 16;
    final headerLength = _magic.length + nonceLength + macLength;
    if (!isEncrypted(encrypted) || encrypted.length < headerLength) {
      throw const FormatException('The bill attachment is not in the encrypted format.');
    }
    final nonceStart = _magic.length;
    final macStart = nonceStart + nonceLength;
    final cipherStart = macStart + macLength;
    final box = SecretBox(
      encrypted.sublist(cipherStart),
      nonce: encrypted.sublist(nonceStart, macStart),
      mac: Mac(encrypted.sublist(macStart, cipherStart)),
    );
    final key = await _deriveKey(databaseKey);
    final plaintext = await _algorithm.decrypt(
      box,
      secretKey: key,
      aad: _aad(fileName),
    );
    return Uint8List.fromList(plaintext);
  }

  /// Converts the entire legacy bill directory into an encrypted candidate.
  ///
  /// The original directory remains untouched until every file in the
  /// candidate has been authenticated and verified. Directory renames make
  /// activation restartable after process death.
  static Future<void> migrateDirectory({
    required Directory directory,
    required String databaseKey,
  }) async {
    final legacy = Directory('${directory.path}.legacy-plaintext');
    final candidate = Directory('${directory.path}.encrypted-candidate');

    if (await directory.exists()) {
      final hasLegacy = await legacy.exists();
      if (!hasLegacy && await _hasValidMarker(directory, databaseKey)) return;
      final encrypted = await _directoryIsEncrypted(directory, databaseKey);
      if (encrypted) {
        if (hasLegacy) {
          // A missing/stale marker is rebuilt only after every active file has
          // passed GCM authentication. Then compare the complete directory
          // against the retained original before any cleanup is allowed.
          if (!await _hasValidMarker(directory, databaseKey)) {
            await _writeMarker(directory, databaseKey);
          }
          await _validateDirectoryMatches(legacy, directory, databaseKey);
        } else {
          await _writeMarker(directory, databaseKey);
        }
        return;
      }
      if (hasLegacy) {
        throw StateError('Conflicting bill-photo migration directories need manual recovery.');
      }
      await _buildCandidate(directory, candidate, databaseKey);
      await _validateDirectoryMatches(directory, candidate, databaseKey);
      await directory.rename(legacy.path);
      try {
        await candidate.rename(directory.path);
      } catch (_) {
        if (!await directory.exists() && await legacy.exists()) {
          await legacy.rename(directory.path);
        }
        rethrow;
      }
      return;
    }

    if (await legacy.exists()) {
      if (await candidate.exists()) {
        try {
          await _validateDirectoryMatches(legacy, candidate, databaseKey);
        } catch (_) {
          await candidate.delete(recursive: true);
          await _buildCandidate(legacy, candidate, databaseKey);
          await _validateDirectoryMatches(legacy, candidate, databaseKey);
        }
      } else {
        await _buildCandidate(legacy, candidate, databaseKey);
        await _validateDirectoryMatches(legacy, candidate, databaseKey);
      }
      await candidate.rename(directory.path);
      return;
    }

    // A first install has no legacy attachments.
    await directory.create(recursive: true);
  }

  static Future<bool> rollbackToLegacyDirectory(
    Directory directory,
    String databaseKey,
  ) async {
    final legacy = Directory('${directory.path}.legacy-plaintext');
    final failed = Directory('${directory.path}.encrypted-failed');
    if (!await legacy.exists()) return false;
    if (await directory.exists()) {
      try {
        if (!await _directoryIsEncrypted(directory, databaseKey)) return false;
        if (!await _hasValidMarker(directory, databaseKey)) {
          await _writeMarker(directory, databaseKey);
        }
        await _validateDirectoryMatches(legacy, directory, databaseKey);
      } catch (_) {
        // Do not discard or overwrite either copy when contents differ.
        return false;
      }
      if (await failed.exists()) return false;
      await directory.rename(failed.path);
    }
    await legacy.rename(directory.path);
    return true;
  }

  /// Refreshes the authenticated file manifest after a normal attachment
  /// write/delete. If no marker exists (e.g. a test Store), it is a no-op.
  static Future<void> refreshDirectoryMarkerIfPresent(
    Directory directory,
    String databaseKey,
  ) async {
    if (!await File(p.join(directory.path, directoryMarkerFileName)).exists()) return;
    await _writeMarker(directory, databaseKey);
  }

  /// Removes abandoned encrypted restore staging directories from a
  /// previous process. These are sibling directories and are never active.
  static Future<void> cleanupRestoreStaging(Directory billDirectory) async {
    final parent = billDirectory.parent;
    final prefix = '${p.basename(billDirectory.path)}.restore-';
    await for (final entity in parent.list(followLinks: false)) {
      if (entity is Directory && p.basename(entity.path).startsWith(prefix)) {
        await entity.delete(recursive: true);
      }
    }
  }

  static Future<void> cleanupLegacyDirectory(Directory directory) async {
    final legacy = Directory('${directory.path}.legacy-plaintext');
    final cleanup = Directory('${directory.path}.legacy-plaintext-cleanup');
    final candidate = Directory('${directory.path}.encrypted-candidate');
    final failed = Directory('${directory.path}.encrypted-failed');

    // Rename the verified plaintext directory out of the migration path before
    // recursive deletion. If the process dies halfway through deletion, the
    // next startup will not mistake a partially deleted legacy source for a
    // failed migration; it will simply resume deleting this cleanup directory.
    if (await cleanup.exists()) await cleanup.delete(recursive: true);
    if (await legacy.exists()) {
      await legacy.rename(cleanup.path);
      await cleanup.delete(recursive: true);
    }
    if (await candidate.exists()) await candidate.delete(recursive: true);
    if (await failed.exists()) await failed.delete(recursive: true);
  }

  static Future<void> _buildCandidate(
    Directory source,
    Directory candidate,
    String databaseKey,
  ) async {
    if (await candidate.exists()) await candidate.delete(recursive: true);
    await candidate.create(recursive: true);

    await for (final entity in source.list(recursive: true, followLinks: false)) {
      if (entity is Link) {
        throw StateError('Bill-photo storage contains an unsupported link.');
      }
      if (entity is Directory) {
        final relative = p.relative(entity.path, from: source.path);
        await Directory(p.join(candidate.path, relative)).create(recursive: true);
        continue;
      }
      if (entity is! File) continue;

      final relative = p.relative(entity.path, from: source.path);
      if (p.isAbsolute(relative) ||
          relative.split(p.separator).any((part) => part == '..')) {
        throw StateError('Bill-photo storage contains an unsafe path.');
      }
      if (relative == directoryMarkerFileName) continue;
      final original = await entity.readAsBytes();
      final encrypted = isEncrypted(original)
          ? Uint8List.fromList(original)
          : await encryptBytes(original, databaseKey, fileName: relative);
      final target = File(p.join(candidate.path, relative));
      await target.parent.create(recursive: true);
      await target.writeAsBytes(encrypted, flush: true);

      final verified = await decryptBytes(
        await target.readAsBytes(),
        databaseKey,
        fileName: relative,
      );
      if (!_sameBytes(original, verified)) {
        throw StateError('Bill-photo encryption verification failed.');
      }
    }
    await _writeMarker(candidate, databaseKey);
  }

  static Future<bool> _directoryIsEncrypted(
    Directory directory,
    String databaseKey,
  ) async {
    var allEncrypted = true;
    await for (final entity in directory.list(recursive: true, followLinks: false)) {
      if (entity is Link) {
        throw StateError('Bill-photo storage contains an unsupported link.');
      }
      if (entity is! File) continue;
      if (p.relative(entity.path, from: directory.path) == directoryMarkerFileName) continue;
      final bytes = await entity.readAsBytes();
      if (!isEncrypted(bytes)) {
        allEncrypted = false;
        continue;
      }
      // Authentication is required; a matching magic header alone is not enough.
      await decryptBytes(
        bytes,
        databaseKey,
        fileName: p.relative(entity.path, from: directory.path),
      );
    }
    return allEncrypted;
  }

  static Future<void> _validateDirectoryMatches(
    Directory source,
    Directory encrypted,
    String databaseKey,
  ) async {
    final sourceFiles = <String, File>{};
    final encryptedFiles = <String, File>{};
    await for (final entity in source.list(recursive: true, followLinks: false)) {
      if (entity is Link) {
        throw StateError('Bill-photo storage contains an unsupported link.');
      }
      if (entity is File) {
        final relative = p.relative(entity.path, from: source.path);
        if (relative != directoryMarkerFileName) sourceFiles[relative] = entity;
      }
    }
    await for (final entity in encrypted.list(recursive: true, followLinks: false)) {
      if (entity is Link) {
        throw StateError('Bill-photo storage contains an unsupported link.');
      }
      if (entity is File) {
        final relative = p.relative(entity.path, from: encrypted.path);
        if (relative != directoryMarkerFileName) encryptedFiles[relative] = entity;
      }
    }
    if (!await _hasValidMarker(encrypted, databaseKey) ||
        sourceFiles.length != encryptedFiles.length ||
        !sourceFiles.keys.toSet().containsAll(encryptedFiles.keys)) {
      throw StateError('The encrypted bill-photo directory does not match the original.');
    }
    for (final entry in sourceFiles.entries) {
      final originalBytes = await entry.value.readAsBytes();
      final originalPlaintext = isEncrypted(originalBytes)
          ? await decryptBytes(originalBytes, databaseKey, fileName: entry.key)
          : originalBytes;
      final encryptedFile = encryptedFiles[entry.key];
      if (encryptedFile == null) {
        throw StateError('An encrypted bill photo is missing.');
      }
      final encryptedBytes = await encryptedFile.readAsBytes();
      if (!isEncrypted(encryptedBytes)) {
        throw StateError('A bill photo is still stored without encryption.');
      }
      final plaintext = await decryptBytes(
        encryptedBytes,
        databaseKey,
        fileName: entry.key,
      );
      if (!_sameBytes(originalPlaintext, plaintext)) {
        throw StateError('Encrypted bill-photo content does not match the original.');
      }
    }
  }

  static Future<List<Map<String, Object>>> _directoryManifest(
    Directory directory,
  ) async {
    final files = <Map<String, Object>>[];
    await for (final entity in directory.list(recursive: true, followLinks: false)) {
      if (entity is Link) {
        throw StateError('Bill-photo storage contains an unsupported link.');
      }
      if (entity is! File) continue;
      final relative = p.relative(entity.path, from: directory.path);
      if (relative == directoryMarkerFileName) continue;
      final handle = await entity.open();
      List<int> header;
      try {
        header = await handle.read(_magic.length);
      } finally {
        await handle.close();
      }
      if (!isEncrypted(header)) {
        throw StateError('A bill photo is still stored without encryption.');
      }
      files.add({
        'path': relative,
        'size': await entity.length(),
      });
    }
    files.sort((a, b) => (a['path'] as String).compareTo(b['path'] as String));
    return files;
  }

  static Future<String> _manifestMac(
    List<Map<String, Object>> files,
    String databaseKey,
  ) async {
    final key = await _deriveKey(
      databaseKey,
      info: 'finance-bill-directory-manifest-v1',
    );
    final mac = await Hmac.sha256().calculateMac(
      utf8.encode(jsonEncode(files)),
      secretKey: key,
    );
    return base64Encode(mac.bytes);
  }

  static Future<bool> _hasValidMarker(
    Directory directory,
    String databaseKey,
  ) async {
    final marker = File(p.join(directory.path, directoryMarkerFileName));
    if (!await marker.exists()) return false;
    try {
      final decoded = jsonDecode(await marker.readAsString());
      if (decoded is! Map<String, dynamic> || decoded['version'] != 1) {
        return false;
      }
      final currentFiles = await _directoryManifest(directory);
      final storedFiles = decoded['files'];
      if (storedFiles is! List ||
          jsonEncode(storedFiles) != jsonEncode(currentFiles)) {
        return false;
      }
      final expectedMac = await _manifestMac(currentFiles, databaseKey);
      return decoded['mac'] == expectedMac;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _writeMarker(
    Directory directory,
    String databaseKey,
  ) async {
    final files = await _directoryManifest(directory);
    final marker = File(p.join(directory.path, directoryMarkerFileName));
    await marker.writeAsString(
      jsonEncode({
        'version': 1,
        'files': files,
        'mac': await _manifestMac(files, databaseKey),
      }),
      flush: true,
    );
  }

  static bool _sameBytes(List<int> left, List<int> right) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (left[i] != right[i]) return false;
    }
    return true;
  }
}
