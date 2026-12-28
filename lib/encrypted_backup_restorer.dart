import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'backup.dart';
import 'backup_bundle.dart';
import 'bill_attachment_cipher.dart';
import 'entry.dart';
import 'store.dart';

/// Safely merges an authenticated encrypted backup into the existing store.
///
/// Attachments are staged and moved into place before the database transaction.
/// Existing files are never overwritten. If the transaction fails, files
/// created by this operation are removed. A process interruption can leave
/// only unreferenced orphan files, never database rows pointing to missing
/// files.
class EncryptedBackupRestorer {
  EncryptedBackupRestorer._();

  static Future<int> restore({
    required Store store,
    required DecodedEncryptedBackupBundle bundle,
  }) async {
    final billDirectory = store.billDir;
    await billDirectory.create(recursive: true);

    // Keep staging beside, not inside, the bill directory. A process crash
    // must not leave files whose filename-bound AAD no longer matches their
    // relative path while the directory migration scans attachments.
    final staging = Directory(
      '${billDirectory.path}.restore-${newId()}',
    );
    await staging.create(recursive: true);

    final renamed = <File>[];
    final stagedFiles = <({File staged, File target})>[];
    final attachmentNames = <String, String>{};
    try {
      // First stage and validate every attachment without touching live files.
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
        final staged = File(p.join(staging.path, targetName));
        final target = File(p.join(billDirectory.path, targetName));
        final encryptedBytes = await store.encodeBillBytes(targetName, item.value);
        await staged.writeAsBytes(encryptedBytes, flush: true);
        if (await staged.length() != encryptedBytes.length) {
          throw const FormatException('A backup attachment could not be staged.');
        }
        stagedFiles.add((staged: staged, target: target));
        attachmentNames[originalName] = targetName;
      }

      // Files are renamed within the same filesystem. No existing file is
      // replaced; a conflicting name receives a new unique filename.
      for (final item in stagedFiles) {
        if (await item.target.exists()) {
          throw const FileSystemException('An attachment destination already exists.');
        }
        await item.staged.rename(item.target.path);
        renamed.add(item.target);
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

      final mappedBackup = Backup(
        mappedEntries,
        bundle.backup.dues,
        bundle.backup.links,
        bundle.backup.accounts,
        bundle.backup.billItems,
      );

      // Store.restore performs the row merge in one SQLite transaction. Newer
      // local records win; equal-timestamp conflicts abort the whole merge.
      return await store.restore(mappedBackup);
    } catch (_) {
      for (final file in renamed.reversed) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {
          // A leftover unreferenced attachment is safer than losing records.
        }
      }
      rethrow;
    } finally {
      try {
        if (await staging.exists()) await staging.delete(recursive: true);
      } catch (_) {
        // Staging files are unreferenced and can be cleaned on a later run.
      }
    }
  }

  static bool _safeName(String value) =>
      RegExp(r'^[A-Za-z0-9._-]{1,128}

  static Future<String> _availableName(
    Directory directory,
    String originalName,
  ) async {
    final extension = p.extension(originalName);
    final stem = p.basenameWithoutExtension(originalName);
    for (var attempt = 0; attempt < 10; attempt++) {
      final candidate = '$stem-restored-${newId()}$extension';
      if (!await File(p.join(directory.path, candidate)).exists()) {
        return candidate;
      }
    }
    throw const FileSystemException('A unique attachment filename could not be allocated.');
  }
}
).hasMatch(value) &&
      value != BillAttachmentCipher.directoryMarkerFileName &&
      !value.contains('..');

  static Future<String> _availableName(
    Directory directory,
    String originalName,
  ) async {
    final extension = p.extension(originalName);
    final stem = p.basenameWithoutExtension(originalName);
    for (var attempt = 0; attempt < 10; attempt++) {
      final candidate = '$stem-restored-${newId()}$extension';
      if (!await File(p.join(directory.path, candidate)).exists()) {
        return candidate;
      }
    }
    throw const FileSystemException('A unique attachment filename could not be allocated.');
  }
}
