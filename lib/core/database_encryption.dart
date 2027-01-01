import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

/// Encrypts the records database. The key is random and is kept by Android, so
/// it never leaves this phone: backup files are how records move.

const _channel = MethodChannel('finance/database');

Future<String> databaseKey() async {
  final key = await _channel.invokeMethod<String>('key');
  if (key == null || key.isEmpty) throw StateError('The database key is missing.');
  return key;
}

/// True for an ordinary, unencrypted SQLite file.
Future<bool> isPlainDatabase(File file) async {
  if (!await file.exists()) return false;
  final handle = await file.open();
  try {
    return latin1.decode(await handle.read(16)) == 'SQLite format 3\u0000';
  } finally {
    await handle.close();
  }
}

File _plainCopy(String path) => File('$path.plain');

/// Encrypts a database made by an earlier version. The old file is kept until
/// [removePlainCopy], so a stop at any point loses nothing.
Future<void> encryptPlainDatabase(String path, String key) async {
  final file = File(path);
  final old = _plainCopy(path);
  // A stop between the two renames leaves only the old copy.
  if (!await file.exists() && await old.exists()) await old.rename(path);
  if (!await isPlainDatabase(file)) return;

  final next = File('$path.encrypting');
  if (await next.exists()) await next.delete();

  final plain = await openDatabase(path, singleInstance: false);
  final Map<String, int> counts;
  final int version;
  try {
    counts = await _rowCounts(plain);
    version = await _version(plain);
    final target = next.path.replaceAll("'", "''");
    await plain.execute("ATTACH DATABASE '$target' AS encrypted KEY '$key'");
    await plain.rawQuery("SELECT sqlcipher_export('encrypted')");
    await plain.execute('PRAGMA encrypted.user_version = $version');
    await plain.execute('DETACH DATABASE encrypted');
  } finally {
    await plain.close();
  }

  final copy = await openDatabase(next.path, password: key, singleInstance: false);
  try {
    final copied = await _rowCounts(copy);
    if (await _version(copy) != version ||
        copied.length != counts.length ||
        counts.entries.any((e) => copied[e.key] != e.value)) {
      throw StateError('The encrypted copy does not match. Nothing was changed.');
    }
  } finally {
    await copy.close();
  }
  if (await isPlainDatabase(next)) {
    throw StateError('Encryption is not available. Nothing was changed.');
  }

  // Journals of the old file must never be applied to the new one.
  for (final end in const ['-journal', '-wal', '-shm']) {
    final journal = File('$path$end');
    if (await journal.exists()) await journal.delete();
  }
  await file.rename(old.path);
  await next.rename(path);
}

/// Call only after the encrypted database has opened.
Future<void> removePlainCopy(String path) async {
  final old = _plainCopy(path);
  if (await old.exists()) await old.delete();
}

Future<int> _version(Database db) async =>
    (await db.rawQuery('PRAGMA user_version')).first.values.first as int;

Future<Map<String, int>> _rowCounts(Database db) async {
  final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'");
  return {
    for (final t in tables)
      t['name'] as String:
          (await db.rawQuery('SELECT COUNT(*) AS n FROM "${t['name']}"')).first['n'] as int
  };
}
