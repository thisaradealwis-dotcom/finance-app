import 'dart:io';

import 'package:flutter/services.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

const _stagingChannel = MethodChannel('finance/smsStaging');

/// Reads authenticated encrypted envelopes. Decryption happens inside the
/// foreground Android process; the worker never receives the private key.
Future<List<Map<String, Object?>>> readEncryptedSmsQueue() async {
  final rows = await _stagingChannel.invokeListMethod<Map>('read');
  return (rows ?? const <Map>[])
      .where((row) =>
          row['id'] is String &&
          row['sender'] is String &&
          row['body'] is String &&
          row['date'] is num)
      .map((row) => <String, Object?>{
            'id': row['id'],
            'sender': row['sender'],
            'body': row['body'],
            'received_at': (row['date'] as num).toInt(),
          })
      .toList();
}

Future<void> completeEncryptedSmsQueue(Iterable<String> ids) async {
  final values = ids.where((id) => id.trim().isNotEmpty).toSet().toList();
  if (values.isNotEmpty) {
    await _stagingChannel.invokeMethod<void>('complete', values);
  }
}

Future<void> clearEncryptedSmsQueue() =>
    _stagingChannel.invokeMethod<void>('clear');

/// Migrates the legacy plaintext SQLite queue created by older builds into
/// the primary SQLCipher store. Current workers use encrypted file envelopes.
Future<void> drainSmsQueue(Database target, String path,
    {Future<Database> Function(String path)? open}) async {
  if (!await File(path).exists()) return;
  // The legacy worker created a standard, unencrypted SQLite file. Use an
  // explicit empty SQLCipher key so this source is opened as plaintext.
  final queue = await (open ??
      (p) => openDatabase(p, password: '', singleInstance: false))(path);
  try {
    final tables = await queue.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'sms_pending'");
    if (tables.isEmpty) return;
    for (final row in await queue.query('sms_pending')) {
      // A message already reviewed keeps its "done" mark.
      await target.insert('sms_pending', row,
          conflictAlgorithm: ConflictAlgorithm.ignore);
      await queue
          .delete('sms_pending', where: 'id = ?', whereArgs: [row['id']]);
    }
    final remaining = await queue.query('sms_pending', limit: 1);
    if (remaining.isEmpty) {
      await queue.close();
      for (final suffix in ['', '-journal', '-wal', '-shm']) {
        final old = File('$path$suffix');
        if (await old.exists()) await old.delete();
      }
      return;
    }
  } finally {
    if (queue.isOpen) await queue.close();
  }
}
