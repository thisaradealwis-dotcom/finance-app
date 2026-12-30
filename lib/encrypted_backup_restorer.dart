import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'backup_bundle.dart';
import 'bill_attachment_cipher.dart';
import 'entry.dart';
import 'store.dart';

/// Safely merges an authenticated encrypted backup into the existing store.
///
/// Attachments are authenticated by the bundle decoder, staged outside the
/// live directory, encrypted for local storage, and moved into place before
/// the database transaction. Existing files are never overwritten.
class EncryptedBackupRestorer {
  EncryptedBackupRestorer._();

  static Future<int> restore({
    required Store store,
    required DecodedEncryptedBackupBundle bundle,
  }) async {
    final billDirectory = store.billDir;
    await billDirectory.create(recursive: true);

    // Keep staging outside the directory migration scans.
    final staging = Directory('${billDirectory.path}.restore-${newId()}');
    await staging.create(recursive: true);

    final installed = <File>[];
    final staged = <({File source, File target})>[];
    final attachmentNames = <String, String>{};

    try {
      for (final item in bundle.attachments.entries) {
        final originalName = item.key;
        if (!_safeName(originalName)) {
          throw const FormatException('The backup contains an unsafe attachment name.');
        }

        final existing = File(p.join(billDirectory.path, originalName));
        if (await existing.exists()) {
          final current = await store.readBillBytes(originalName);
          if (listEquals(current, item.value)) {
            attachmentNames[originalName] = originalName;
            continue;
          }
        }

        final targetName = await existing.exists()
            ? await _availableName(billDirectory, originalName)
            : originalName;
        final source = File(p.join(staging.path, targetName));
        final target = File(p.join(billDirectory.path, targetName));
        final encrypted = await store.encodeBillBytes(targetName, item.value);
        await source.writeAsBytes(encrypted, flush: true);
        if (await source.length() != encrypted.length) {
          throw const FormatException('A backup attachment could not be staged.');
        }
        staged.add((source: source, target: target));
        attachmentNames[originalName] = targetName;
      }

      // Install only into names that are still free. Rename is same-filesystem.
      for (final item in staged) {
        if (await item.target.exists()) {
          throw const FileSystemException('An attachment destination already exists.');
        }
        await item.source.rename(item.target.path);
        installed.add(item.target);
      }
      await store.refreshBillAttachmentManifest();

      final mappedEntries = bundle.backup.entries.map((entry) {
        final mappedName = attachmentNames[entry.billFile] ?? entry.billFile;
        return Entry(
          id: entry.id,
          isIncome: entry.isIncome,
          amountCents: entry.amountCents,
          category: entry.category,
          date: entry.date,
          note: entry.note,
          taxCents: entry.taxCents,
          billFile: mappedName,
          updatedAt: entry.updatedAt,
          deleted: entry.deleted,
        );
      }).toList();

      final mappedBackup = bundle.backup.withEntries(mappedEntries);

      // Store.restore is responsible for the single SQLite merge transaction.
      return await store.restore(mappedBackup);
    } catch (_) {
      for (final file in installed.reversed) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {
          // A leftover unreferenced encrypted photo is safer than data loss.
        }
      }
      try {
        // The manifest was refreshed before the DB transaction. Roll it back
        // after removing staged files, otherwise startup sees a stale manifest.
        await store.refreshBillAttachmentManifest();
      } catch (_) {
        throw StateError(
          'Backup restore failed and the attachment integrity manifest could not be repaired. Preserve the app data and seek support.',
        );
      }
      rethrow;
    } finally {
      // The decoded attachment payloads are plaintext in memory only for the
      // duration of this restore attempt.
      for (final bytes in bundle.attachments.values) {
        bytes.fillRange(0, bytes.length, 0);
      }
      try {
        if (await staging.exists()) await staging.delete(recursive: true);
      } catch (_) {
        // Staging is unreferenced and can be cleaned on a later launch.
      }
    }
  }

  static bool _safeName(String value) =>
      RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(value) &&
      value != BillAttachmentCipher.directoryMarkerFileName &&
      !value.contains('..');

  static Future<String> _availableName(
    Directory directory,
    String originalName,
  ) async {
    final extension = p.extension(originalName);
    final stem = p.basenameWithoutExtension(originalName);
    for (var attempt = 0; attempt < 10; attempt++) {
      final suffix = '-restored-${newId()}';
      // Keep the generated name within Store's 128-character filename limit.
      final safeExtension =
          extension.length < 128 - suffix.length ? extension : '';
      final maxStemLength = 128 - suffix.length - safeExtension.length;
      final sourceStem = stem.isEmpty ? 'bill' : stem;
      final safeStem = sourceStem.length > maxStemLength
          ? sourceStem.substring(0, maxStemLength)
          : sourceStem;
      final candidate = '$safeStem$suffix$safeExtension';
      if (!await File(p.join(directory.path, candidate)).exists()) {
        return candidate;
      }
    }
    throw const FileSystemException('A unique attachment filename could not be allocated.');
  }
}
