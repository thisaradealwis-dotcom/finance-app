import 'dart:io';

import 'package:sqflite_sqlcipher/sqflite.dart';

/// The weekly background scan cannot open the encrypted records database, so
/// it leaves masked messages in its own small file. This moves them in.
Future<void> drainSmsQueue(Database target, String path,
    {Future<Database> Function(String path)? open}) async {
  if (!await File(path).exists()) return;
  final queue = await (open ?? (p) => openDatabase(p, singleInstance: false))(path);
  try {
    final tables = await queue.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'sms_pending'");
    if (tables.isEmpty) return;
    for (final row in await queue.query('sms_pending')) {
      // A message already reviewed keeps its "done" mark.
      await target.insert('sms_pending', row, conflictAlgorithm: ConflictAlgorithm.ignore);
      await queue.delete('sms_pending', where: 'id = ?', whereArgs: [row['id']]);
    }
  } finally {
    await queue.close();
  }
}
