import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_files.dart';
import '../backup.dart';
import '../../records/models/entry.dart';
import '../../records/export/export.dart';
import '../files.dart';
import '../lock.dart';
import '../store.dart';

/// Backup, restore and export, used by the Home menu and the Backup screen.

void _say(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

Future<void> copyCsv(BuildContext context, Store store) async {
  try {
    final entries = await store.all();
    await copyPrivately(toCsv(entries));
    if (context.mounted) {
      _say(context, 'Copied ${entries.length} records. Paste them into a spreadsheet.');
    }
  } catch (error) {
    if (context.mounted) _say(context, 'Could not export records: $error');
  }
}

Future<void> copyBackup(BuildContext context, Store store) async {
  try {
    final backup = (await store.backup()).withFiles(await readAppFiles());
    await copyPrivately(backup.encode());
    if (context.mounted) {
      _say(context, 'Backup copied. It is plain text and contains financial data; store it securely.');
    }
  } catch (error) {
    if (context.mounted) _say(context, 'Could not make a backup: $error');
  }
}

/// True when a file was written.
Future<bool> saveBackup(BuildContext context, Store store) async {
  try {
    final backup = (await store.backup()).withFiles(await readAppFiles());
    final name = 'finance-backup-${formatDate(DateTime.now())}.zip';
    final bills = [
      for (final e in backup.entries)
        if (!e.deleted && e.billFile.isNotEmpty) e.billFile
    ];
    final photos =
        await saveBackupFile(name, backup.encode(), store.billDir.path, bills);
    if (photos == null) return false;
    if (context.mounted) {
      _say(
          context,
          photos < bills.length
              ? 'Backup saved, but ${bills.length - photos} bill photos are missing on this phone.'
              : 'Backup saved with $photos bill photos. Anyone who opens the file can read it.');
    }
    return true;
  } catch (error) {
    if (context.mounted) _say(context, 'Could not save the backup: $error');
    return false;
  }
}

/// True when records were restored from a chosen file.
Future<bool> restoreFile(BuildContext context, Store store) async {
  try {
    final text = await openBackupFile();
    if (text == null || !context.mounted) return false;
    if (!await _restoreText(context, store, text)) return false;
    await keepRestoredBills(store.billDir.path);
    return true;
  } catch (error) {
    if (context.mounted) _say(context, 'Could not open the file: $error');
    return false;
  }
}

/// True when records were restored from the clipboard.
Future<bool> restoreCopied(BuildContext context, Store store) async {
  final data = await Clipboard.getData(Clipboard.kTextPlain);
  if (!context.mounted) return false;
  return _restoreText(context, store, data?.text ?? '');
}

/// True when the user said yes and the records were restored.
Future<bool> _restoreText(BuildContext context, Store store, String text) async {
  try {
    final backup = Backup.decode(text);
    if (!context.mounted) return false;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: Text('${backup.entries.length} records and ${backup.dues.length} bills. '
            'Newer changes on this phone are kept. Bill photos come from a .zip backup file. The backup is not encrypted; keep it private.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Restore')),
        ],
      ),
    );
    if (yes != true) return false;
    final changed = await store.restore(backup);
    await restoreAppFiles(backup.files);
    if (context.mounted) _say(context, 'Restored $changed rows.');
    return true;
  } on FormatException {
    if (context.mounted) _say(context, 'This is not a complete backup. Nothing was changed.');
  } catch (error) {
    if (context.mounted) _say(context, 'Could not restore: $error');
  }
  return false;
}
